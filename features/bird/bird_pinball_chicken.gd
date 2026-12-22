extends Node2D
## 雞的樣子：身體跟著球走，飛的時候打轉，撞到東西會壓扁再彈回來。
## 打轉和壓扁自己算，不用引擎物理：慢動作和頓格只要把時間變小就好。

const Body := preload("res://features/bird/bird_pinball_body.gd")
const Field := preload("res://features/bird/bird_pinball_field.gd")
const Pose := preload("res://features/bird/bird_pinball_pose.gd")

const SPIN_DAMP: float = 1.1
const SPIN_MAX_RAD_PER_SEC: float = 16.0
const SPIN_PER_SPEED: float = 0.006
const UPRIGHT_PULL: float = 60.0
const UPRIGHT_DAMP: float = 9.0
# 飛得快的時候也會慢慢轉正，不然臉常常是倒的，看不到表情。
const UPRIGHT_ALWAYS: float = 0.3
const CALM_SPEED_PX: float = 520.0
# 平常身體朝鏡頭轉多少：0 是正側面，四分之一圈是臉正對鏡頭。
const FACE_REST_RAD: float = 0.8
const FACE_TURN_PER_SEC: float = 9.0
const FACE_SETTLE_PER_SEC: float = 3.5
# 橫向速度超過這個才換邊看，不然停著的時候會左右亂轉。
const FACE_FLIP_SPEED_PX: float = 160.0
const STRETCH_AT_SPEED: float = 0.24
const STRETCH_FULL_PX: float = 2400.0
const SQUASH_STIFF: float = 900.0
const SQUASH_DAMP: float = 15.0
const SQUASH_KICK: float = 0.0052
const SQUASH_KICK_MAX: float = 11.0
const SQUASH_LIMIT: float = 0.45
const THUD_SPEED_PX: float = 320.0
const SHOT_SLOTS: int = 3
const FRAME_SHOT_READY: int = 6
const FRAME_SHOT_USED: int = 7
const SHOT_PUNCH_SCALE: float = 9.0
const SHOT_SCALE: float = 5.0
const SHOT_FLY_SEC: float = 0.25
const SHOT_FLY_GAP_SEC: float = 0.07
# 手指橫著滑這麼遠，箭頭轉半圈。螢幕寬 1080，拇指不用重按就能指到任何方向。
const AIM_HALF_TURN_PX: float = 450.0
const AIM_MAX_SEC: float = 2.5
# 按越久身體抖越大力，像在集氣。
const AIM_TREMBLE_PX: float = 7.0
const AIM_STILL_SPEED_PX: float = 150.0
const AIM_WARN_COLOR: Color = Color("d95763")
const TRAIL_POINTS: int = 14
const TRAIL_COLOR: Color = Color("cbdbfc")
const TRAIL_HOT_COLOR: Color = Color("df7126")
const TRAIL_HOT_COMBO: float = 8.0

var _turn_rad: float = 0.0
var _face_rad: float = FACE_REST_RAD
var _face_extra_rad: float = 0.0
var _is_facing_left: bool = false
var _squash_shape: Transform2D
var _spin: float = 0.0
var _squash: float = 0.0
var _squash_speed: float = 0.0
var _squash_axis: float = 0.0
var _is_limp: bool = false
var _is_turn_followed: bool = false
var _aim_sec: float = 0.0
var _aim_rad: float = 0.0
var _aim_rad_per_px: float = 0.0
var _shown_shots: int = SHOT_SLOTS
var _quill_fly: Tween
var _time_speed: float = 1.0

@onready var _canvas: SubViewport = %Canvas
@onready var _body: Body = %Body
@onready var _picture: Sprite2D = %Picture
@onready var _pose: Pose = %Pose
@onready var _shots: Node2D = %Shots
@onready var _feathers: CPUParticles2D = %Feathers
@onready var _trail: Line2D = %Trail
@onready var _arrow: Node2D = %Arrow
@onready var _thud_sound: AudioStreamPlayer = %ThudSound
@onready var _shot_sound: AudioStreamPlayer = %ShotSound
@onready var _empty_sound: AudioStreamPlayer = %EmptySound


func _ready() -> void:
	_picture.texture = _canvas.get_texture()


func move(velocity: Vector2, sim_sec: float) -> void:
	if sim_sec <= 0:
		return
	_turn_torso(velocity, sim_sec)
	_turn_face(velocity, sim_sec)
	_squash_speed -= (_squash * SQUASH_STIFF + _squash_speed * SQUASH_DAMP) * sim_sec
	_squash = clampf(_squash + _squash_speed * sim_sec, -SQUASH_LIMIT, SQUASH_LIMIT)
	_apply_squash(velocity)


## 撞到東西：沿著撞的方向壓扁，整隻被撞得打轉。
func take_hit(normal: Vector2, speed: float, push: Vector2) -> void:
	_squash_axis = normal.angle()
	_squash_speed = -minf(speed * SQUASH_KICK, SQUASH_KICK_MAX)
	_spin += normal.cross(push) * SPIN_PER_SPEED
	_spin = clampf(_spin, -SPIN_MAX_RAD_PER_SEC, SPIN_MAX_RAD_PER_SEC)
	if speed > THUD_SPEED_PX:
		_pose.react(Pose.Row.OUCH, Pose.OUCH_SEC)


## 彈開的那一下：撞得越重，悶響越大聲。
func bump(ball: Field.Ball, before: Vector2) -> void:
	take_hit(ball.bounce_normal, ball.bounce_speed, before - ball.velocity)
	if ball.bounce_speed > THUD_SPEED_PX:
		_thud_sound.volume_db = lerpf(-20.0, -7.0, ball.bounce_speed / Field.SPEED_MAX_PX)
		_thud_sound.play()


## 射出去：身體打轉，繞著自己多轉一圈，掉幾根羽毛。
func launch(velocity: Vector2) -> void:
	_spin = signf(velocity.x) * SPIN_MAX_RAD_PER_SEC * 0.5
	_face_extra_rad = TAU
	burst_feathers(5)
	_shot_sound.play()


func burst_feathers(amount: int) -> void:
	_feathers.amount = amount
	_feathers.restart()


## 吃到玉米：三根羽毛從身體裡一根接一根飛回頭上。
## 本來就滿的時候也照飛，不然玩家看不出玉米跟羽毛有關。
func eat() -> void:
	_pose.react(Pose.Row.CHEW, Pose.CHEW_SEC)
	_shown_shots = 0
	if _quill_fly != null:
		_quill_fly.kill()
	_quill_fly = create_tween().set_parallel().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	for slot: int in SHOT_SLOTS:
		var quill: Sprite2D = _shots.get_child(slot) as Sprite2D
		quill.offset = -quill.position / SHOT_PUNCH_SCALE
		var fly: PropertyTweener = _quill_fly.tween_property(
			quill, "offset", Vector2.ZERO, SHOT_FLY_SEC
		)
		fly.set_delay(slot * SHOT_FLY_GAP_SEC)


func get_dizzy() -> void:
	_pose.react(Pose.Row.DIZZY, Pose.DIZZY_SEC)
	burst_feathers(16)


## 開場懸在空中等玩家按。
func hover(delta: float) -> void:
	move(Vector2.ZERO, delta)
	_pose.show_mood(Pose.Mood.HOVER, delta)
	_draw_body(0.0)


func show_pose(velocity: Vector2, combo: int, spike_gap_px: float, delta: float) -> void:
	_stretch_trail(combo)
	# 每一拍先收掉箭頭，還在瞄準的話 show_aim 會再打開。
	var is_aiming: bool = _arrow.visible
	_arrow.visible = false
	if _is_limp:
		_draw_body(0.0)
		return
	var mood: int = _pose.pick_mood(velocity, combo, spike_gap_px)
	_pose.show_mood(Pose.Mood.AIM if is_aiming else mood, delta * _time_speed)
	_draw_body(_aim_sec / AIM_MAX_SEC * AIM_TREMBLE_PX if is_aiming else 0.0)


## 死掉：換成 X 眼，不再站直。
func go_limp() -> void:
	_is_limp = true
	_pose.go_limp()
	_shots.visible = false
	_spin = SPIN_MAX_RAD_PER_SEC * (1.0 if randf() > 0.5 else -1.0)
	burst_feathers(26)


## 布娃娃醒著時，身體的角度照引擎物理算出來的，這裡不再自己算打轉。
func follow_turn(turn_rad: float) -> void:
	_is_turn_followed = true
	_turn_rad = turn_rad


func get_turn_rad() -> float:
	return _turn_rad


func is_facing_left() -> bool:
	return _is_facing_left


## 尾巴的軌跡，連擊越高越燙。
func _stretch_trail(combo: int) -> void:
	_trail.default_color = TRAIL_COLOR.lerp(TRAIL_HOT_COLOR, minf(combo / TRAIL_HOT_COMBO, 1.0))
	_trail.add_point(position)
	if _trail.get_point_count() > TRAIL_POINTS:
		_trail.remove_point(0)


## 按著的時候手指左右滑，箭頭像滾輪一樣跟著轉；停手就停住。
func _unhandled_input(event: InputEvent) -> void:
	var drag: InputEventScreenDrag = event as InputEventScreenDrag
	if drag != null and drag.index == 0:
		_aim_rad += drag.relative.x * _aim_rad_per_px


## 從現在飛的方向開始轉；幾乎停著的時候固定從正上方開始。
func start_aim(velocity: Vector2) -> void:
	_aim_sec = 0.0
	_aim_rad = -PI / 2 if velocity.length() < AIM_STILL_SPEED_PX else velocity.angle()
	# 按下去時箭頭朝下就反過來轉，手指往右滑，箭頭尖端才會也往右跑。
	_aim_rad_per_px = PI / AIM_HALF_TURN_PX * (-1.0 if sin(_aim_rad) > 0 else 1.0)


## 按太久回傳 true，要自動射出去。
func hold_aim(delta: float) -> bool:
	_aim_sec += delta
	return _aim_sec >= AIM_MAX_SEC


func get_aim_rad() -> float:
	return _aim_rad


## 箭頭：只指方向，不畫飛行路線。多米試過虛線，覺得看了反而亂。
func show_aim() -> void:
	_arrow.visible = true
	_arrow.position = position
	_arrow.rotation = get_aim_rad()
	# 快要自動射出去時箭頭變紅。
	_arrow.modulate = Color.WHITE.lerp(AIM_WARN_COLOR, pow(_aim_sec / AIM_MAX_SEC, 3.0))


func show_shots(shots: int) -> void:
	for slot: int in SHOT_SLOTS:
		var quill: Sprite2D = _shots.get_child(slot) as Sprite2D
		quill.frame = FRAME_SHOT_READY if slot < shots else FRAME_SHOT_USED
		if slot < shots and slot >= _shown_shots:
			quill.scale = Vector2.ONE * SHOT_PUNCH_SCALE
			var relax: Tween = create_tween()
			relax.tween_property(quill, "scale", Vector2.ONE * SHOT_SCALE, 0.2)
	_shown_shots = shots


## 沒次數還按：羽毛圖示左右晃一下。
func shake_shots() -> void:
	_empty_sound.play()
	var shake: Tween = create_tween()
	for offset_px: float in [14.0, -14.0, 8.0, 0.0]:
		shake.tween_property(_shots, "position:x", offset_px, 0.04)


func set_time_speed(time_speed: float) -> void:
	_time_speed = time_speed
	# 布娃娃醒著時整個引擎已經放慢了，除回來才不會慢兩次。
	_feathers.speed_scale = time_speed / Engine.time_scale


func _draw_body(tremble_px: float) -> void:
	var tumble: Transform2D = _squash_shape * Transform2D(_turn_rad, Vector2.ZERO)
	_body.show_shape(tumble, _face_rad + _face_extra_rad)
	_picture.position = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * tremble_px
	# 布娃娃的腳是引擎物理擺的，身體不能自己往上提，不然會跟腳分開。
	_picture.position.y -= 0.0 if _is_turn_followed else _pose.get_lift_px()


func _turn_torso(velocity: Vector2, sim_sec: float) -> void:
	if _is_turn_followed:
		return
	_spin *= exp(-SPIN_DAMP * sim_sec)
	var calm: float = clampf(1.0 - velocity.length() / CALM_SPEED_PX, 0.0, 1.0)
	if not _is_limp:
		# 慢下來就站好，停在平台上才不會頭下腳上。
		var tilt: float = wrapf(_turn_rad, -PI, PI)
		var pull: float = maxf(calm, UPRIGHT_ALWAYS)
		_spin -= (tilt * UPRIGHT_PULL + _spin * UPRIGHT_DAMP) * pull * sim_sec
	_turn_rad += _spin * sim_sec


## 繞著身體轉：臉朝飛的那一邊，射出去時多轉的那一圈慢慢收回來。
func _turn_face(velocity: Vector2, sim_sec: float) -> void:
	if absf(velocity.x) > FACE_FLIP_SPEED_PX:
		_is_facing_left = velocity.x < 0
	var rest_rad: float = PI - FACE_REST_RAD if _is_facing_left else FACE_REST_RAD
	_face_rad = lerp_angle(_face_rad, rest_rad, 1.0 - exp(-FACE_TURN_PER_SEC * sim_sec))
	_face_extra_rad *= exp(-FACE_SETTLE_PER_SEC * sim_sec)


func _apply_squash(velocity: Vector2) -> void:
	var stretch: float = minf(velocity.length() / STRETCH_FULL_PX, 1.0) * STRETCH_AT_SPEED
	var by_speed: Transform2D = _body.scale_along(velocity.angle(), 1.0 + stretch)
	var by_hit: Transform2D = _body.scale_along(_squash_axis, 1.0 + _squash)
	_squash_shape = by_hit * by_speed
