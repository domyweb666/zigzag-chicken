extends Control
## 成就頁：18 個徽章一次看完，沒拿到的是暗的。結束畫面的成就卡也由這裡填，圖和顏色才會一樣。

const BirdAchievements := preload("res://features/bird/bird_achievements.gd")
const SaveStore := preload("res://features/save/save_store.gd")

const COLUMNS: int = 3
const COLUMN_PX: float = 340.0
const ROW_PX: float = 248.0
const LONG_ROW_PX: float = 286.0
const TOP_PX: float = 176.0
const LONG_TOP_PX: float = 300.0
const TITLE_ABOVE_PX: float = 150.0
const BOTTOM_PX: float = 26.0
const LONG_BOTTOM_PX: float = 110.0
const GOLD: Color = Color("fbf236")
const LOCKED_TITLE: Color = Color("8a90a8")
const LOCKED_CONDITION: Color = Color("6a7088")
const LOCKED_FRAME: Color = Color("595f76")
# 照 BirdAchievements.Tier 的順序：銅、銀、金。
const TIER_COLORS: PackedColorArray = [Color("d9854a"), Color("cbdbfc"), Color("fbd236")]
const TEXT_TITLE: String = "成就　%d/%d"
const TEXT_PROGRESS: String = "%d/%d"

@onready var _page_title: Label = %PageTitle
@onready var _cells: Control = %BadgeCells
@onready var _first_cell: Control = %BadgeCell
@onready var _back_button: Control = %BackButton


func _ready() -> void:
	var view_size: Vector2 = get_viewport_rect().size
	var is_long: bool = view_size.y > view_size.x * 2
	_cells.position.y = LONG_TOP_PX if is_long else TOP_PX
	_page_title.position.y = _cells.position.y - TITLE_ABOVE_PX
	_back_button.position.y -= LONG_BOTTOM_PX if is_long else BOTTOM_PX


func open(run: BirdAchievements, store: SaveStore) -> void:
	_page_title.text = TEXT_TITLE % [run.get_got_count(store), run.badges.size()]
	var view_size: Vector2 = get_viewport_rect().size
	var row_px: float = LONG_ROW_PX if view_size.y > view_size.x * 2 else ROW_PX
	for badge: BirdAchievements.Badge in run.badges:
		if badge.picture >= _cells.get_child_count():
			_cells.add_child(_first_cell.duplicate())
		var cell: Control = _cells.get_child(badge.picture) as Control
		cell.position = Vector2(
			badge.picture % COLUMNS * COLUMN_PX, badge.picture / COLUMNS * row_px
		)
		_fill(cell, badge, store.has_badge(badge.id))
	visible = true


## 按到「回去」就關掉，回傳 true。
func take_press(at_px: Vector2) -> bool:
	if not _back_button.get_global_rect().has_point(at_px):
		return false
	visible = false
	return true


func fill_card(card: Control, badge: BirdAchievements.Badge, is_got: bool) -> void:
	_fill(card, badge, is_got)
	var frame: Panel = card.get_node("Frame") as Panel
	frame.self_modulate = TIER_COLORS[badge.tier] if is_got else LOCKED_FRAME


## 還沒拿到的那張：寫現在到多少，底下一條進度。這是下一個目標，字要亮，不能像成就頁那樣暗。
func fill_progress(card: Control, badge: BirdAchievements.Badge, reached: int) -> void:
	for label_name: String in ["Title", "Condition"]:
		var label: Label = card.get_node(label_name) as Label
		label.self_modulate = Color.WHITE
	var count_label: Label = card.get_node("CountLabel") as Label
	count_label.text = TEXT_PROGRESS % [reached, badge.goal]
	var progress_bar: ProgressBar = card.get_node("Bar") as ProgressBar
	progress_bar.visible = true
	progress_bar.max_value = badge.goal
	progress_bar.value = reached


func _fill(holder: Control, badge: BirdAchievements.Badge, is_got: bool) -> void:
	var picture: Sprite2D = holder.get_node("Picture") as Sprite2D
	picture.frame = badge.picture + (0 if is_got else picture.hframes)
	var title: Label = holder.get_node("Title") as Label
	title.text = badge.title
	title.self_modulate = GOLD if is_got else LOCKED_TITLE
	var condition: Label = holder.get_node("Condition") as Label
	condition.text = badge.condition
	condition.self_modulate = Color.WHITE if is_got else LOCKED_CONDITION
