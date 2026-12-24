extends Control
## 彈珠雞的字和背景：雲、分數、背景的大連擊數、撞到東西跳出來的加分、開場提示、集氣槽、搖桿、天空的顏色。只顯示，不算分。

const BirdScoreRules := preload("res://features/bird/bird_score_rules.gd")
const BirdSpawn := preload("res://features/bird/bird_spawn.gd")

const DROPPED_COLOR: Color = Color(0.62, 0.62, 0.72)
# 螢幕長超過寬的兩倍，頂端 175 px 有瀏海或動態島，分數往下移才不會被遮到。
const NOTCH_DROP_PX: float = 85.0
const COMBO_COLORS: PackedColorArray = [
	Color("ffffff"),
	Color("ffffff"),
	Color("fbf236"),
	Color("fbf236"),
	Color("fbf236"),
	Color("df7126"),
	Color("df7126"),
	Color("d95763"),
	Color("d95763"),
	Color("d95763"),
]
const COMBO_ALPHA: float = 0.75
const COMBO_PUNCH_SCALE: float = 1.5
const COMBO_PUNCH_SEC: float = 0.14
const COMBO_FADE_SEC: float = 0.35
const POINTS_RISE_PX: float = 120.0
const POINTS_EDGE_PX: float = 20.0
const POINTS_SEC: float = 0.55
const SCORE_PUNCH_SCALE: float = 1.25
# 連擊的音一次爬一階（大調音階，單位半音），爬到頂就停在最高音，再高會刺耳。
const COMBO_SEMITONES: PackedInt32Array = [0, 2, 4, 5, 7, 9, 11, 12, 14, 16]
const SEMITONES_PER_OCTAVE: float = 12.0
const CLOUD_PARALLAX: float = 0.25
const CLOUD_MARGIN_PX: float = 60.0
# 每打穿一道箱子牆換一種：白天、黃昏、晚上、地底，然後從白天再來一輪。地底看不到雲。
const SKY_COLORS: PackedColorArray = [
	Color("5fcde4"), Color("f0a08c"), Color("3f3f74"), Color("323c39")
]
# 乘在原圖上的倍率，超過 1 才能把深咖啡色的土調成藍色和灰色。
const DIRT_TINTS: PackedColorArray = [
	Color(1.0, 1.0, 1.0), Color(1.35, 1.0, 0.95), Color(0.6, 1.05, 2.0), Color(0.8, 1.5, 1.7)
]
const CLOUD_TINTS: PackedColorArray = [
	Color(1.0, 1.0, 1.0), Color(1.25, 1.0, 0.8), Color(0.45, 0.5, 0.7), Color(1.0, 1.0, 1.0, 0.0)
]
const SCENERY_FADE_SEC: float = 0.4
const FINGER_TICKS: int = 40
const FLASH_SEC: float = 0.25
# 搖桿頭最多離中心這麼遠，手指滑得更遠也只停在圈上。
const STICK_REACH_PX: float = 84.0
const TEXT_COMBO: String = "x%d"
const TEXT_POINTS: String = "+%d"
const TEXT_TO_BEST: String = "最高分 %d"
const TEXT_CHARGE: String = "集氣 %d/%d"
const TEXT_BURNING: String = "貫穿中！"
const CHARGE_COLOR: Color = Color("d9a066")
# 再撞幾個就滿的時候換亮色，提醒玩家現在斷掉很可惜。
const CHARGE_NEAR_FULL: int = 12
const NEAR_FULL_COLOR: Color = Color("fbf236")
const BURNING_COLOR: Color = Color("df7126")
const CHARGE_PUNCH_SCALE: float = 1.3
const TEXT_RECORD: String = "新紀錄！"
# 已經出貨的版本都連到這裡，網頁不准搬家。
const PRIVACY_URL: String = "https://domyweb.org/tools/marblechicken/privacy/"
const RECORD_PUNCH_SCALE: float = 2.5
const RECORD_PUNCH_SEC: float = 0.5

var _combo_tween: Tween
var _points_tween: Tween
var _score_tween: Tween
var _idle_tick: int = 0
var _walls_passed: int = 0
var _best_score: int = 0
var _has_passed_best: bool = false
var _is_burning: bool = false
var _charge_fill: StyleBoxFlat

@onready var _score_label: Label = %ScoreLabel
@onready var _best_label: Label = %BestLabel
@onready var _ready_group: Control = %ReadyGroup
@onready var _combo_label: Label = %ComboLabel
@onready var _points_label: Label = %PointsLabel
@onready var _save_notice: Label = %SaveNotice
@onready var _finger: Sprite2D = %Finger
@onready var _stick: Node2D = %Stick
@onready var _stick_knob: Sprite2D = %StickKnob
@onready var _privacy_button: Control = %PrivacyButton
@onready var _flash: ColorRect = %Flash
@onready var _sky: ColorRect = %Sky
@onready var _clouds: Node2D = %Clouds
@onready var _dirt: Node2D = %Dirt
@onready var _charge_bar: ProgressBar = %ChargeBar
@onready var _charge_label: Label = %ChargeLabel
@onready var _hit_sound: AudioStreamPlayer = %HitSound
@onready var _record_sound: AudioStreamPlayer = %RecordSound


func _ready() -> void:
	var view_size: Vector2 = get_viewport_rect().size
	if view_size.y > view_size.x * 2:
		offset_top = NOTCH_DROP_PX
	_charge_fill = _charge_bar.get_theme_stylebox("fill") as StyleBoxFlat
	_charge_bar.pivot_offset = _charge_bar.size / 2


func open(best_score: int, problem: String) -> void:
	_best_score = best_score
	_best_label.text = TEXT_TO_BEST % best_score
	_best_label.visible = best_score > 0
	show_problem(problem)


func play_idle() -> void:
	_idle_tick += 1
	_finger.frame = (_idle_tick / FINGER_TICKS) % 2


## 標題畫面按到「隱私權政策」就打開網頁，回傳 true，這一下不能算開始遊戲。
func take_ready_press(at_px: Vector2) -> bool:
	if not _privacy_button.get_global_rect().has_point(at_px):
		return false
	OS.shell_open(PRIVACY_URL)
	return true


func move_clouds(camera_y_px: float, view_height_px: float) -> void:
	var span_px: float = view_height_px + CLOUD_MARGIN_PX * 2
	for cloud: Node2D in _clouds.get_children():
		var home_px: float = cloud.get_index() * span_px / _clouds.get_child_count()
		var moved_px: float = fposmod(home_px - camera_y_px * CLOUD_PARALLAX, span_px)
		cloud.position.y = roundf(moved_px - CLOUD_MARGIN_PX)


## 掉到下一道牆的底邊以下就換背景。被彈回牆上面不換回去，不然會一直閃。
func change_scenery(ball_y_px: float, well: BirdSpawn) -> void:
	if _walls_passed >= well.get_box_wall_count():
		return
	if ball_y_px < well.get_box_wall_end_px(_walls_passed):
		return
	_walls_passed += 1
	var scenery: int = _walls_passed % SKY_COLORS.size()
	var fade: Tween = create_tween().set_parallel()
	fade.tween_property(_sky, "color", SKY_COLORS[scenery], SCENERY_FADE_SEC)
	fade.tween_property(_dirt, "modulate", DIRT_TINTS[scenery], SCENERY_FADE_SEC)
	fade.tween_property(_clouds, "modulate", CLOUD_TINTS[scenery], SCENERY_FADE_SEC)


func flash() -> void:
	_flash.visible = true
	create_tween().tween_property(_flash, "modulate:a", 0.0, FLASH_SEC)


func hide_ready() -> void:
	_ready_group.visible = false
	_score_label.visible = true
	_charge_bar.visible = true


## 集氣槽：平常是撞了幾個，著火時倒著退，看得出還能貫穿多久。
func show_charge(tally: BirdScoreRules) -> void:
	if tally.is_burning():
		_charge_bar.max_value = BirdScoreRules.BURN_PARTS
		_charge_bar.value = tally.burn_parts
		_charge_label.text = TEXT_BURNING
		_charge_fill.bg_color = BURNING_COLOR
	else:
		_charge_bar.max_value = BirdScoreRules.FULL_CHARGE
		_charge_bar.value = tally.charge
		_charge_label.text = TEXT_CHARGE % [tally.charge, BirdScoreRules.FULL_CHARGE]
		var is_near_full: bool = tally.charge >= CHARGE_NEAR_FULL
		_charge_fill.bg_color = NEAR_FULL_COLOR if is_near_full else CHARGE_COLOR
	if tally.is_burning() and not _is_burning:
		_punch(create_tween(), _charge_bar, CHARGE_PUNCH_SCALE)
	_is_burning = tally.is_burning()


## 搖桿出現在手指按下去的地方，瞄準的時候才看得到。
func show_stick(is_shown: bool, center_px: Vector2, push_px: Vector2) -> void:
	_stick.visible = is_shown
	_stick.position = center_px
	_stick_knob.position = push_px.limit_length(STICK_REACH_PX)


func play_hit_sound(combo: int) -> void:
	var semitones: int = COMBO_SEMITONES[mini(combo, COMBO_SEMITONES.size()) - 1]
	_hit_sound.pitch_scale = pow(2.0, semitones / SEMITONES_PER_OCTAVE)
	_hit_sound.play()


## 撞到東西：分數跳一下，背景的連擊數放大，加的分從撞到的地方飄起來。
func pop_hit(score: int, combo: int, points: int, world_pos: Vector2) -> void:
	_score_label.text = str(score)
	_score_label.pivot_offset = _score_label.size / 2
	_score_tween = _restart_tween(_score_tween)
	_punch(_score_tween, _score_label, SCORE_PUNCH_SCALE)
	# 第一次玩還沒有最高分，每一分都是新紀錄，不用慶祝。
	if _best_score > 0 and score > _best_score and not _has_passed_best:
		_celebrate_record()
	_combo_label.text = TEXT_COMBO % combo
	_combo_label.pivot_offset = _combo_label.size / 2
	_combo_label.modulate = COMBO_COLORS[mini(combo, COMBO_COLORS.size()) - 1]
	# 只撞到一個還不算連擊，大字留給第二個以後。
	_combo_label.modulate.a = COMBO_ALPHA if combo > 1 else 0.0
	_combo_tween = _restart_tween(_combo_tween)
	_punch(_combo_tween, _combo_label, COMBO_PUNCH_SCALE)
	_points_label.text = TEXT_POINTS % points
	_points_label.position = world_pos - _points_label.size / 2
	var right_px: float = get_viewport_rect().size.x - POINTS_EDGE_PX - _points_label.size.x
	_points_label.position.x = clampf(_points_label.position.x, POINTS_EDGE_PX, right_px)
	_points_label.pivot_offset = _points_label.size / 2
	_points_label.modulate = COMBO_COLORS[mini(combo, COMBO_COLORS.size()) - 1]
	_points_tween = _restart_tween(_points_tween)
	var top_px: float = _points_label.position.y - POINTS_RISE_PX
	_points_tween.tween_property(_points_label, "position:y", top_px, POINTS_SEC)
	_points_tween.parallel().tween_property(_points_label, "modulate:a", 0.0, POINTS_SEC).set_ease(
		Tween.EASE_IN
	)


## 途中超過最高分的那一下。遊戲不停。
func _celebrate_record() -> void:
	_has_passed_best = true
	_record_sound.play()
	_best_label.text = TEXT_RECORD
	# 往下放大，才不會蓋到上面的分數。
	_best_label.pivot_offset = Vector2(_best_label.size.x / 2, 0.0)
	_best_label.scale = Vector2.ONE * RECORD_PUNCH_SCALE
	var punch: Tween = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	punch.tween_property(_best_label, "scale", Vector2.ONE, RECORD_PUNCH_SEC)


func show_problem(problem: String) -> void:
	_save_notice.text = problem


## 記分板跳出來時，飛行中的字收掉。
func hide_flight() -> void:
	_score_label.visible = false
	_best_label.visible = false
	_charge_bar.visible = false
	drop_combo()


## 斷掉的連擊數先變灰再淡掉，才看得出是斷了。
func drop_combo() -> void:
	_combo_label.modulate = Color(DROPPED_COLOR, _combo_label.modulate.a)
	_combo_tween = _restart_tween(_combo_tween)
	_combo_tween.tween_property(_combo_label, "modulate:a", 0.0, COMBO_FADE_SEC)


func _restart_tween(old_tween: Tween) -> Tween:
	if old_tween != null:
		old_tween.kill()
	return create_tween()


func _punch(tween: Tween, label: Control, from_scale: float) -> void:
	label.scale = Vector2.ONE * from_scale
	tween.tween_property(label, "scale", Vector2.ONE, COMBO_PUNCH_SEC)
