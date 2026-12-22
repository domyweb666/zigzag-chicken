extends Control
## 彈珠雞的字和特效：碎片、雲、分數、背景的大連擊數、撞到東西跳出來的加分、開場提示、結算。只顯示，不算分。

const Field := preload("res://features/bird/bird_pinball_field.gd")

const SPENT_COLOR: Color = Color(0.62, 0.62, 0.72)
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
const BOARD_FROM_PX: float = 1500.0
const BOARD_SLIDE_SEC: float = 0.22
# 連擊的音一次爬一階（大調音階，單位半音），爬到頂就停在最高音，再高會刺耳。
const COMBO_SEMITONES: PackedInt32Array = [0, 2, 4, 5, 7, 9, 11, 12, 14, 16]
const SEMITONES_PER_OCTAVE: float = 12.0
const CLOUD_PARALLAX: float = 0.25
const CLOUD_MARGIN_PX: float = 60.0
const FINGER_TICKS: int = 40
const FLASH_SEC: float = 0.25
const TEXT_COMBO: String = "x%d"
const TEXT_POINTS: String = "+%d"
const TEXT_TO_BEST: String = "最高分 %d"

var _combo_tween: Tween
var _points_tween: Tween
var _score_tween: Tween
var _is_board_ready: bool = false
var _idle_tick: int = 0

@onready var _score_label: Label = %ScoreLabel
@onready var _best_label: Label = %BestLabel
@onready var _ready_group: Control = %ReadyGroup
@onready var _combo_label: Label = %ComboLabel
@onready var _points_label: Label = %PointsLabel
@onready var _board_group: Control = %BoardGroup
@onready var _board: Control = %Board
@onready var _score_value: Label = %ScoreValue
@onready var _best_value: Label = %BestValue
@onready var _new_tag: Control = %NewTag
@onready var _save_notice: Label = %SaveNotice
@onready var _finger: Sprite2D = %Finger
@onready var _flash: ColorRect = %Flash
@onready var _clouds: Node2D = %Clouds
@onready var _wood_shards: CPUParticles2D = %WoodShards
@onready var _corn_shards: CPUParticles2D = %CornShards
@onready var _flying_shards: Node2D = %FlyingShards
@onready var _hit_sound: AudioStreamPlayer = %HitSound


func _ready() -> void:
	var view_size: Vector2 = get_viewport_rect().size
	if view_size.y > view_size.x * 2:
		offset_top = NOTCH_DROP_PX


func open(best_score: int, problem: String) -> void:
	_best_label.text = TEXT_TO_BEST % best_score
	_best_label.visible = best_score > 0
	_save_notice.text = problem


func play_idle() -> void:
	_idle_tick += 1
	_finger.frame = (_idle_tick / FINGER_TICKS) % 2


func move_clouds(camera_y_px: float, view_height_px: float) -> void:
	var span_px: float = view_height_px + CLOUD_MARGIN_PX * 2
	for cloud: Node2D in _clouds.get_children():
		var home_px: float = cloud.get_index() * span_px / _clouds.get_child_count()
		var moved_px: float = fposmod(home_px - camera_y_px * CLOUD_PARALLAX, span_px)
		cloud.position.y = roundf(moved_px - CLOUD_MARGIN_PX)


func flash() -> void:
	_flash.visible = true
	create_tween().tween_property(_flash, "modulate:a", 0.0, FLASH_SEC)


func hide_ready() -> void:
	_ready_group.visible = false
	_score_label.visible = true


func play_hit_sound(combo: int) -> void:
	var semitones: int = COMBO_SEMITONES[mini(combo, COMBO_SEMITONES.size()) - 1]
	_hit_sound.pitch_scale = pow(2.0, semitones / SEMITONES_PER_OCTAVE)
	_hit_sound.play()


## 撞到東西：分數跳一下，背景的連擊數放大，加的分從撞到的地方飄起來。
func pop_hit(score: int, combo: int, points: int, world_pos: Vector2) -> void:
	_score_label.text = str(score)
	_score_label.pivot_offset = _score_label.size / 2
	_score_tween = _restart_tween(_score_tween)
	_punch(_score_tween, _score_label, 1.25)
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


func burst_shards(prop: Field.Prop, flying: Vector2) -> void:
	var source: CPUParticles2D = _corn_shards if prop.kind == Field.Kind.CORN else _wood_shards
	var shards: CPUParticles2D = source.duplicate() as CPUParticles2D
	shards.position = prop.center
	shards.direction = flying.normalized()
	shards.finished.connect(shards.queue_free)
	_flying_shards.add_child(shards)
	shards.emitting = true


func squeeze_spring(prop: Field.Prop) -> void:
	prop.is_spent = true
	prop.picture.modulate = SPENT_COLOR
	prop.picture.scale = Vector2.ONE * Field.PICTURE_SCALE * 1.45
	var relax: Tween = prop.picture.create_tween().set_trans(Tween.TRANS_ELASTIC)
	relax.set_ease(Tween.EASE_OUT)
	relax.tween_property(prop.picture, "scale", Vector2.ONE * Field.PICTURE_SCALE, 0.5)


func set_time_speed(time_speed: float) -> void:
	for shards: CPUParticles2D in _flying_shards.get_children():
		# 布娃娃醒著時整個引擎已經放慢了，除回來才不會慢兩次。
		shards.speed_scale = time_speed / Engine.time_scale


func drop_combo() -> void:
	_combo_tween = _restart_tween(_combo_tween)
	_combo_tween.tween_property(_combo_label, "modulate:a", 0.0, COMBO_FADE_SEC)


func show_board(score: int, best_score: int, is_new_best: bool, problem: String) -> void:
	_score_label.visible = false
	_best_label.visible = false
	drop_combo()
	_save_notice.text = problem
	_score_value.text = str(score)
	_best_value.text = str(best_score)
	_new_tag.visible = is_new_best
	_board_group.visible = true
	var rest_px: float = _board.position.y
	_board.position.y = rest_px + BOARD_FROM_PX
	var slide: Tween = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	slide.tween_property(_board, "position:y", rest_px, BOARD_SLIDE_SEC)
	# 停好才收重來的那一下，死前狂按的不算。
	slide.finished.connect(_on_board_settled)


func is_board_ready() -> bool:
	return _is_board_ready


func _on_board_settled() -> void:
	_is_board_ready = true


func _restart_tween(old_tween: Tween) -> Tween:
	if old_tween != null:
		old_tween.kill()
	return create_tween()


func _punch(tween: Tween, label: Label, from_scale: float) -> void:
	label.scale = Vector2.ONE * from_scale
	tween.tween_property(label, "scale", Vector2.ONE, COMBO_PUNCH_SEC)
