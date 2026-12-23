extends Control
## 記分板：填分數、從下面滑上來。停好之後點畫面任何地方都能重來，由畫面收點擊。

signal settled

const BOARD_SLIDE_SEC: float = 0.25
const BOARD_SLIDE_FROM_PX: float = 1400.0
const TEXT_DEPTH: String = "往下 %d 排"
const TEXT_TO_RECORD: String = "再 %d 分破紀錄"

var _board_rest_y: float = 0.0
var _is_settled: bool = false

@onready var _board: Control = %Board
@onready var _score_value: Label = %ScoreValue
@onready var _best_value: Label = %BestValue
@onready var _new_tag: Control = %NewTag
@onready var _depth_label: Label = %DepthLabel
@onready var _to_record_label: Label = %ToRecordLabel
@onready var _board_sound: AudioStreamPlayer = %BoardSound
@onready var _record_sound: AudioStreamPlayer = %RecordSound


func _ready() -> void:
	_board_rest_y = _board.position.y


func is_settled() -> bool:
	return _is_settled


func fill_score(score: int, best_score: int, is_new_best: bool, deepest_row: int) -> void:
	_score_value.text = str(score)
	_best_value.text = str(best_score)
	_new_tag.visible = is_new_best
	_depth_label.text = TEXT_DEPTH % deepest_row
	# 追平不算破紀錄，所以要多 1 分。
	_to_record_label.text = TEXT_TO_RECORD % (best_score - score + 1)
	_to_record_label.visible = not is_new_best


func slide_in() -> void:
	visible = true
	_board_sound.play()
	_board.position.y = _board_rest_y + BOARD_SLIDE_FROM_PX
	var slide: Tween = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	slide.tween_property(_board, "position:y", _board_rest_y, BOARD_SLIDE_SEC)
	# 記分板滑到定位才收重來的點擊，滑上來的途中誤觸不算。
	slide.finished.connect(_on_slide_finished)


func _on_slide_finished() -> void:
	_is_settled = true
	if _new_tag.visible:
		_record_sound.play()
	settled.emit()
