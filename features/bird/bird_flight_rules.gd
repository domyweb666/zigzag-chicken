extends RefCounted
## 雞怎麼飛：撞到牆、箱子、平台、彈簧、玉米、狐狸各怎麼彈。位置和速度拆成 x、y 兩個小數，
## 只用加減乘除和開根號，手機和電腦才會算出同一局。x 往右、y 往下，單位是像素和秒。
## 分數、連擊、羽毛不在這裡，由 bird_rules.gd 照這裡回報的碰撞去算。

const BirdSpawn := preload("res://features/bird/bird_spawn.gd")
const EndlessHash := preload("res://features/endless/endless_hash.gd")

const PLATFORM_HEIGHT_PX: float = 48.0
const BALL_RADIUS_PX: float = 38.0
const SPRING_RADIUS_PX: float = 46.0
const CORN_REACH_PX: float = 66.0
# 會自己飄的，從中心往旁邊、往上下各這麼遠都算碰到。狐狸連氣球一起算，所以特別高。
const FLYING_HALF_WIDTHS_PX: Dictionary[int, float] = {
	BirdSpawn.Kind.FOX: 40.0, BirdSpawn.Kind.CROW: 55.0
}
const FLYING_HALF_HEIGHTS_PX: Dictionary[int, float] = {
	BirdSpawn.Kind.FOX: 100.0, BirdSpawn.Kind.CROW: 40.0
}

const GRAVITY_PX_PER_SEC2: float = 2100.0
const SPEED_MAX_PX_PER_SEC: float = 2600.0
# 速度超過巡航值就慢慢降下來：射出去那一下很猛，之後自己落下的速度眼睛還跟得上。
const CRUISE_PX_PER_SEC: float = 1150.0
const CRUISE_PULL_PER_SEC: float = 1.6
# e 的負 x 次方展開到三次方。一拍最多 1/60 秒，跟真的指數差不到千萬分之一。
const CUBE_DIVISOR: float = 6.0
const WALL_BOUNCE: float = 0.86
const PLATFORM_BOUNCE: float = 0.68
const PLATFORM_GRIP: float = 0.96
const REST_PX_PER_SEC: float = 90.0
const SPRING_BOOST: float = 1.25
const SPRING_MIN_PX_PER_SEC: float = 1500.0
const BOX_KEEP_SPEED: float = 0.95
# 剛射出去夠快就直接貫穿箱子；慢下來以後箱子一樣會碎，但雞會被彈開。
const PLOW_PX_PER_SEC: float = 1350.0
const BOX_BOUNCE: float = 0.8
# 一步不能走太遠，不然會直接穿過平台。
const STEP_PX: float = 14.0

var _well: BirdSpawn


## 撞到一樣東西。後面四個欄位由 bird_rules.gd 填，給畫面跳字、畫烏鴉叼走羽毛用。
class Hit:
	extends RefCounted
	var kind: int = BirdSpawn.Kind.EMPTY
	var cell: int = 0
	var at_x_px: float = 0.0
	var at_y_px: float = 0.0
	var points: int = 0
	var combo: int = 0
	var score: int = 0
	var is_theft: bool = false


class Ball:
	extends RefCounted
	var at_x_px: float = 0.0
	var at_y_px: float = 0.0
	var vx: float = 0.0
	var vy: float = 0.0
	# 這一拍開始時的速度，畫面靠它知道碎片往哪飛、撞得多重。
	var before_vx: float = 0.0
	var before_vy: float = 0.0
	# 著火時箱子和平台都直接撞穿，不減速也不彈開。
	var is_burning: bool = false
	var hits: Array[Hit] = []
	# 撞碎的東西這一拍只算一次。
	var passed: Dictionary[int, bool] = {}
	var bounce_count: int = 0
	var bounce_speed: float = 0.0
	var bounce_nx: float = 0.0
	var bounce_ny: float = 0.0

	func get_speed() -> float:
		return sqrt(vx * vx + vy * vy)

	func keep_before() -> void:
		before_vx = vx
		before_vy = vy

	func launch(to_vx: float, to_vy: float) -> void:
		vx = to_vx
		vy = to_vy

	## 被尖刺壓到：移到尖刺下面，往下彈。
	func knock_down(spike_y_px: float, to_vy: float) -> void:
		keep_before()
		at_y_px = spike_y_px + BALL_RADIUS_PX
		vx *= 0.5
		vy = to_vy

	func write_hash(writer: EndlessHash) -> void:
		writer.put_floats([at_x_px, at_y_px, vx, vy, before_vx, before_vy])
		writer.put_ints([int(is_burning), hits.size(), bounce_count])

	func clear_contacts() -> void:
		keep_before()
		bounce_count = 0
		bounce_speed = 0.0
		hits.clear()


func _init(well: BirdSpawn) -> void:
	_well = well


func advance(ball: Ball, sim_sec: float) -> void:
	ball.clear_contacts()
	ball.passed.clear()
	if sim_sec <= 0:
		return
	ball.vy += GRAVITY_PX_PER_SEC2 * sim_sec
	slow_to_cruise(ball, sim_sec)
	var step_count: int = maxi(1, ceili(ball.get_speed() * sim_sec / STEP_PX))
	for step_index: int in step_count:
		ball.at_x_px += ball.vx * sim_sec / step_count
		ball.at_y_px += ball.vy * sim_sec / step_count
		_hit_walls(ball)
		var cells: PackedInt32Array = list_near_cells(ball)
		touch_things(ball, cells)
		# 先處理壓得最深的平台：在一排平台上滾的時候，才不會被下一塊的角絆到。
		for pass_index: int in 2:
			if not _push_out_of_platform(ball, cells):
				break


func slow_to_cruise(ball: Ball, sim_sec: float) -> void:
	var speed: float = ball.get_speed()
	if speed <= CRUISE_PX_PER_SEC:
		return
	var pull: float = CRUISE_PULL_PER_SEC * sim_sec
	var kept: float = 1.0 - pull + pull * pull / 2 - pull * pull * pull / CUBE_DIVISOR
	var target: float = CRUISE_PX_PER_SEC + (speed - CRUISE_PX_PER_SEC) * kept
	var share: float = minf(target, SPEED_MAX_PX_PER_SEC) / speed
	ball.vx *= share
	ball.vy *= share


## 平台以外的東西。著火時平台也在這裡直接撞穿。
func touch_things(ball: Ball, cells: PackedInt32Array) -> void:
	for cell: int in cells:
		var kind: int = _well.get_kind(cell)
		if kind == BirdSpawn.Kind.EMPTY or FLYING_HALF_WIDTHS_PX.has(kind):
			continue
		if kind != BirdSpawn.Kind.PLATFORM or ball.is_burning:
			_touch(ball, kind, cell, _well.get_center_x_px(cell), _well.get_center_y_px(cell))
	for fox: BirdSpawn.Fox in _well.get_foxes():
		_touch(ball, _well.get_kind(fox.cell), fox.cell, fox.at_x_px, fox.at_y_px)


## 雞周圍九格裡已經生成的格子。
func list_near_cells(ball: Ball) -> PackedInt32Array:
	var middle_column: int = floori((ball.at_x_px - BirdSpawn.WALL_LEFT_PX) / BirdSpawn.CELL_PX)
	var middle_row: int = floori(ball.at_y_px / BirdSpawn.CELL_PX) - _well.get_first_row()
	var cells: PackedInt32Array = PackedInt32Array()
	for row: int in range(maxi(middle_row - 1, 0), middle_row + 2):
		for column: int in range(middle_column - 1, middle_column + 2):
			var cell: int = row * BirdSpawn.COLUMNS + column
			if column >= 0 and column < BirdSpawn.COLUMNS and cell < _well.get_cell_count():
				cells.append(cell)
	return cells


func _hit_walls(ball: Ball) -> void:
	var left_px: float = BirdSpawn.WALL_LEFT_PX + BALL_RADIUS_PX
	var right_px: float = BirdSpawn.WALL_RIGHT_PX - BALL_RADIUS_PX
	if ball.at_x_px >= left_px and ball.at_x_px <= right_px:
		return
	var normal_x: float = 1.0 if ball.at_x_px < left_px else -1.0
	ball.at_x_px = clampf(ball.at_x_px, left_px, right_px)
	_bounce(ball, normal_x, 0.0, WALL_BOUNCE, 1.0)


func _touch(ball: Ball, kind: int, cell: int, center_x_px: float, center_y_px: float) -> void:
	var gap_x: float = ball.at_x_px - center_x_px
	var gap_y: float = ball.at_y_px - center_y_px
	if kind == BirdSpawn.Kind.SPRING or kind == BirdSpawn.Kind.SPENT_SPRING:
		if sqrt(gap_x * gap_x + gap_y * gap_y) < SPRING_RADIUS_PX + BALL_RADIUS_PX:
			_spring_off(ball, gap_x, gap_y, center_x_px, center_y_px)
			_add_hit(ball, kind, cell, center_x_px, center_y_px)
		return
	if ball.passed.has(cell):
		return
	var reach_px: float = CORN_REACH_PX
	if kind != BirdSpawn.Kind.CORN:
		var is_flying: bool = FLYING_HALF_WIDTHS_PX.has(kind)
		var half_width_px: float = (
			FLYING_HALF_WIDTHS_PX[kind] if is_flying else BirdSpawn.CELL_PX / 2
		)
		var half_height_px: float = (
			FLYING_HALF_HEIGHTS_PX[kind] if is_flying else BirdSpawn.CELL_PX / 2
		)
		gap_x -= clampf(gap_x, -half_width_px, half_width_px)
		gap_y -= clampf(gap_y, -half_height_px, half_height_px)
		reach_px = BALL_RADIUS_PX
	var gap_px: float = sqrt(gap_x * gap_x + gap_y * gap_y)
	if gap_px >= reach_px:
		return
	ball.passed[cell] = true
	_add_hit(ball, kind, cell, center_x_px, center_y_px)
	var is_box: bool = kind == BirdSpawn.Kind.BOX or kind == BirdSpawn.Kind.BOMB
	if not is_box or ball.is_burning:
		return
	if ball.get_speed() >= PLOW_PX_PER_SEC:
		ball.vx *= BOX_KEEP_SPEED
		ball.vy *= BOX_KEEP_SPEED
	elif gap_px > 0:
		_bounce(ball, gap_x / gap_px, gap_y / gap_px, BOX_BOUNCE, 1.0)


func _add_hit(ball: Ball, kind: int, cell: int, center_x_px: float, center_y_px: float) -> void:
	var hit: Hit = Hit.new()
	hit.kind = kind
	hit.cell = cell
	hit.at_x_px = center_x_px
	hit.at_y_px = center_y_px
	ball.hits.append(hit)


func _spring_off(
	ball: Ball, away_x: float, away_y: float, center_x_px: float, center_y_px: float
) -> void:
	var away_px: float = sqrt(away_x * away_x + away_y * away_y)
	var normal_x: float = away_x / away_px if away_px > 1 else 0.0
	var normal_y: float = away_y / away_px if away_px > 1 else -1.0
	ball.at_x_px = center_x_px + normal_x * (SPRING_RADIUS_PX + BALL_RADIUS_PX)
	ball.at_y_px = center_y_px + normal_y * (SPRING_RADIUS_PX + BALL_RADIUS_PX)
	var old_speed: float = ball.get_speed()
	var speed: float = maxf(old_speed * SPRING_BOOST, SPRING_MIN_PX_PER_SEC)
	var into: float = minf(ball.vx * normal_x + ball.vy * normal_y, 0.0)
	# 先照鏡子反射，再往外偏一點。原本停著的話就直直往外彈。
	var out_x: float = normal_x * 0.5
	var out_y: float = normal_y * 0.5
	if old_speed > 0:
		out_x += (ball.vx - 2 * into * normal_x) / old_speed
		out_y += (ball.vy - 2 * into * normal_y) / old_speed
	var out_length: float = sqrt(out_x * out_x + out_y * out_y)
	ball.vx = out_x / out_length * speed
	ball.vy = out_y / out_length * speed
	_note_bounce(ball, normal_x, normal_y, speed)


func _push_out_of_platform(ball: Ball, cells: PackedInt32Array) -> bool:
	var hit_cell: int = -1
	var closest_x: float = 0.0
	var closest_y: float = 0.0
	var closest_px: float = BALL_RADIUS_PX
	for cell: int in cells:
		if _well.get_kind(cell) != BirdSpawn.Kind.PLATFORM or ball.passed.has(cell):
			continue
		var left_px: float = _well.get_center_x_px(cell) - BirdSpawn.CELL_PX / 2
		var top_px: float = _well.get_center_y_px(cell) - BirdSpawn.CELL_PX / 2
		var near_x: float = clampf(ball.at_x_px, left_px, left_px + BirdSpawn.CELL_PX)
		var near_y: float = clampf(ball.at_y_px, top_px, top_px + PLATFORM_HEIGHT_PX)
		var away_x: float = ball.at_x_px - near_x
		var away_y: float = ball.at_y_px - near_y
		var away_px: float = sqrt(away_x * away_x + away_y * away_y)
		if away_px < closest_px:
			closest_px = away_px
			closest_x = near_x
			closest_y = near_y
			hit_cell = cell
	if hit_cell < 0:
		return false
	var normal_x: float = (ball.at_x_px - closest_x) / closest_px if closest_px > 0 else 0.0
	var normal_y: float = (ball.at_y_px - closest_y) / closest_px if closest_px > 0 else -1.0
	ball.at_x_px = closest_x + normal_x * BALL_RADIUS_PX
	ball.at_y_px = closest_y + normal_y * BALL_RADIUS_PX
	if _bounce(ball, normal_x, normal_y, PLATFORM_BOUNCE, PLATFORM_GRIP):
		ball.passed[hit_cell] = true
		var center_y_px: float = _well.get_center_y_px(hit_cell)
		_add_hit(
			ball, BirdSpawn.Kind.PLATFORM, hit_cell, _well.get_center_x_px(hit_cell), center_y_px
		)
	return true


## 真的彈起來才回傳 true。
func _bounce(ball: Ball, normal_x: float, normal_y: float, bounciness: float, grip: float) -> bool:
	var into_speed: float = -(ball.vx * normal_x + ball.vy * normal_y)
	if into_speed <= 0:
		return false
	var kept: float = 0.0 if into_speed < REST_PX_PER_SEC else bounciness
	ball.vx = (ball.vx + normal_x * into_speed) * grip + normal_x * into_speed * kept
	ball.vy = (ball.vy + normal_y * into_speed) * grip + normal_y * into_speed * kept
	if kept > 0:
		_note_bounce(ball, normal_x, normal_y, into_speed)
	return kept > 0


func _note_bounce(ball: Ball, normal_x: float, normal_y: float, speed: float) -> void:
	ball.bounce_count += 1
	ball.bounce_nx = normal_x
	ball.bounce_ny = normal_y
	ball.bounce_speed = maxf(ball.bounce_speed, speed)
