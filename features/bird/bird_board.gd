extends Control
## 記分板：填分數與死因、從下面滑上來。停好之後點畫面任何地方都能重來，由畫面收點擊。

signal settled

const BOARD_SLIDE_SEC: float = 0.25
const BOARD_SLIDE_FROM_PX: float = 1400.0
const MS_PER_SEC: float = 1000.0
const TEXT_TOO_EARLY: String = "早了 %.2f 秒"
const TEXT_TOO_LATE: String = "晚了 %.2f 秒"

var _board_rest_y: float = 0.0
var _is_settled: bool = false

@onready var _board: Control = %Board
@onready var _score_value: Label = %ScoreValue
@onready var _best_value: Label = %BestValue
@onready var _new_tag: Control = %NewTag
@onready var _death_label: Label = %GameOverLabel
@onready var _board_sound: AudioStreamPlayer = %BoardSound
@onready var _record_sound: AudioStreamPlayer = %RecordSound


func _ready() -> void:
	_board_rest_y = _board.position.y


func is_settled() -> bool:
	return _is_settled


func fill_death(error_ms: int) -> void:
	var template: String = TEXT_TOO_EARLY if error_ms < 0 else TEXT_TOO_LATE
	_death_label.text = template % (absi(error_ms) / MS_PER_SEC)


func fill_score(score: int, best_score: int, is_new_best: bool) -> void:
	_score_value.text = str(score)
	_best_value.text = str(best_score)
	_new_tag.visible = is_new_best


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
