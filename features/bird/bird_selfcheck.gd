extends RefCounted
## 手機自檢：照固定的 seed 和固定的按法玩幾局，算出來的指紋碼要跟電腦上錄的一樣。
## 難度表用 bird_golden.json 裡凍結的那一份，調 bird.json 不會讓自檢失敗；改了規則或生成才要重錄。

const BirdRules := preload("res://features/bird/bird_rules.gd")
const BirdSpawn := preload("res://features/bird/bird_spawn.gd")
const EndlessHash := preload("res://features/endless/endless_hash.gd")
const EndlessReader := preload("res://features/endless/endless_reader.gd")
const EndlessRng := preload("res://features/endless/endless_rng.gd")
const EndlessTable := preload("res://features/endless/endless_table.gd")
const GoldenJson := preload("res://features/bird/bird_golden.json")

const PRESS_STREAM: int = 2
const RUN_TICKS_MAX: int = 1200
# 每隔這麼多拍射一次，前面幾拍是按著瞄準。
const CYCLE_TICKS: int = 36
const HOLD_TICKS: int = 12
# 手指離雞多遠：左右一樣多，上下偏下面，才掉得深、碰得到比較多東西。
const REACH_PX: int = 400
const REACH_UP_PX: int = 150
const TEXT_RUNNING: String = "自檢中"
const TEXT_PASS: String = "自檢 PASS"
const TEXT_FAIL: String = "自檢 FAIL %s"

var _table: EndlessTable
var _seeds: PackedInt64Array
var _golden_digest: String = ""
var _hash: EndlessHash = EndlessHash.new()
var _rules: BirdRules
var _run_index: int = 0
var _tick: int = 0
var _aim_x_px: int = 0
var _aim_y_px: int = 0
var _text: String = TEXT_RUNNING


func _init() -> void:
	var reader: EndlessReader = EndlessReader.new("bird_golden.json")
	reader.load_resource(GoldenJson)
	_golden_digest = reader.take_text("digest")
	_seeds = reader.take_int_list("seeds")
	_table = EndlessTable.new(
		reader, "config.", BirdSpawn.KNOB_NAMES, BirdSpawn.KNOB_FLOORS, PackedStringArray()
	)
	if not _table.get_errors().is_empty() or _seeds.is_empty():
		push_error("bird_golden.json 讀取失敗：%s" % "；".join(_table.get_errors()))
		_text = TEXT_FAIL % "讀不到答案"
		return
	_rules = BirdRules.new(_table, _seeds[0])


func get_text() -> String:
	return _text


## 一次只算一小段，標題畫面才不會卡住。
func advance(tick_count: int) -> void:
	for tick_index: int in tick_count:
		if _text != TEXT_RUNNING:
			return
		_play_tick()


func _play_tick() -> void:
	var cycle_tick: int = _tick % CYCLE_TICKS
	if cycle_tick == 0:
		var press_rng: EndlessRng = EndlessRng.new(_seeds[_run_index], PRESS_STREAM, _tick)
		_aim_x_px = press_rng.next_below(REACH_PX * 2) - REACH_PX
		_aim_y_px = press_rng.next_below(REACH_PX + REACH_UP_PX) - REACH_UP_PX
	var finger_x_px: int = roundi(_rules.ball.at_x_px) + _aim_x_px
	var finger_y_px: int = roundi(_rules.ball.at_y_px) + _aim_y_px
	_rules.step(cycle_tick < HOLD_TICKS, finger_x_px, finger_y_px)
	_tick += 1
	if _tick % CYCLE_TICKS == 0 or _rules.is_over():
		_rules.write_hash(_hash)
	if _rules.is_over() or _tick >= RUN_TICKS_MAX:
		_next_run()


func _next_run() -> void:
	_run_index += 1
	_tick = 0
	if _run_index < _seeds.size():
		_rules = BirdRules.new(_table, _seeds[_run_index])
		return
	var digest: String = _hash.finish()
	_text = TEXT_PASS if digest == _golden_digest else TEXT_FAIL % digest
