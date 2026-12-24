extends RefCounted
## 最高分、累計數字、拿到的成就的存檔與讀檔。手機上讀寫檔案只准在這支，存和讀寫在一起，改一邊就兩邊一起改。
## 存檔的時機只有一個：一局結算後，記分板先 add_round()、add_badges()，最後呼叫一次 write()。
## 檔案壞掉、被改成奇怪的數字、讀不到，全部回到 0，並把要給玩家看的提示放在 get_problem()。

const SAVE_PATH: String = "user://best_score.json"
# 先寫到暫存檔再換名字：寫到一半當機時，舊的存檔還完整，不會留下半個檔案。
const TEMP_PATH: String = "user://best_score.json.tmp"
const FORMAT_VERSION: int = 3
# 第 2 版只有最高分，照樣讀進來，其他從 0 開始（多米 2026-12-24 核准）。
const BEST_ONLY_FORMAT_VERSION: int = 2
# 第 1 版存的是折線雞的最高分，跟彈珠雞的分數不能比，讀到就安靜地從 0 開始（多米 2026-12-23 核准）。
const ZIGZAG_FORMAT_VERSION: int = 1
const KEY_FORMAT: String = "format"
const KEY_BEST: String = "best_score"
const KEY_ROUNDS: String = "rounds"
const KEY_BOXES: String = "total_boxes"
const KEY_DEEPEST: String = "deepest_row"
const KEY_COMBO: String = "longest_combo"
const KEY_BADGES: String = "badges"
# 一局要連玩好幾個小時才到得了一百萬分，超過這個數字只可能是檔案被改過。
const BEST_SCORE_MAX: int = 1000000
# 累計的數字給得很寬，同樣只擋被改過的檔案。
const TOTAL_MAX: int = 1000000000
const BADGES_MAX: int = 1000
const PROBLEM_BROKEN: String = "存檔壞掉了，最高分和成就從 0 重新算"
const PROBLEM_WRITE: String = "存檔寫不進去，這次的紀錄沒有留下來"

var _best_score: int = 0
var _rounds: int = 0
var _total_boxes: int = 0
var _deepest_row: int = 0
var _longest_combo: int = 0
var _badges: PackedStringArray = PackedStringArray()
var _problem: String = ""


func _init() -> void:
	_load_file()


func get_best_score() -> int:
	return _best_score


func get_total_boxes() -> int:
	return _total_boxes


func get_deepest_row() -> int:
	return _deepest_row


func get_longest_combo() -> int:
	return _longest_combo


func has_badge(badge_id: String) -> bool:
	return _badges.has(badge_id)


## 空字串代表一切正常；有字就要顯示在畫面上。
func get_problem() -> String:
	return _problem


## 把一局加進來，還不寫檔。破紀錄回傳 true。
func add_round(score: int, boxes: int, deepest_row: int, longest_combo: int) -> bool:
	if score < 0 or score > BEST_SCORE_MAX:
		push_error("save_store：分數 %d 不合理，這局不算" % score)
		return false
	var is_new_best: bool = score > _best_score
	_best_score = maxi(score, _best_score)
	_rounds += 1
	_total_boxes = mini(_total_boxes + maxi(boxes, 0), TOTAL_MAX)
	_deepest_row = maxi(deepest_row, _deepest_row)
	_longest_combo = maxi(longest_combo, _longest_combo)
	return is_new_best


func add_badges(badge_ids: PackedStringArray) -> void:
	for badge_id: String in badge_ids:
		if not _badges.has(badge_id):
			_badges.append(badge_id)


## 每局結束寫一次。存檔壞過的話，這時會換成一份好的。
func write() -> void:
	_problem = "" if _write_file() else PROBLEM_WRITE


func _load_file() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var file: FileAccess = FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file == null:
		_mark_broken("打不開存檔（錯誤碼 %d）" % FileAccess.get_open_error())
		return
	var text: String = file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		_mark_broken("存檔不是正確的 JSON")
		return
	var saved: Dictionary = parsed
	if not _read_saved(saved):
		_mark_broken("存檔的內容不對：%s" % text.left(80))


## 格式不對回傳 false。折線雞的舊存檔算對，但什麼都不拿。
func _read_saved(saved: Dictionary) -> bool:
	var format: int = _read_number(saved, KEY_FORMAT, TOTAL_MAX)
	if format == ZIGZAG_FORMAT_VERSION:
		return true
	if format != BEST_ONLY_FORMAT_VERSION and format != FORMAT_VERSION:
		return false
	_best_score = _read_number(saved, KEY_BEST, BEST_SCORE_MAX)
	if format == BEST_ONLY_FORMAT_VERSION:
		return _best_score >= 0
	_rounds = _read_number(saved, KEY_ROUNDS, TOTAL_MAX)
	_total_boxes = _read_number(saved, KEY_BOXES, TOTAL_MAX)
	_deepest_row = _read_number(saved, KEY_DEEPEST, TOTAL_MAX)
	_longest_combo = _read_number(saved, KEY_COMBO, TOTAL_MAX)
	var lowest: int = mini(mini(_best_score, _rounds), mini(_total_boxes, _deepest_row))
	return mini(lowest, _longest_combo) >= 0 and _read_badges(saved)


## 缺了、不是整數、太大或是負的，都回傳 -1。
func _read_number(saved: Dictionary, key: String, highest: int) -> int:
	if not saved.has(key) or not _is_whole_number(saved[key]):
		return -1
	var number: float = saved[key]
	return int(number) if number >= 0 and number <= highest else -1


func _read_badges(saved: Dictionary) -> bool:
	if not saved.has(KEY_BADGES) or typeof(saved[KEY_BADGES]) != TYPE_ARRAY:
		return false
	var saved_badges: Array = saved[KEY_BADGES]
	if saved_badges.size() > BADGES_MAX:
		return false
	for raw: Variant in saved_badges:
		if typeof(raw) != TYPE_STRING:
			return false
		var badge_id: String = raw
		if not _badges.has(badge_id):
			_badges.append(badge_id)
	return true


# Godot 把 JSON 的數字一律讀成 float，這裡確認它是數字而且沒有小數。
func _is_whole_number(raw: Variant) -> bool:
	if typeof(raw) == TYPE_INT:
		return true
	if typeof(raw) != TYPE_FLOAT:
		return false
	var number: float = raw
	return number == floorf(number)


func _mark_broken(reason: String) -> void:
	push_error("save_store：%s，全部回到 0" % reason)
	_best_score = 0
	_rounds = 0
	_total_boxes = 0
	_deepest_row = 0
	_longest_combo = 0
	_badges.clear()
	_problem = PROBLEM_BROKEN


func _write_file() -> bool:
	var file: FileAccess = FileAccess.open(TEMP_PATH, FileAccess.WRITE)
	if file == null:
		push_error("save_store：開不了暫存檔（錯誤碼 %d）" % FileAccess.get_open_error())
		return false
	var saved: Dictionary = {
		KEY_FORMAT: FORMAT_VERSION,
		KEY_BEST: _best_score,
		KEY_ROUNDS: _rounds,
		KEY_BOXES: _total_boxes,
		KEY_DEEPEST: _deepest_row,
		KEY_COMBO: _longest_combo,
		KEY_BADGES: Array(_badges),
	}
	file.store_string(JSON.stringify(saved))
	var write_error: int = file.get_error()
	file.close()
	if write_error != OK:
		push_error("save_store：寫暫存檔失敗（錯誤碼 %d）" % write_error)
		return false
	var rename_error: int = DirAccess.rename_absolute(TEMP_PATH, SAVE_PATH)
	if rename_error != OK:
		push_error("save_store：暫存檔換成正式存檔失敗（錯誤碼 %d）" % rename_error)
		return false
	return true
