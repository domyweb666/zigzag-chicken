extends Node2D
## 井裡的東西：照種子一段一段往下生箱子、平台、彈簧、玉米，算球撞到什麼、往哪彈。
## 碰撞自己算，不用引擎物理：同一個種子、同樣的操作，每次飛出來的路線才會一樣。

enum Kind { BOX, PLATFORM, SPRING, CORN }

const EndlessRng := preload("res://features/endless/endless_rng.gd")
const Layouts := preload("res://features/bird/bird_pinball_layouts.gd")
const ThingsTexture := preload("res://features/bird/bird_pinball_things.png")

const CELL_PX: float = 96.0
const COLUMNS: int = 10
const WALL_LEFT_PX: float = 60.0
const WALL_RIGHT_PX: float = 1020.0
const PLATFORM_HEIGHT_PX: float = 48.0
const PICTURE_SCALE: float = 6.0
const PICTURE_FRAMES: int = 8
const BALL_RADIUS_PX: float = 38.0
const SPRING_RADIUS_PX: float = 46.0
const CORN_REACH_PX: float = 66.0

const GRAVITY_PX: float = 2100.0
const SPEED_MAX_PX: float = 2600.0
# 速度超過巡航值就慢慢降下來：射出去那一下很猛，之後自己落下的速度眼睛還跟得上。
const CRUISE_SPEED_PX: float = 1150.0
const CRUISE_PULL_PER_SEC: float = 1.6
const WALL_BOUNCE: float = 0.86
const PLATFORM_BOUNCE: float = 0.68
const PLATFORM_GRIP: float = 0.96
const REST_SPEED_PX: float = 90.0
const SPRING_BOOST: float = 1.25
const SPRING_SPEED_MIN_PX: float = 1500.0
const BOX_KEEP_SPEED: float = 0.95
# 剛射出去夠快就直接貫穿箱子；慢下來以後箱子一樣會碎，但雞會被彈開。
const PLOW_SPEED_PX: float = 1350.0
const BOX_BOUNCE: float = 0.8
# 一步不能走太遠，不然會直接穿過平台。
const STEP_PX: float = 14.0

# 走到第幾格深度開始混進下一級的圖案，走到第幾格全部換完。
const MIDDLE_FROM_ROW: int = 2
const HARD_FROM_ROW: int = 38
const BLEND_ROWS: int = 60
const GAP_ROWS_START: int = 3
const GAP_ROWS_PER: int = 45
const GAP_HEAD_START_ROWS: int = 12
# 同一級裡最近出過的這幾組不再抽，才不會一直看到同一個畫面。
const RECENT_LAYOUTS: int = 6
const RNG_STREAM_LAYOUT: int = 1

# 尖刺最多落後畫面頂端多遠。負的表示一直露在頂端：從開局就看得到，不會被畫面外的東西打回來。
const SPIKE_LAG_PX: float = -70.0
const SPIKE_START_PX_PER_SEC: float = 150.0
const SPIKE_GROW_PX_PER_SEC: float = 10.0
const SPIKE_MAX_PX_PER_SEC: float = 900.0

var _props: Dictionary[Vector2i, Prop] = {}
var _run_seed: int = 0
var _first_row: int = 0
var _next_row: int = 0
var _layout_count: int = 0
var _used_layouts: PackedStringArray = []
var _spike_y_px: float = -SPIKE_LAG_PX
var _spike_sec: float = 0.0

@onready var _spikes: Node2D = %Spikes


class Prop:
	extends RefCounted
	var kind: int = 0
	var cell: Vector2i
	var center: Vector2
	var picture: Sprite2D
	# 彈簧只有第一次給分，之後照彈但變暗：不然在兩個彈簧之間彈來彈去就能一直刷分。
	var is_spent: bool = false


class Ball:
	extends RefCounted
	var position: Vector2
	var velocity: Vector2
	var hits: Array[Prop] = []
	# 撞碎的箱子、真的彈起來那一下撞碎的平台只算一次：要等這一拍算完，畫面才會把它從井裡拿掉。
	var passed: Dictionary[Vector2i, bool] = {}
	var bounce_count: int = 0
	var bounce_speed: float = 0.0
	var bounce_normal: Vector2


func start(run_seed: int, first_y_px: float) -> void:
	_run_seed = run_seed
	_first_row = ceili(first_y_px / CELL_PX)
	_next_row = _first_row
	_spikes.position.y = _spike_y_px


## 往下補到看得到的範圍以外，畫面上方看不到的清掉。
func extend_to(top_px: float, bottom_px: float) -> void:
	while _next_row * CELL_PX < bottom_px:
		_add_layout()
	for cell: Vector2i in _props.keys():
		if (cell.y + 1) * CELL_PX < top_px:
			remove_prop(_props[cell])


func get_spike_y_px() -> float:
	return _spike_y_px


## 尖刺往下壓，越壓越快；畫面往下跑時最多落後一小段。
func push_spikes(sim_sec: float, camera_y_px: float) -> void:
	_spike_sec += sim_sec
	var speed: float = SPIKE_START_PX_PER_SEC + SPIKE_GROW_PX_PER_SEC * _spike_sec
	_spike_y_px += minf(speed, SPIKE_MAX_PX_PER_SEC) * sim_sec
	_spike_y_px = maxf(_spike_y_px, camera_y_px - SPIKE_LAG_PX)
	_spikes.position.y = _spike_y_px


func advance(ball: Ball, sim_sec: float) -> void:
	if sim_sec <= 0:
		return
	ball.velocity.y += GRAVITY_PX * sim_sec
	slow_to_cruise(ball, sim_sec)
	var steps: int = maxi(1, ceili(ball.velocity.length() * sim_sec / STEP_PX))
	for step_index: int in steps:
		ball.position += ball.velocity * sim_sec / steps
		_hit_walls(ball)
		hit_props(ball, true)


func slow_to_cruise(ball: Ball, sim_sec: float) -> void:
	var speed: float = ball.velocity.length()
	if speed > CRUISE_SPEED_PX:
		var kept: float = exp(-CRUISE_PULL_PER_SEC * sim_sec)
		var target: float = CRUISE_SPEED_PX + (speed - CRUISE_SPEED_PX) * kept
		ball.velocity *= minf(target, SPEED_MAX_PX) / speed


func remove_prop(prop: Prop) -> void:
	_props.erase(prop.cell)
	prop.picture.queue_free()


func _hit_walls(ball: Ball) -> void:
	var left_px: float = WALL_LEFT_PX + BALL_RADIUS_PX
	var right_px: float = WALL_RIGHT_PX - BALL_RADIUS_PX
	if ball.position.x >= left_px and ball.position.x <= right_px:
		return
	var normal: Vector2 = Vector2.RIGHT if ball.position.x < left_px else Vector2.LEFT
	ball.position.x = clampf(ball.position.x, left_px, right_px)
	_bounce(ball, normal, WALL_BOUNCE, 1.0)


func hit_props(ball: Ball, is_solid: bool) -> void:
	var middle: Vector2i = Vector2i(
		floori((ball.position.x - WALL_LEFT_PX) / CELL_PX), floori(ball.position.y / CELL_PX)
	)
	for row: int in range(middle.y - 1, middle.y + 2):
		for column: int in range(middle.x - 1, middle.x + 2):
			var cell: Vector2i = Vector2i(column, row)
			if _props.has(cell) and _props[cell].kind != Kind.PLATFORM:
				_touch(ball, _props[cell])
	# 先處理壓得最深的平台：在一排平台上滾的時候，才不會被下一塊的角絆到。
	for pass_index: int in 2:
		if not is_solid or not _push_out_of_platform(ball, middle):
			return


func _touch(ball: Ball, prop: Prop) -> void:
	var away: Vector2 = ball.position - prop.center
	if prop.kind == Kind.SPRING:
		if away.length() < SPRING_RADIUS_PX + BALL_RADIUS_PX:
			_spring_off(ball, prop, away)
		return
	if ball.passed.has(prop.cell):
		return
	var gap: Vector2 = away
	if prop.kind == Kind.BOX:
		var half: Vector2 = Vector2.ONE * CELL_PX / 2
		gap = away - away.clamp(-half, half)
	if gap.length() >= (CORN_REACH_PX if prop.kind == Kind.CORN else BALL_RADIUS_PX):
		return
	ball.passed[prop.cell] = true
	ball.hits.append(prop)
	if prop.kind == Kind.CORN:
		return
	if ball.velocity.length() < PLOW_SPEED_PX:
		_bounce(ball, gap.normalized(), BOX_BOUNCE, 1.0)
	else:
		ball.velocity *= BOX_KEEP_SPEED


func _spring_off(ball: Ball, prop: Prop, away: Vector2) -> void:
	var normal: Vector2 = away.normalized() if away.length() > 1.0 else Vector2.UP
	ball.position = prop.center + normal * (SPRING_RADIUS_PX + BALL_RADIUS_PX)
	var speed: float = maxf(ball.velocity.length() * SPRING_BOOST, SPRING_SPEED_MIN_PX)
	if ball.velocity.dot(normal) < 0:
		ball.velocity = ball.velocity.bounce(normal)
	ball.velocity = (ball.velocity.normalized() + normal * 0.5).normalized() * speed
	ball.hits.append(prop)
	_note_bounce(ball, normal, speed)


func _push_out_of_platform(ball: Ball, middle: Vector2i) -> bool:
	var hit: Prop = null
	var closest: Vector2 = Vector2.ZERO
	var closest_px: float = BALL_RADIUS_PX
	for row: int in range(middle.y - 1, middle.y + 2):
		for column: int in range(middle.x - 1, middle.x + 2):
			var cell: Vector2i = Vector2i(column, row)
			if not _props.has(cell) or _props[cell].kind != Kind.PLATFORM or ball.passed.has(cell):
				continue
			var corner: Vector2 = Vector2(WALL_LEFT_PX + column * CELL_PX, row * CELL_PX)
			var far_corner: Vector2 = corner + Vector2(CELL_PX, PLATFORM_HEIGHT_PX)
			var candidate: Vector2 = ball.position.clamp(corner, far_corner)
			if ball.position.distance_to(candidate) < closest_px:
				closest_px = ball.position.distance_to(candidate)
				closest = candidate
				hit = _props[cell]
	if closest_px >= BALL_RADIUS_PX:
		return false
	var normal: Vector2 = (ball.position - closest) / closest_px if closest_px > 0 else Vector2.UP
	ball.position = closest + normal * BALL_RADIUS_PX
	if _bounce(ball, normal, PLATFORM_BOUNCE, PLATFORM_GRIP):
		ball.passed[hit.cell] = true
		ball.hits.append(hit)
	return true


func _bounce(ball: Ball, normal: Vector2, bounciness: float, grip: float) -> bool:
	var into_speed: float = -ball.velocity.dot(normal)
	if into_speed <= 0:
		return false
	var along: Vector2 = ball.velocity + normal * into_speed
	var kept: float = 0.0 if into_speed < REST_SPEED_PX else bounciness
	ball.velocity = along * grip + normal * into_speed * kept
	if kept > 0:
		_note_bounce(ball, normal, into_speed)
	return kept > 0


func _note_bounce(ball: Ball, normal: Vector2, speed: float) -> void:
	ball.bounce_count += 1
	ball.bounce_normal = normal
	ball.bounce_speed = maxf(ball.bounce_speed, speed)


func _add_layout() -> void:
	var rng: EndlessRng = EndlessRng.new(_run_seed, RNG_STREAM_LAYOUT, _layout_count)
	var layout: String = Layouts.OPENING if _layout_count == 0 else _pick_layout(rng)
	var is_mirrored: bool = rng.next_below(2) == 1
	for line: String in layout.split("/"):
		for column: int in COLUMNS:
			var from_column: int = COLUMNS - 1 - column if is_mirrored else column
			var mark: String = line[from_column]
			if mark == "?":
				mark = "B" if rng.next_below(2) == 1 else "."
			if mark != ".":
				_add_prop(Vector2i(column, _next_row), "B=Oc".find(mark))
		_next_row += 1
	var depth: int = _next_row - _first_row + GAP_HEAD_START_ROWS
	_next_row += maxi(1, GAP_ROWS_START - depth / GAP_ROWS_PER)
	_layout_count += 1


func _pick_layout(rng: EndlessRng) -> String:
	# 深度從第一排箱子算起：長短螢幕的起點不同，同一個種子還是要同一關。
	var depth: int = _next_row - _first_row
	var layouts: PackedStringArray = Layouts.EASY
	if depth - MIDDLE_FROM_ROW > rng.next_below(BLEND_ROWS):
		layouts = Layouts.MIDDLE
	if depth - HARD_FROM_ROW > rng.next_below(BLEND_ROWS):
		layouts = Layouts.HARD
	var recent: PackedStringArray = []
	for index: int in range(_used_layouts.size() - 1, -1, -1):
		if recent.size() < RECENT_LAYOUTS and layouts.has(_used_layouts[index]):
			recent.append(_used_layouts[index])
	var fresh: PackedStringArray = []
	for layout: String in layouts:
		if not recent.has(layout):
			fresh.append(layout)
	var picked: String = fresh[rng.next_below(fresh.size())]
	_used_layouts.append(picked)
	return picked


func _add_prop(cell: Vector2i, kind: int) -> void:
	var prop: Prop = Prop.new()
	prop.kind = kind
	prop.cell = cell
	prop.center = Vector2(WALL_LEFT_PX, 0) + (Vector2(cell) + Vector2(0.5, 0.5)) * CELL_PX
	prop.picture = Sprite2D.new()
	prop.picture.texture = ThingsTexture
	prop.picture.hframes = PICTURE_FRAMES
	prop.picture.frame = kind
	prop.picture.scale = Vector2.ONE * PICTURE_SCALE
	prop.picture.position = prop.center
	add_child(prop.picture)
	_props[cell] = prop
