extends Control
## 記分板：死掉之後結算、存檔、播廣告，然後滑上來，數分數、列明細、跳出成就。
## 點擊由畫面收了再交過來：動畫沒跑完時點空白處，直接跳到最後。

signal ad_started
signal opened

const AdsPlayer := preload("res://features/ads/ads_player.gd")
const BirdAchievements := preload("res://features/bird/bird_achievements.gd")
const BirdBadges := preload("res://features/bird/bird_badges.gd")
const BirdPose := preload("res://features/bird/bird_pose.gd")
const BirdRules := preload("res://features/bird/bird_rules.gd")
const SaveStore := preload("res://features/save/save_store.gd")

const OPEN_DELAY_SEC: float = 0.6
# 全螢幕廣告整片都能點，要等更久，死前狂點的那幾下才不會按到廣告。
const AD_DELAY_SEC: float = 1.0
const SLIDE_SEC: float = 0.25
const SLIDE_FROM_PX: float = 2400.0
const COUNT_SEC: float = 0.6
const LINE_SEC: float = 0.12
const LINE_PITCH_STEP: float = 0.12
const POP_SEC: float = 0.3
const POP_SCALE: float = 1.5
const BADGE_SEC: float = 0.3
const HOP_PX: float = 60.0
const HOP_SEC: float = 0.22
# 動畫全部加起來也不會超過這麼久，跳到最後時一次推完。
const SKIP_SEC: float = 60.0
# 橫幅廣告在最上面，內容要從它下面開始。長螢幕還要讓開瀏海和最底下的橫條。
const TOP_PX: float = 205.0
const LONG_TOP_PX: float = 260.0
const BOTTOM_PX: float = 26.0
const LONG_BOTTOM_PX: float = 110.0
# 圖上一列有 24 個角度，第 2 個是臉斜斜朝右。
const CHICKEN_COLUMN: int = 2
const GOLD: Color = Color("fbf236")
const TEXT_DEAD: String = "被尖刺追上了"
const TEXT_RECORD: String = "新紀錄！"
const TEXT_DEPTH: String = "掉到第 %d 排"
const TEXT_DEPTH_TIME: String = "掉到第 %d 排，撐了 %d 秒"
const TEXT_FIRST_RECORD: String = "第一個紀錄"
const TEXT_MORE: String = "比原本多 %d 分"
const TEXT_TO_RECORD: String = "再 %d 分破紀錄"
const TEXT_BEST: String = "最高分"
const TEXT_OLD_BEST: String = "原本紀錄"
const TEXT_SOURCES: String = "撞碎箱子 %d 個\n引爆炸彈 %d 個\n狐狸和烏鴉 %d 隻\n彈簧和玉米 %d 個"
const TEXT_POINTS: String = "+%d\n+%d\n+%d\n+%d"
const TEXT_SUMMARY: String = "最長連擊 x%d　貫穿 %d 次"
const TEXT_GOT: String = "拿到 %d 個成就！"
const TEXT_GOT_MORE: String = "拿到 %d 個成就！按成就看全部"
const TEXT_NEXT: String = "下一個成就"
const TEXT_ALL_GOT: String = "成就全部拿到了！"
const TEXT_BADGES: String = "成就　%d/%d"

var _run: BirdAchievements
var _store: SaveStore
var _fresh: Array[BirdAchievements.Badge] = []
var _score: int = 0
var _is_new_best: bool = false
var _is_settled: bool = false
var _reveal: Tween

@onready var _board: Control = %Board
@onready var _results: Control = %Results
@onready var _buttons: Control = %BoardButtons
@onready var _hen: Sprite2D = %BoardHen
@onready var _title: Label = %BoardTitle
@onready var _subtitle: Label = %BoardSubtitle
@onready var _score_frame: Panel = %ScoreFrame
@onready var _score_value: Label = %ScoreValue
@onready var _best_caption: Label = %BestCaption
@onready var _best_value: Label = %BestValue
@onready var _record_bar: ProgressBar = %RecordBar
@onready var _record_label: Label = %RecordLabel
@onready var _source_names: Label = %SourceNames
@onready var _source_points: Label = %SourcePoints
@onready var _summary: Label = %SummaryLabel
@onready var _badge_caption: Label = %BadgeCaption
@onready var _cards: Array[Control] = [%BadgeCard1, %BadgeCard2]
@onready var _confetti: CPUParticles2D = %Confetti
@onready var _retry_button: Control = %RetryButton
@onready var _badges_button: Control = %BadgesButton
@onready var _badges_label: Label = %BadgesLabel
@onready var _badge_page: BirdBadges = %BadgePage
@onready var _board_sound: AudioStreamPlayer = %BoardSound
@onready var _record_sound: AudioStreamPlayer = %RecordSound
@onready var _line_sound: AudioStreamPlayer = %LineSound
@onready var _badge_sound: AudioStreamPlayer = %BadgeSound


func _ready() -> void:
	var view_size: Vector2 = get_viewport_rect().size
	var is_long: bool = view_size.y > view_size.x * 2
	_results.position.y = LONG_TOP_PX if is_long else TOP_PX
	_buttons.position.y -= LONG_BOTTOM_PX if is_long else BOTTOM_PX


## 一局結束時呼叫一次：存檔、決定要不要播廣告，再把記分板叫出來。
func close_round(run: BirdAchievements, store: SaveStore, score: int) -> void:
	_run = run
	_store = store
	_score = score
	var old_best: int = store.get_best_score()
	_is_new_best = store.add_round(score, run.get_boxes(), run.deepest_row, run.longest_combo)
	_fresh = run.take_new(store, score, old_best)
	store.write()
	_fill_score(score, old_best)
	_fill_badges()
	AdsPlayer.count_round()
	# 破紀錄是最開心的一刻，不拿廣告打斷，順延到下一局。
	if not _is_new_best and AdsPlayer.is_full_screen_due():
		get_tree().create_timer(AD_DELAY_SEC).timeout.connect(_show_full_screen_ad)
		return
	get_tree().create_timer(OPEN_DELAY_SEC).timeout.connect(_slide_in)


## 玩家點了畫面。要重來才回傳 true。
func take_press(at_px: Vector2) -> bool:
	# 記分板滑到定位才收點擊，滑上來的途中誤觸不算。
	if not _is_settled:
		return false
	if _badge_page.visible:
		if _badge_page.take_press(at_px):
			_show_banner()
		return false
	if _retry_button.get_global_rect().has_point(at_px):
		return true
	if _reveal.is_running():
		_reveal.custom_step(SKIP_SEC)
	elif _badges_button.get_global_rect().has_point(at_px):
		AdsPlayer.hide_banner()
		_badge_page.open(_run, _store)
	return false


func _fill_score(score: int, old_best: int) -> void:
	var survived_sec: int = _run.ticks / BirdRules.TICKS_PER_SEC
	_title.text = TEXT_RECORD if _is_new_best else TEXT_DEAD
	_subtitle.text = TEXT_DEPTH % _run.deepest_row
	_record_label.text = TEXT_TO_RECORD % (old_best - score + 1)
	_record_bar.max_value = maxi(old_best, 1)
	if _is_new_best:
		_subtitle.text = TEXT_MORE % (score - old_best) if old_best > 0 else TEXT_FIRST_RECORD
		_record_label.text = TEXT_DEPTH_TIME % [_run.deepest_row, survived_sec]
		for label: Label in [_title, _score_value, _record_label]:
			label.self_modulate = GOLD
		_score_frame.self_modulate = GOLD
	var row: int = BirdPose.Row.EXCITED if _is_new_best else BirdPose.Row.DIZZY
	_hen.frame = row * _hen.hframes + CHICKEN_COLUMN
	_best_caption.text = TEXT_OLD_BEST if _is_new_best else TEXT_BEST
	_best_value.text = str(old_best)
	_source_names.text = TEXT_SOURCES % Array(_run.counts)
	_source_points.text = TEXT_POINTS % Array(_run.points)
	_summary.text = TEXT_SUMMARY % [_run.longest_combo, _run.burns]
	_show_lines(0)
	_show_count(0)


## 這一局拿到的，放得下幾張放幾張。沒拿到就放最接近的那一個。
func _fill_badges() -> void:
	_badges_label.text = TEXT_BADGES % [_run.get_got_count(_store), _run.badges.size()]
	var next: BirdAchievements.Badge = _run.get_next(_store)
	for card: Control in _cards:
		card.visible = false
	if _fresh.size() > _cards.size():
		_badge_caption.text = TEXT_GOT_MORE % _fresh.size()
	elif not _fresh.is_empty():
		_badge_caption.text = TEXT_GOT % _fresh.size()
	else:
		_badge_caption.text = TEXT_ALL_GOT if next == null else TEXT_NEXT
	if not _fresh.is_empty():
		_badge_caption.self_modulate = GOLD
	for index: int in mini(_fresh.size(), _cards.size()):
		_badge_page.fill_card(_cards[index], _fresh[index], true)
	if _fresh.is_empty() and next != null:
		_badge_page.fill_card(_cards[0], next, false)
		_badge_page.fill_progress(_cards[0], next, _run.get_reached(_store, next))


func _show_full_screen_ad() -> void:
	ad_started.emit()
	AdsPlayer.show_full_screen(_slide_in)


func _slide_in() -> void:
	opened.emit()
	visible = true
	_board_sound.play()
	_board.position.y = SLIDE_FROM_PX
	var slide: Tween = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	slide.tween_property(_board, "position:y", 0.0, SLIDE_SEC)
	slide.finished.connect(_on_slide_finished)


func _on_slide_finished() -> void:
	_is_settled = true
	_show_banner()
	_reveal = create_tween()
	_reveal.tween_method(_show_count, 0, _score, COUNT_SEC)
	for line: int in _run.counts.size():
		_reveal.tween_callback(_show_lines.bind(line + 1))
		_reveal.tween_interval(LINE_SEC)
	if _is_new_best:
		_reveal.tween_callback(_celebrate)
		_reveal.tween_interval(POP_SEC)
	for index: int in mini(maxi(_fresh.size(), 1), _cards.size()):
		if _badge_caption.text != TEXT_ALL_GOT:
			_reveal.tween_callback(_pop_card.bind(_cards[index]))
			_reveal.tween_interval(BADGE_SEC)


# 存檔出問題的提示也在畫面頂端，那一局讓給提示，不放橫幅。
func _show_banner() -> void:
	if _store.get_problem().is_empty():
		AdsPlayer.show_banner()


func _show_count(shown_score: int) -> void:
	_score_value.text = str(shown_score)
	_record_bar.value = shown_score


func _show_lines(line_count: int) -> void:
	_source_names.max_lines_visible = line_count
	_source_points.max_lines_visible = line_count
	_summary.visible = line_count == _run.counts.size()
	if line_count > 0:
		_line_sound.pitch_scale = 1 + line_count * LINE_PITCH_STEP
		_line_sound.play()


func _celebrate() -> void:
	_record_sound.play()
	_confetti.emitting = true
	_pop(_title)
	_pop(_score_value)
	var rest_y: float = _hen.position.y
	var hop: Tween = create_tween().set_loops().set_trans(Tween.TRANS_QUAD)
	hop.tween_property(_hen, "position:y", rest_y - HOP_PX, HOP_SEC).set_ease(Tween.EASE_OUT)
	hop.tween_property(_hen, "position:y", rest_y, HOP_SEC).set_ease(Tween.EASE_IN)


func _pop_card(card: Control) -> void:
	card.visible = true
	if not _fresh.is_empty():
		_badge_sound.play()
		_pop(card)


func _pop(shown: Control) -> void:
	shown.pivot_offset = shown.size / 2
	shown.scale = Vector2.ONE * POP_SCALE
	var punch: Tween = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	punch.tween_property(shown, "scale", Vector2.ONE, POP_SEC)
