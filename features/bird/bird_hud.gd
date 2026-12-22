extends Control
## 飛行中的字：分數、離最高分還差幾分、晚轉提示。只顯示，不算分。
## 全部放在畫面頂端的固定位置：跟著雞跑會蓋到下一段路。

# 螢幕長超過寬的兩倍，頂端就有瀏海或動態島，最深約佔 175 px。分數原本從 110 px 開始，往下移才不會被遮到。
const NOTCH_DROP_PX: float = 85.0
const POP_SEC: float = 0.7
const POP_PUNCH_SCALE: float = 1.4
const POP_PUNCH_SEC: float = 0.15
const TEXT_LATE: String = "千鈞一髮 x%d"
const TEXT_TO_BEST: String = "離最高分 %d"
const TEXT_NEW_BEST: String = "新紀錄！"

var _pop_tween: Tween

@onready var _score_label: Label = %ScoreLabel
@onready var _goal_label: Label = %GoalLabel
@onready var _pop_label: Label = %PopLabel


func _ready() -> void:
	var view_size: Vector2 = get_viewport_rect().size
	if view_size.y > view_size.x * 2:
		offset_top = NOTCH_DROP_PX


func show_score(score: int, best_score: int) -> void:
	_score_label.text = str(score)
	# 第一局還沒有最高分，沒有目標可以追。晚轉提示出現時，同一個位置先讓給它。
	_goal_label.visible = best_score > 0 and not _pop_label.visible
	var points_left: int = best_score - score + 1
	_goal_label.text = TEXT_NEW_BEST if points_left <= 0 else TEXT_TO_BEST % points_left


func pop_late(combo: int) -> void:
	if _pop_tween != null:
		_pop_tween.kill()
	_pop_label.text = TEXT_LATE % combo
	_pop_label.pivot_offset = _pop_label.size / 2
	_pop_label.scale = Vector2.ONE * POP_PUNCH_SCALE
	_pop_label.visible = true
	_pop_tween = create_tween()
	_pop_tween.tween_property(_pop_label, "scale", Vector2.ONE, POP_PUNCH_SEC)
	_pop_tween.tween_interval(POP_SEC - POP_PUNCH_SEC)
	_pop_tween.tween_callback(_pop_label.hide)
