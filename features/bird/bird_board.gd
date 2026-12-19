extends Control
## 記分板：填分數、從下面滑上來、停好才開放「再玩一次」。什麼時候跳出來由畫面決定。

signal settled
signal retry_pressed

const BOARD_SLIDE_SEC: float = 0.35
const BOARD_SLIDE_FROM_PX: float = 1400.0
const HINT_SEED: String = "難度表第 %d 版｜seed %d"

var _board_rest_y: float = 0.0

@onready var _board: Control = %Board
@onready var _score_value: Label = %ScoreValue
@onready var _best_value: Label = %BestValue
@onready var _new_tag: Control = %NewTag
@onready var _retry_button: Button = %RetryButton
@onready var _seed_label: Label = %SeedLabel
@onready var _board_sound: AudioStreamPlayer = %BoardSound
@onready var _record_sound: AudioStreamPlayer = %RecordSound


func _ready() -> void:
	_board_rest_y = _board.position.y
	_retry_button.pressed.connect(retry_pressed.emit)


func fill_score(score: int, best_score: int, is_new_best: bool) -> void:
	_score_value.text = str(score)
	_best_value.text = str(best_score)
	_new_tag.visible = is_new_best


func fill_seed(revision: int, run_seed: int) -> void:
	_seed_label.text = HINT_SEED % [revision, run_seed]


func slide_in() -> void:
	visible = true
	_board_sound.play()
	_board.position.y = _board_rest_y + BOARD_SLIDE_FROM_PX
	var slide: Tween = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	slide.tween_property(_board, "position:y", _board_rest_y, BOARD_SLIDE_SEC)
	# 記分板滑到定位才開放按鈕，滑上來的途中誤觸不算。
	slide.finished.connect(_on_slide_finished)


func _on_slide_finished() -> void:
	_retry_button.disabled = false
	if _new_tag.visible:
		_record_sound.play()
	settled.emit()
