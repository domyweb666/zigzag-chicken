extends RefCounted
## 規則：鳥一直往右飛，沿著「正在跟的那一段」的斜率飛；點一下就換成下一段的斜率。
## 每拍沿著鳥自己的方向走固定距離，陡坡往右走得少、緩坡往右走得多。
## 所以玩法只有一件事：在轉角挑對時機點。碰到管壁就死。
## 每秒 60 拍，全整數毫像素。畫面每拍呼叫 step()，其他一律只讀。

enum Action { NONE, TAP }
enum DeathCause { NONE, WALL_TOP, WALL_BOTTOM }

const BirdSpawn := preload("res://features/bird/bird_spawn.gd")
const EndlessTable := preload("res://features/endless/endless_table.gd")

const TICKS_PER_SEC: int = 60
const SEED_MAX: int = 0xFFFFFFFF
# 生成要一直領先鳥一個畫面以上，畫面右邊才不會出現沒牆的空白。
const GEN_AHEAD_MPX: int = 1500 * BirdSpawn.MPX_PER_PX

var _table: EndlessTable
var _run_seed: int = 0
var _tick: int = 0
var _bird_x_mpx: int = 0
var _bird_y_mpx: int = BirdSpawn.FIELD_MID_MPX
var _follow_index: int = 0
var _death_cause: int = DeathCause.NONE
var _segment_index: int = 0
# 第 j 個轉折點，以及從它出發那一段（j 到 j+1）的斜率與速度。
var _node_pos_mpx: PackedInt64Array = PackedInt64Array()
var _node_center_mpx: PackedInt64Array = PackedInt64Array()
var _node_half_mpx: PackedInt64Array = PackedInt64Array()
var _seg_slope_permille: PackedInt64Array = PackedInt64Array()
var _seg_speed_px: PackedInt64Array = PackedInt64Array()
var _seg_hypot_per_million: PackedInt64Array = PackedInt64Array()


func _init(table: EndlessTable, run_seed: int) -> void:
	if run_seed < 0 or run_seed > SEED_MAX:
		push_error("bird_rules：seed 要在 0 到 %d 之間，收到 %d，改用 0" % [SEED_MAX, run_seed])
		run_seed = 0
	_table = table
	_run_seed = run_seed
	var start_node: PackedInt64Array = BirdSpawn.calc_start_node(table)
	_node_pos_mpx.append(start_node[BirdSpawn.NodeField.POS])
	_node_center_mpx.append(start_node[BirdSpawn.NodeField.CENTER])
	_node_half_mpx.append(start_node[BirdSpawn.NodeField.HALF])
	_ensure_generated(GEN_AHEAD_MPX)


func step(action: int) -> void:
	if _death_cause != DeathCause.NONE:
		return
	_tick += 1
	# 點太多下會跟到還沒到的段，那是玩家的失誤，照樣讓他撞牆；只擋住超過已生成的範圍。
	if action == Action.TAP and _follow_index + 1 < _seg_slope_permille.size():
		_follow_index += 1
	var along_mpx: int = _seg_speed_px[_segment_index] * BirdSpawn.MPX_PER_PX / TICKS_PER_SEC
	var step_mpx: int = along_mpx * BirdSpawn.PER_MILLION / _seg_hypot_per_million[_follow_index]
	_bird_x_mpx += step_mpx
	_bird_y_mpx += step_mpx * _seg_slope_permille[_follow_index] / BirdSpawn.PERMILLE
	_ensure_generated(_bird_x_mpx + GEN_AHEAD_MPX)
	while _node_pos_mpx[_segment_index + 1] <= _bird_x_mpx:
		_segment_index += 1
	var center_mpx: int = calc_center_at(_bird_x_mpx)
	var half_mpx: int = calc_half_at(_bird_x_mpx)
	if _bird_y_mpx < center_mpx - half_mpx:
		_death_cause = DeathCause.WALL_TOP
	elif _bird_y_mpx > center_mpx + half_mpx:
		_death_cause = DeathCause.WALL_BOTTOM


func is_over() -> bool:
	return _death_cause != DeathCause.NONE


func get_tick() -> int:
	return _tick


func get_seed() -> int:
	return _run_seed


func get_revision() -> int:
	return _table.get_revision()


## 分數 = 鳥已經飛過幾個轉角。第 0 段是起飛跑道，不算。
func get_progress() -> int:
	return _segment_index


func get_death_cause() -> int:
	return _death_cause


func get_segment_index() -> int:
	return _segment_index


func get_bird_x_mpx() -> int:
	return _bird_x_mpx


func get_bird_y_mpx() -> int:
	return _bird_y_mpx


func get_bird_slope_permille() -> int:
	return _seg_slope_permille[_follow_index]


func get_follow_index() -> int:
	return _follow_index


func get_node_count() -> int:
	return _node_pos_mpx.size()


func get_node_pos_mpx(node_index: int) -> int:
	return _node_pos_mpx[node_index]


func get_node_center_mpx(node_index: int) -> int:
	return _node_center_mpx[node_index]


func get_node_half_mpx(node_index: int) -> int:
	return _node_half_mpx[node_index]


## 中線在 x 的位置，兩個轉折點之間整數線性內插。x 必須落在已生成的範圍裡。
func calc_center_at(at_x_mpx: int) -> int:
	return _interpolate(_node_center_mpx, at_x_mpx)


func calc_half_at(at_x_mpx: int) -> int:
	return _interpolate(_node_half_mpx, at_x_mpx)


func _interpolate(values: PackedInt64Array, at_x_mpx: int) -> int:
	var index: int = _segment_index
	while index > 0 and _node_pos_mpx[index] > at_x_mpx:
		index -= 1
	while _node_pos_mpx[index + 1] <= at_x_mpx:
		index += 1
	var span_mpx: int = _node_pos_mpx[index + 1] - _node_pos_mpx[index]
	var rise: int = values[index + 1] - values[index]
	return values[index] + rise * (at_x_mpx - _node_pos_mpx[index]) / span_mpx


func _ensure_generated(until_x_mpx: int) -> void:
	while _node_pos_mpx[_node_pos_mpx.size() - 1] < until_x_mpx:
		var prev: int = _node_pos_mpx.size() - 1
		var prev_slope: int = 0 if prev == 0 else _seg_slope_permille[prev - 1]
		var made: PackedInt64Array = BirdSpawn.make_node(
			_table, _run_seed, prev + 1, _node_pos_mpx[prev], _node_center_mpx[prev], prev_slope
		)
		_node_pos_mpx.append(made[BirdSpawn.NodeField.POS])
		_node_center_mpx.append(made[BirdSpawn.NodeField.CENTER])
		_node_half_mpx.append(made[BirdSpawn.NodeField.HALF])
		_seg_slope_permille.append(made[BirdSpawn.NodeField.SLOPE])
		_seg_speed_px.append(made[BirdSpawn.NodeField.SPEED])
		_seg_hypot_per_million.append(
			BirdSpawn.calc_hypot_per_million(made[BirdSpawn.NodeField.SLOPE])
		)
