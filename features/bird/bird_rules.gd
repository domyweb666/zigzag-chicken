extends RefCounted
## 規則：按住瞄準、放手射出去，撞碎東西算連擊，被頂端的尖刺追上就死。
## 每秒 60 拍。慢動作和頓格用「這一拍走幾成」（千分比）來記，所以時間累積起來都是整數。
## 畫面每拍呼叫 step()，不加底線的欄位給畫面讀，不准改。

enum DeathCause { NONE, SPIKES }
## 這一拍發生的事，畫面靠它播聲音和特效。
enum Event { SHOT, IGNITED, KNOCKED, COMBO_DROPPED }

const BirdFlightRules := preload("res://features/bird/bird_flight_rules.gd")
const BirdScoreRules := preload("res://features/bird/bird_score_rules.gd")
const BirdSpawn := preload("res://features/bird/bird_spawn.gd")
const EndlessHash := preload("res://features/endless/endless_hash.gd")
const EndlessTable := preload("res://features/endless/endless_table.gd")

const TICKS_PER_SEC: int = 60
const PERMILLE: int = BirdSpawn.PERMILLE
const PARTS_PER_MS: int = BirdScoreRules.PARTS_PER_MS
const PARTS_PER_SEC: int = TICKS_PER_SEC * PERMILLE
const START_X_PX: float = 540.0
# 雞平常離畫面頂端這麼遠。每支手機都一樣，尖刺的遠近才一樣，最高分才能互相比。
const CHICKEN_BELOW_TOP_PX: float = 936.0
const FIRST_BOX_BELOW_PX: float = 290.0
# 生成要一直領先畫面頂端這麼多，最長的手機下面才不會出現空白。
const GEN_AHEAD_PX: float = 2540.0
# 鏡頭每拍追上目標的比例：每秒追 11 倍，換算成一拍是 1 - e 的 -11/60 次方。
const CAMERA_CATCH: float = 0.167509
const SHOT_PX_PER_SEC: float = 2300.0
const SHOTS_MAX: int = 3
const REFILL_PARTS: int = 1000 * PARTS_PER_MS
const SLOW_PERMILLE: int = 150
# 0.07 秒走完整段慢下來的過程。
const SLOW_STEP_PERMILLE: int = 238
# 手指離雞比這個近就分不出是哪個方向，箭頭維持原來的方向。
const AIM_DEAD_ZONE_PX: float = 70.0
const AIM_MAX_TICKS: int = 150
const AIM_STILL_PX_PER_SEC: float = 150.0
const FOX_POINTS: int = 80
const CROW_POINTS: int = 30
const BONUS_POINTS: Dictionary[int, int] = {
	BirdSpawn.Kind.FOX: FOX_POINTS, BirdSpawn.Kind.CROW: CROW_POINTS
}
const CALM_PX_PER_SEC: float = 280.0
const CALM_PARTS: int = 450 * PARTS_PER_MS
# 著火一開始尖刺往上退，退這麼久、每秒退這麼多。最多退到畫面頂端。
const SPIKE_LIFT_PARTS: int = 400 * PARTS_PER_MS
const SPIKE_LIFT_PX_PER_SEC: float = 1500.0
# 尖刺最高只退到畫面頂端下面這麼多：從開局就看得到，不會被畫面外的東西打回來。
const SPIKE_SHOWN_PX: float = 70.0
# 剛射出去就撞到尖刺，手上還有羽毛就只被打回來：往上射失手不該直接死。
const RESCUE_PARTS: int = 600 * PARTS_PER_MS
# 打回來之後的一小段時間，從腳下的平台彈上去再碰到尖刺也不算死，不然等於沒救。
const KNOCK_GRACE_PARTS: int = 500 * PARTS_PER_MS
const KNOCK_PX_PER_SEC: float = 1500.0
# 照試玩版實際停的拍數。設定寫 0.05 秒和 0.1 秒，但小數誤差讓它各多停一拍，多米認可的是這個手感。
const HIT_STOP_TICKS: int = 4
const FOX_STOP_TICKS: int = 7
# 一口氣貫穿一排箱子時，後面幾個頓短一點，不然會覺得卡。
const CHAIN_STOP_TICKS: int = 2
const CHAIN_TICKS: int = 9

var ball: BirdFlightRules.Ball = BirdFlightRules.Ball.new()
var well: BirdSpawn
var flight: BirdFlightRules
var tally: BirdScoreRules = BirdScoreRules.new()
# 這一拍被炸碎的箱子，不含雞自己撞到的。跟 _events 一樣每拍清掉，只給畫面看。
var blasted: Array[BirdFlightRules.Hit] = []
var camera_y_px: float = 0.0
var spike_y_px: float = SPIKE_SHOWN_PX
var pace_permille: int = PERMILLE
# 箭頭的方向，長度是 1。
var aim_x: float = 0.0
var aim_y: float = 1.0
var aim_ticks: int = 0
var is_aiming: bool = false
var shots: int = SHOTS_MAX
# 這一拍實際走了幾成，頓格時是 0。
var _moved_permille: int = 0
var _played_parts: int = 0
var _hit_stop_ticks: int = 0
var _since_smash_ticks: int = CHAIN_TICKS
var _events: Dictionary[int, bool] = {}
var _death_cause: int = DeathCause.NONE
var _was_held: bool = false
var _is_pressing: bool = false
var _refill_parts: int = 0
var _since_shot_parts: int = RESCUE_PARTS
var _since_knock_parts: int = KNOCK_GRACE_PARTS
var _calm_parts: int = 0


func _init(table: EndlessTable, run_seed: int) -> void:
	ball.at_x_px = START_X_PX
	ball.at_y_px = CHICKEN_BELOW_TOP_PX
	well = BirdSpawn.new(table, run_seed, CHICKEN_BELOW_TOP_PX + FIRST_BOX_BELOW_PX)
	flight = BirdFlightRules.new(well)
	well.fill_to(camera_y_px + GEN_AHEAD_PX)


## 手指的位置是井裡的座標，沒按著的時候不會用到。
func step(is_held: bool, finger_x_px: int, finger_y_px: int) -> void:
	if is_over():
		return
	_events.clear()
	blasted.clear()
	_take_finger(is_held, finger_x_px, finger_y_px)
	_set_pace()
	_fly()
	_update_aim(1, finger_x_px, finger_y_px)
	_update_pressure()
	camera_y_px += maxf((ball.at_y_px - CHICKEN_BELOW_TOP_PX - camera_y_px) * CAMERA_CATCH, 0.0)
	well.move_foxes(get_sim_sec(), camera_y_px)
	_move_spikes()
	if ball.at_y_px - BirdFlightRules.BALL_RADIUS_PX < spike_y_px:
		_touch_spikes()
	well.fill_to(camera_y_px + GEN_AHEAD_PX)


func is_over() -> bool:
	return _death_cause != DeathCause.NONE


func get_death_cause() -> int:
	return _death_cause


## 往下掉到第幾排。
func get_progress() -> int:
	return maxi(floori(ball.at_y_px / BirdSpawn.CELL_PX) - well.get_first_row(), 0)


func write_hash(writer: EndlessHash) -> void:
	var counted: PackedInt64Array = [tally.score, tally.combo, tally.charge, tally.burn_parts]
	counted.append_array([shots, pace_permille, _death_cause])
	writer.put_ints(counted)
	writer.put_ints([_played_parts, _hit_stop_ticks, _since_smash_ticks, _refill_parts, aim_ticks])
	writer.put_ints([_since_shot_parts, _since_knock_parts, _calm_parts, _moved_permille])
	writer.put_ints([int(is_aiming), int(_was_held), int(_is_pressing), int(tally.is_scoring)])
	writer.put_floats([camera_y_px, spike_y_px, aim_x, aim_y])
	ball.write_hash(writer)
	well.write_hash(writer)


func has_event(event: int) -> bool:
	return _events.has(event)


## 這一拍在井裡走了幾秒。慢動作時比較短，頓格時是 0。
func get_sim_sec() -> float:
	return float(_moved_permille) / PARTS_PER_SEC


func _take_finger(is_held: bool, finger_x_px: int, finger_y_px: int) -> void:
	if is_held and not _was_held:
		_is_pressing = true
		_update_aim(0, finger_x_px, finger_y_px)
	elif not is_held:
		_is_pressing = false
		if is_aiming:
			_shoot()
	_was_held = is_held


func _set_pace() -> void:
	var change: int = (SLOW_PERMILLE if is_aiming else PERMILLE) - pace_permille
	pace_permille += clampi(change, -SLOW_STEP_PERMILLE, SLOW_STEP_PERMILLE)
	_moved_permille = 0 if _hit_stop_ticks > 0 else pace_permille
	_hit_stop_ticks = maxi(_hit_stop_ticks - 1, 0)
	_since_smash_ticks += 1
	_played_parts += _moved_permille


func _fly() -> void:
	tally.burn_down(_moved_permille)
	ball.is_burning = tally.is_burning()
	flight.advance(ball, get_sim_sec())
	for hit: BirdFlightRules.Hit in ball.hits:
		_take_hit(hit)
	if tally.is_burning() and not ball.is_burning:
		_events[Event.IGNITED] = true


func _take_hit(hit: BirdFlightRules.Hit) -> void:
	var is_fresh: bool = well.take_hit(hit.cell, hit.kind)
	if hit.kind == BirdSpawn.Kind.PLATFORM:
		# 連射不會斷連擊，踩到平台才斷：平台要躲，一直射才會比放著看划算。
		_drop_combo()
	if hit.kind == BirdSpawn.Kind.PLATFORM or not is_fresh:
		return
	if hit.kind == BirdSpawn.Kind.CROW and not ball.is_burning:
		_lose_feather(hit)
		return
	_calm_parts = 0
	var is_fox: bool = hit.kind == BirdSpawn.Kind.FOX
	shots = SHOTS_MAX if is_fox or hit.kind == BirdSpawn.Kind.CORN else mini(shots + 1, SHOTS_MAX)
	tally.score_hit(hit, BONUS_POINTS[hit.kind] if BONUS_POINTS.has(hit.kind) else 0)
	if hit.kind == BirdSpawn.Kind.BOMB:
		blasted.append_array(tally.take_blast(well, hit.cell))
	elif not is_fox and hit.kind != BirdSpawn.Kind.BOX:
		return
	_hit_stop_ticks = CHAIN_STOP_TICKS if _since_smash_ticks < CHAIN_TICKS else HIT_STOP_TICKS
	_hit_stop_ticks = FOX_STOP_TICKS if is_fox else _hit_stop_ticks
	_since_smash_ticks = 0


## 烏鴉叼走一根羽毛，連擊也斷。瞄到一半剩下零根就射不出去，瞄準取消。
func _lose_feather(hit: BirdFlightRules.Hit) -> void:
	hit.is_theft = true
	shots = maxi(shots - 1, 0)
	if shots == 0:
		is_aiming = false
		_is_pressing = false
	_drop_combo()


func _drop_combo() -> void:
	if tally.drop_combo():
		_events[Event.COMBO_DROPPED] = true


## 手指沒動、雞在動，方向也會變，所以每一拍都要重算。按太久會自動射出去。
func _update_aim(ticks: int, finger_x_px: int, finger_y_px: int) -> void:
	if _is_pressing and not is_aiming and shots > 0:
		is_aiming = true
		aim_ticks = 0
		# 手指直接按在雞身上時，先用現在飛的方向；幾乎停著就往正下方，往上會撞尖刺。
		aim_x = 0.0
		aim_y = 1.0
		if ball.get_speed() >= AIM_STILL_PX_PER_SEC:
			aim_x = ball.vx / ball.get_speed()
			aim_y = ball.vy / ball.get_speed()
	if not is_aiming:
		return
	var to_x: float = finger_x_px - ball.at_x_px
	var to_y: float = finger_y_px - ball.at_y_px
	var to_px: float = sqrt(to_x * to_x + to_y * to_y)
	if to_px > AIM_DEAD_ZONE_PX:
		aim_x = to_x / to_px
		aim_y = to_y / to_px
	aim_ticks += ticks
	if aim_ticks >= AIM_MAX_TICKS:
		_shoot()


func _shoot() -> void:
	is_aiming = false
	_is_pressing = false
	shots -= 1
	_refill_parts = 0
	tally.is_scoring = true
	_since_shot_parts = 0
	ball.launch(aim_x * SHOT_PX_PER_SEC, aim_y * SHOT_PX_PER_SEC)
	pace_permille = PERMILLE
	_hit_stop_ticks = 0
	_events[Event.SHOT] = true


func _update_pressure() -> void:
	_since_shot_parts += _moved_permille
	_since_knock_parts += _moved_permille
	_calm_parts = _calm_parts + _moved_permille if ball.get_speed() < CALM_PX_PER_SEC else 0
	if _calm_parts > CALM_PARTS:
		tally.is_scoring = false
		_drop_combo()
	_refill_parts = _refill_parts + _moved_permille if shots == 0 else 0
	if _refill_parts >= REFILL_PARTS:
		shots = 1


## 尖刺往下壓，越壓越快；畫面往下跑時最多落後到畫面頂端。
func _move_spikes() -> void:
	var speed: float = well.calc_spike_speed(_played_parts, PARTS_PER_SEC)
	if tally.burn_parts > BirdScoreRules.BURN_PARTS - SPIKE_LIFT_PARTS:
		speed -= SPIKE_LIFT_PX_PER_SEC
	spike_y_px = maxf(spike_y_px + speed * get_sim_sec(), camera_y_px + SPIKE_SHOWN_PX)


func _touch_spikes() -> void:
	if _since_knock_parts < KNOCK_GRACE_PARTS:
		ball.vy = absf(ball.vy)
	elif _since_shot_parts < RESCUE_PARTS and shots > 0:
		_knock_down()
	else:
		is_aiming = false
		_death_cause = DeathCause.SPIKES


## 被尖刺打回來：羽毛全掉光，所以下一次再撞到就會死，不會卡在尖刺裡一直觸發。
func _knock_down() -> void:
	is_aiming = false
	_is_pressing = false
	shots = 0
	_since_shot_parts = RESCUE_PARTS
	_since_knock_parts = 0
	tally.is_scoring = false
	_drop_combo()
	ball.knock_down(spike_y_px, KNOCK_PX_PER_SEC)
	_events[Event.KNOCKED] = true
