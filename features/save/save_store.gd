extends RefCounted
## 最高分的存檔與讀檔。手機上讀寫檔案只准在這支，存和讀寫在一起，改一邊就兩邊一起改。
## 存檔的時機只有一個：一局結算後，畫面呼叫 submit_score()。
## 檔案壞掉、被改成奇怪的數字、讀不到、寫不進去，最高分一律回到 0，並把要給玩家看的提示放在 get_problem()。

const SAVE_PATH: String = "user://best_score.json"
# 先寫到暫存檔再換名字：寫到一半當機時，舊的存檔還完整，不會留下半個檔案。
const TEMP_PATH: String = "user://best_score.json.tmp"
const FORMAT_VERSION: int = 2
# 第 1 版存的是折線雞的最高分，跟彈珠雞的分數不能比，讀到就安靜地從 0 開始（多米 2026-12-23 核准）。
const ZIGZAG_FORMAT_VERSION: int = 1
const KEY_FORMAT: String = "format"
const KEY_BEST: String = "best_score"
# 一局要連玩好幾個小時才到得了一百萬分，超過這個數字只可能是檔案被改過。
const BEST_SCORE_MAX: int = 1000000
const PROBLEM_BROKEN: String = "最高分的存檔壞掉了，從 0 重新算"
const PROBLEM_WRITE: String = "最高分存不進去，這次的紀錄沒有留下來"

var _best_score: int = 0
var _problem: String = ""
var _needs_repair: bool = false


func _init() -> void:
	_load_best()


func get_best_score() -> int:
	return _best_score


## 空字串代表一切正常；有字就要顯示在畫面上。
func get_problem() -> String:
	return _problem


## 一局結算時呼叫。破紀錄回傳 true。存檔壞過的話，這局結束也會重寫一份好的蓋掉它。
func submit_score(score: int) -> bool:
	if score < 0 or score > BEST_SCORE_MAX:
		push_error("save_store：分數 %d 不合理，不存" % score)
		return false
	var is_new_best: bool = score > _best_score
	if not is_new_best and not _needs_repair:
		return false
	# 寫不進去時，這次開著的期間還是記得新的最高分（畫面才不會一邊說新紀錄、一邊顯示舊分數），
	# 但標記要重寫，下一局結束再試一次。
	_best_score = maxi(score, _best_score)
	if not _write_best(_best_score):
		_problem = PROBLEM_WRITE
		_needs_repair = true
		return is_new_best
	_needs_repair = false
	_problem = ""
	return is_new_best


func _load_best() -> void:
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
	var best_score: int = _read_best(saved)
	if best_score < 0:
		_mark_broken("存檔的內容不對：%s" % text.left(80))
		return
	_best_score = best_score


## 格式不對回傳 -1，折線雞的舊存檔回傳 0。
func _read_best(saved: Dictionary) -> int:
	if not saved.has(KEY_FORMAT) or not saved.has(KEY_BEST):
		return -1
	if not _is_whole_number(saved[KEY_FORMAT]) or not _is_whole_number(saved[KEY_BEST]):
		return -1
	var format_number: float = saved[KEY_FORMAT]
	var best_number: float = saved[KEY_BEST]
	if int(format_number) == ZIGZAG_FORMAT_VERSION:
		return 0
	if int(format_number) != FORMAT_VERSION:
		return -1
	if best_number < 0 or best_number > BEST_SCORE_MAX:
		return -1
	return int(best_number)


# Godot 把 JSON 的數字一律讀成 float，這裡確認它是數字而且沒有小數。
func _is_whole_number(raw: Variant) -> bool:
	if typeof(raw) == TYPE_INT:
		return true
	if typeof(raw) != TYPE_FLOAT:
		return false
	var number: float = raw
	return number == floorf(number)


func _mark_broken(reason: String) -> void:
	push_error("save_store：%s，最高分回到 0" % reason)
	_best_score = 0
	_problem = PROBLEM_BROKEN
	_needs_repair = true


func _write_best(best_score: int) -> bool:
	var file: FileAccess = FileAccess.open(TEMP_PATH, FileAccess.WRITE)
	if file == null:
		push_error("save_store：開不了暫存檔（錯誤碼 %d）" % FileAccess.get_open_error())
		return false
	file.store_string(JSON.stringify({KEY_FORMAT: FORMAT_VERSION, KEY_BEST: best_score}))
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
