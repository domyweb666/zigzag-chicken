extends RefCounted
## 生成：照 seed 一組一組往下排井裡的東西，也記著每一格現在是什麼、狐狸飄到哪。
## 第 k 組只看 (難度表, seed, k, 已經排了幾排, 前面抽過哪幾組)，不讀玩家，同一個 seed 一定是同一關。

enum Knob {SPIKE_PX_PER_SEC, MIDDLE_PERMILLE, HARD_PERMILLE, GAP_ROWS, BOMB_PERMILLE, CROW_PERMILLE}
## 井裡的一格是什麼。彈簧撞過一次就變成 SPENT_SPRING：照彈，但不再給分。
enum Kind { EMPTY, BOX, PLATFORM, SPRING, SPENT_SPRING, CORN, FOX, BOMB, CROW }
enum Tier { EASY, MIDDLE, HARD }

const BirdLayouts := preload("res://features/bird/bird_layouts.gd")
const EndlessHash := preload("res://features/endless/endless_hash.gd")
const EndlessRng := preload("res://features/endless/endless_rng.gd")
const EndlessTable := preload("res://features/endless/endless_table.gd")

const KNOB_NAMES: PackedStringArray = [
	"spike_px_per_sec",
	"middle_permille",
	"hard_permille",
	"gap_rows",
	"bomb_permille",
	"crow_permille"
]
# 尖刺一定要會動，不然放著不玩也不會死。兩組圖案中間至少空一排，不然會黏成一團。
const KNOB_FLOORS: PackedInt64Array = [1, 0, 0, 1, 0, 0]
const SEED_MAX: int = 0xFFFFFFFF
const COLUMNS: int = 10
const CELL_PX: float = 96.0
const WALL_LEFT_PX: float = 60.0
const WALL_RIGHT_PX: float = 1020.0
const FOX_PX_PER_SEC: float = 260.0
# 離牆這麼近就轉身，尾巴和手才不會插進牆裡。
const FOX_WALL_ROOM_PX: float = 110.0
const CLEAR_ABOVE_PX: float = 200.0
const PERMILLE: int = 1000
const LAYOUT_STREAM: int = 1
# 2 是自檢的按法在用。
const BOMB_STREAM: int = 3
const CROW_STREAM: int = 4
# 同一級裡最近出過的這幾組不再抽，才不會一直看到同一個畫面。
const RECENT_LAYOUTS: int = 6
# 平均幾組圖案放一隻狐狸。
const FOX_ONE_IN: int = 3
# 每往下這麼多排擋一道厚箱子牆。會瞄準的一局大約掉 90 到 110 排，這樣一局碰得到兩道。
const BOX_WALL_EVERY_ROWS: int = 45
# 打穿這麼多道牆之後才會出現炸彈箱。
const BOMB_AFTER_WALLS: int = 1
# 打穿這麼多道牆之後才會出現烏鴉。
const CROW_AFTER_WALLS: int = 2
const MARK_MAYBE_BOX: String = "?"
const KIND_OF_MARK: Dictionary[String, int] = {
	".": Kind.EMPTY,
	"B": Kind.BOX,
	"X": Kind.BOMB,
	"=": Kind.PLATFORM,
	"O": Kind.SPRING,
	"c": Kind.CORN,
	"F": Kind.FOX,
	"V": Kind.CROW,
}

var _table: EndlessTable
var _first_row: int = 0
var _kinds: PackedByteArray = PackedByteArray()
var _foxes: Array[Fox] = []
var _run_seed: int = 0
var _layout_count: int = 0
var _row_count: int = 0
var _last_layout: String = ""
var _box_wall_end_rows: PackedInt32Array = PackedInt32Array()
# 每一級最近抽過第幾組，越後面越新。
var _recent_in_tier: Array[PackedInt32Array] = [
	PackedInt32Array(), PackedInt32Array(), PackedInt32Array()
]


class Fox:
	extends RefCounted
	var cell: int = 0
	var at_x_px: float = 0.0
	var at_y_px: float = 0.0
	var direction: int = 1


func _init(table: EndlessTable, run_seed: int, first_y_px: float) -> void:
	if run_seed < 0 or run_seed > SEED_MAX:
		push_error("bird_spawn：seed 要在 0 到 %d 之間，收到 %d，改用 0" % [SEED_MAX, run_seed])
		run_seed = 0
	_table = table
	_first_row = ceili(first_y_px / CELL_PX)
	_run_seed = run_seed


## 往下補到這個高度為止。
func fill_to(bottom_px: float) -> void:
	while (_first_row + _row_count) * CELL_PX < bottom_px:
		_add_next()


func get_first_row() -> int:
	return _first_row


func get_cell_count() -> int:
	return _kinds.size()


func get_kind(cell: int) -> int:
	return _kinds[cell]


## 撞到的東西從井裡拿掉，彈簧留著但不再給分。已經撞過的彈簧、同一拍先被炸掉的箱子回傳 false。
func take_hit(cell: int, kind: int) -> bool:
	if _kinds[cell] == Kind.SPENT_SPRING or _kinds[cell] == Kind.EMPTY:
		return false
	_kinds[cell] = Kind.SPENT_SPRING if kind == Kind.SPRING else Kind.EMPTY
	if kind == Kind.FOX or kind == Kind.CROW:
		_remove_fox(cell)
	return true


func get_center_x_px(cell: int) -> float:
	return WALL_LEFT_PX + (cell % COLUMNS + 0.5) * CELL_PX


func get_center_y_px(cell: int) -> float:
	return (_first_row + cell / COLUMNS + 0.5) * CELL_PX


func get_foxes() -> Array[Fox]:
	return _foxes


## 狐狸和烏鴉左右飄，碰到牆轉身。已經在畫面上方的拿掉。
func move_foxes(sim_sec: float, camera_y_px: float) -> void:
	for index: int in range(_foxes.size() - 1, -1, -1):
		var fox: Fox = _foxes[index]
		fox.at_x_px += fox.direction * FOX_PX_PER_SEC * sim_sec
		var left_px: float = WALL_LEFT_PX + FOX_WALL_ROOM_PX
		var right_px: float = WALL_RIGHT_PX - FOX_WALL_ROOM_PX
		if fox.at_x_px < left_px or fox.at_x_px > right_px:
			fox.at_x_px = clampf(fox.at_x_px, left_px, right_px)
			fox.direction = -fox.direction
		if fox.at_y_px < camera_y_px - CLEAR_ABOVE_PX:
			_foxes.remove_at(index)


## 尖刺現在每秒往下壓多少。表是一秒一格，中間照比例算，不會一秒跳一下。
func calc_spike_speed(played_parts: int, parts_per_sec: int) -> float:
	var played_sec: int = played_parts / parts_per_sec
	var speed: int = _table.get_value(Knob.SPIKE_PX_PER_SEC, played_sec)
	var next_speed: int = _table.get_value(Knob.SPIKE_PX_PER_SEC, played_sec + 1)
	return speed + float(next_speed - speed) * (played_parts % parts_per_sec) / parts_per_sec


## 每道箱子牆的底邊在哪，由上往下。
func get_box_wall_end_px(wall_index: int) -> float:
	return (_first_row + _box_wall_end_rows[wall_index]) * CELL_PX


func get_box_wall_count() -> int:
	return _box_wall_end_rows.size()


func write_hash(writer: EndlessHash) -> void:
	writer.put_ints([_run_seed, _first_row, _layout_count, _row_count])
	writer.put_bytes(_kinds)
	writer.put_bytes(_last_layout.to_utf8_buffer())
	writer.put_bytes(_box_wall_end_rows.to_byte_array())
	for recent: PackedInt32Array in _recent_in_tier:
		writer.put_bytes(recent.to_byte_array())
	for fox: Fox in _foxes:
		writer.put_ints([fox.cell, fox.direction])
		writer.put_floats([fox.at_x_px, fox.at_y_px])


## 排下一組，連同後面空的那幾排。
func _add_next() -> void:
	var layout_rng: EndlessRng = EndlessRng.new(_run_seed, LAYOUT_STREAM, _layout_count)
	var bomb_rng: EndlessRng = EndlessRng.new(_run_seed, BOMB_STREAM, _layout_count)
	_last_layout = _pick_layout(layout_rng)
	_layout_count += 1
	var bomb_permille: int = _calc_bomb_permille()
	var is_mirrored: bool = layout_rng.next_below(2) == 1
	for line: String in _last_layout.split("/"):
		for column: int in COLUMNS:
			var mark: String = line[COLUMNS - 1 - column if is_mirrored else column]
			if mark == MARK_MAYBE_BOX:
				_kinds.append(Kind.BOX if layout_rng.next_below(2) == 1 else Kind.EMPTY)
			else:
				_kinds.append(KIND_OF_MARK[mark])
			if _kinds[-1] == Kind.BOX and bomb_rng.next_below(PERMILLE) < bomb_permille:
				_kinds[-1] = Kind.BOMB
			if _kinds[-1] == Kind.FOX or _kinds[-1] == Kind.CROW:
				_add_fox(_kinds.size() - 1)
		_row_count += 1
	if _last_layout == BirdLayouts.BOX_WALL:
		_box_wall_end_rows.append(_row_count)
	var gap_rows: int = _table.get_value(Knob.GAP_ROWS, _row_count)
	_row_count += gap_rows
	for gap_cell: int in gap_rows * COLUMNS:
		_kinds.append(Kind.EMPTY)


## 箱子牆多米說過剛好，裡面不放炸彈箱。
func _calc_bomb_permille() -> int:
	if _box_wall_end_rows.size() < BOMB_AFTER_WALLS:
		return 0
	if _last_layout == BirdLayouts.BOX_WALL or _last_layout == BirdLayouts.BOMB_INTRO:
		return 0
	return _table.get_value(Knob.BOMB_PERMILLE, _row_count)


func _add_fox(cell: int) -> void:
	var fox: Fox = Fox.new()
	fox.cell = cell
	fox.at_x_px = get_center_x_px(cell)
	fox.at_y_px = get_center_y_px(cell)
	fox.direction = -1 if cell % COLUMNS < COLUMNS / 2 else 1
	_foxes.append(fox)


func _remove_fox(cell: int) -> void:
	for index: int in _foxes.size():
		if _foxes[index].cell == cell:
			_foxes.remove_at(index)
			return


func _pick_layout(layout_rng: EndlessRng) -> String:
	var fixed_layout: String = _get_fixed_layout()
	if not fixed_layout.is_empty():
		return fixed_layout
	if _last_layout != BirdLayouts.FOX_LANE and layout_rng.next_below(FOX_ONE_IN) == 0:
		return BirdLayouts.FOX_LANE
	# 兩個機率都固定抽，改其中一條曲線才不會牽動另一條。
	var is_middle: bool = _roll_permille(layout_rng, Knob.MIDDLE_PERMILLE)
	var is_hard: bool = _roll_permille(layout_rng, Knob.HARD_PERMILLE)
	if is_hard:
		return _pick_fresh(layout_rng, Tier.HARD, BirdLayouts.HARD)
	if is_middle:
		return _pick_fresh(layout_rng, Tier.MIDDLE, BirdLayouts.MIDDLE)
	return _pick_fresh(layout_rng, Tier.EASY, BirdLayouts.EASY)


## 固定在這個位置出現的圖案：開局、過牆後第一次看到新東西、箱子牆。沒有就回傳空字串。
func _get_fixed_layout() -> String:
	if _layout_count == 0:
		return BirdLayouts.OPENING
	var has_bombs: bool = _table.get_value(Knob.BOMB_PERMILLE, _row_count) > 0
	if has_bombs and _is_first_after_wall(BOMB_AFTER_WALLS):
		return BirdLayouts.BOMB_INTRO
	if _row_count >= BOX_WALL_EVERY_ROWS * (_box_wall_end_rows.size() + 1):
		return BirdLayouts.BOX_WALL
	return BirdLayouts.CROW_LANE if _is_crow_next() else ""


## 不連續出兩隻。用自己的亂數，調烏鴉多寡才不會牽動其他圖案。
func _is_crow_next() -> bool:
	if _box_wall_end_rows.size() < CROW_AFTER_WALLS or _last_layout == BirdLayouts.CROW_LANE:
		return false
	var crow_permille: int = _table.get_value(Knob.CROW_PERMILLE, _row_count)
	if _is_first_after_wall(CROW_AFTER_WALLS):
		return crow_permille > 0
	var crow_rng: EndlessRng = EndlessRng.new(_run_seed, CROW_STREAM, _layout_count)
	return crow_rng.next_below(PERMILLE) < crow_permille


func _is_first_after_wall(wall_count: int) -> bool:
	return _last_layout == BirdLayouts.BOX_WALL and _box_wall_end_rows.size() == wall_count


func _roll_permille(layout_rng: EndlessRng, knob: int) -> bool:
	return layout_rng.next_below(PERMILLE) < _table.get_value(knob, _row_count)


func _pick_fresh(layout_rng: EndlessRng, tier: int, layouts: PackedStringArray) -> String:
	var recent: PackedInt32Array = _recent_in_tier[tier]
	var fresh: PackedInt32Array = PackedInt32Array()
	for index: int in layouts.size():
		if not recent.has(index):
			fresh.append(index)
	var picked: int = fresh[layout_rng.next_below(fresh.size())]
	recent.append(picked)
	if recent.size() > RECENT_LAYOUTS:
		recent.remove_at(0)
	_recent_in_tier[tier] = recent
	return layouts[picked]
