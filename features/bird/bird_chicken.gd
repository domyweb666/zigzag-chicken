extends Node2D
## 雞的樣子：身體跟著規則算的位置走，飛的時候打轉，撞到東西會壓扁再彈回來。
## 打轉和壓扁自己算，不用引擎物理：慢動作和頓格只要把時間變小就好。

const BirdBody := preload("res://features/bird/bird_body.gd")
const BirdFire := preload("res://features/bird/bird_fire.gd")
const BirdFlightRules := preload("res://features/bird/bird_flight_rules.gd")
const BirdPose := preload("res://features/bird/bird_pose.gd")
const BirdRules := preload("res://features/bird/bird_rules.gd")
const BirdScoreRules := preload("res://features/bird/bird_score_rules.gd")

const SPIN_DAMP: float = 1.1
const SPIN_MAX_RAD_PER_SEC: float = 16.0
const SPIN_PER_SPEED: float = 0.006
const UPRIGHT_PULL: float = 60.0
const UPRIGHT_DAMP: float = 9.0
# 飛得快的時候也會慢慢轉正，不然臉常常是倒的，看不到表情。
const UPRIGHT_ALWAYS: float = 0.3
const CALM_PX_PER_SEC: float = 520.0
# 平常身體朝鏡頭轉多少：0 是正側面，四分之一圈是臉正對鏡頭。
const FACE_REST_RAD: float = 0.8
const FACE_TURN_PER_SEC: float = 9.0
const FACE_SETTLE_PER_SEC: float = 3.5
# 橫向速度超過這個才換邊看，不然停著的時候會左右亂轉。
const FACE_FLIP_PX_PER_SEC: float = 160.0
const STRETCH_AT_SPEED: float = 0.24
const STRETCH_FULL_PX_PER_SEC: float = 2400.0
const SQUASH_STIFF: float = 900.0
const SQUASH_DAMP: float = 15.0
const SQUASH_KICK: float = 0.0052
const SQUASH_KICK_MAX: float = 11.0
const SQUASH_LIMIT: float = 0.45
const THUD_PX_PER_SEC: float = 320.0
const HEAVY_THUD_DB: float = -7.0
const LIGHT_THUD_DB: float = -20.0
const LAUNCH_FEATHERS: int = 5
const DIZZY_FEATHERS: int = 16
const DEATH_FEATHERS: int = 26
const FRAME_SHOT_READY: int = 6
const FRAME_SHOT_USED: int = 7
const SHOT_PUNCH_SCALE: float = 9.0
const SHOT_SCALE: float = 5.0
const SHOT_FLY_SEC: float = 0.25
const SHOT_FLY_GAP_SEC: float = 0.07
# 按越久身體抖越大力，像在集氣。
const AIM_TREMBLE_PX: float = 7.0
# 快到自動射出去才明顯變紅，前面幾乎看不出來。
const AIM_WARN_CURVE: float = 3.0
const SHOT_PUNCH_SEC: float = 0.2
# 沒羽毛還按，羽毛圖示依序晃到這幾個位置。
const SHAKE_STOPS_PX: PackedFloat32Array = [14.0, -14.0, 8.0, 0.0]
const SHAKE_STOP_SEC: float = 0.04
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
var _shown_shots: int = BirdRules.SHOTS_MAX
var _quill_fly: Tween
var _time_speed: float = 1.0

@onready var _canvas: SubViewport = %Canvas
@onready var _body: BirdBody = %Body
@onready var _picture: Sprite2D = %Picture
@onready var _pose: BirdPose = %Pose
@onready var _fire: BirdFire = %Fire
@onready var _shots: Node2D = %Shots
@onready var _feathers: CPUParticles2D = %Feathers
@onready var _trail: Line2D = %Trail
@onready var _arrow: Sprite2D = %Arrow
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
	if speed > THUD_PX_PER_SEC:
		_pose.react(BirdPose.Row.OUCH, BirdPose.OUCH_SEC)


## 彈開的那一下：撞得越重，悶響越大聲。
func bump(ball: BirdFlightRules.Ball) -> void:
	var push: Vector2 = Vector2(ball.before_vx - ball.vx, ball.before_vy - ball.vy)
	take_hit(Vector2(ball.bounce_nx, ball.bounce_ny), ball.bounce_speed, push)
	if ball.bounce_speed > THUD_PX_PER_SEC:
		var weight: float = ball.bounce_speed / BirdFlightRules.SPEED_MAX_PX_PER_SEC
		_thud_sound.volume_db = lerpf(LIGHT_THUD_DB, HEAVY_THUD_DB, weight)
		_thud_sound.play()


## 射出去：身體打轉，繞著自己多轉一圈，掉幾根羽毛。
func launch(aim_x: float) -> void:
	_spin = signf(aim_x) * SPIN_MAX_RAD_PER_SEC * 0.5
	_face_extra_rad = TAU
	burst_feathers(LAUNCH_FEATHERS)
	_shot_sound.play()


func burst_feathers(amount: int) -> void:
	_feathers.amount = amount
	_feathers.restart()


## 吃到玉米：三根羽毛從身體裡一根接一根飛回頭上。
## 本來就滿的時候也照飛，不然玩家看不出玉米跟羽毛有關。
func eat() -> void:
	_pose.react(BirdPose.Row.CHEW, BirdPose.CHEW_SEC)
	_shown_shots = 0
	if _quill_fly != null:
		_quill_fly.kill()
	_quill_fly = create_tween().set_parallel().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	for slot: int in BirdRules.SHOTS_MAX:
		var quill: Sprite2D = _shots.get_child(slot) as Sprite2D
		quill.offset = -quill.position / SHOT_PUNCH_SCALE
		var fly: PropertyTweener = _quill_fly.tween_property(
			quill, "offset", Vector2.ZERO, SHOT_FLY_SEC
		)
		fly.set_delay(slot * SHOT_FLY_GAP_SEC)


## 被烏鴉叼走一根：痛一下、掉毛，羽毛圖示晃一晃。
func lose_feather() -> void:
	_pose.react(BirdPose.Row.OUCH, BirdPose.OUCH_SEC)
	burst_feathers(LAUNCH_FEATHERS)
	shake_shots()


func get_dizzy() -> void:
	_pose.react(BirdPose.Row.DIZZY, BirdPose.DIZZY_SEC)
	burst_feathers(DIZZY_FEATHERS)


## 開場懸在空中等玩家按。
func hover(delta: float) -> void:
	move(Vector2.ZERO, delta)
	_pose.show_mood(BirdPose.Mood.HOVER, delta)
	_draw_body(0.0)


## 每拍照規則的狀態畫：表情、尾巴、羽毛圖示、箭頭。
func show_state(rules: BirdRules, delta: float) -> void:
	var ball: BirdFlightRules.Ball = rules.ball
	position = Vector2(ball.at_x_px, ball.at_y_px)
	_stretch_trail(rules.tally.combo)
	_show_shots(rules.shots)
	var aim_share: float = float(rules.aim_ticks) / BirdRules.AIM_MAX_TICKS
	var burn_share: float = float(rules.tally.burn_parts) / BirdScoreRules.BURN_PARTS
	_fire.show_state(rules.tally.charge, burn_share, _time_speed)
	_show_aim(rules, aim_share)
	var velocity: Vector2 = Vector2(ball.vx, ball.vy)
	var mood: int = _pose.pick_mood(velocity, rules.tally.combo, ball.at_y_px - rules.spike_y_px)
	_pose.show_mood(BirdPose.Mood.AIM if rules.is_aiming else mood, delta * _time_speed)
	_draw_body(aim_share * AIM_TREMBLE_PX if rules.is_aiming else 0.0)


## 死掉之後身體跟著布娃娃走。
func follow_corpse(at_px: Vector2, turn_rad: float) -> void:
	position = at_px
	_turn_rad = turn_rad
	_stretch_trail(0)
	_draw_body(0.0)


## 死掉：換成 X 眼，不再站直。
func go_limp() -> void:
	_is_limp = true
	_pose.go_limp()
	_fire.put_out()
	_arrow.visible = false
	_shots.visible = false
	burst_feathers(DEATH_FEATHERS)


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


## 箭頭只指方向，不畫飛行路線。多米試過虛線，覺得看了反而亂。
func _show_aim(rules: BirdRules, aim_share: float) -> void:
	_arrow.visible = rules.is_aiming
	_arrow.position = position
	# 換圖不旋轉：一轉格子就歪了，跟雞不像同一套像素。
	var angle_count: int = _arrow.hframes * _arrow.vframes
	var turn_share: float = Vector2(rules.aim_x, rules.aim_y).angle() / TAU
	_arrow.frame = posmod(roundi(turn_share * angle_count), angle_count)
	_arrow.modulate = Color.WHITE.lerp(AIM_WARN_COLOR, pow(aim_share, AIM_WARN_CURVE))


func _show_shots(shots: int) -> void:
	for slot: int in BirdRules.SHOTS_MAX:
		var quill: Sprite2D = _shots.get_child(slot) as Sprite2D
		quill.frame = FRAME_SHOT_READY if slot < shots else FRAME_SHOT_USED
		if slot < shots and slot >= _shown_shots:
			quill.scale = Vector2.ONE * SHOT_PUNCH_SCALE
			var relax: Tween = create_tween()
			relax.tween_property(quill, "scale", Vector2.ONE * SHOT_SCALE, SHOT_PUNCH_SEC)
	_shown_shots = shots


## 沒次數還按：羽毛圖示左右晃一下。
func shake_shots() -> void:
	_empty_sound.play()
	var shake: Tween = create_tween()
	for offset_px: float in SHAKE_STOPS_PX:
		shake.tween_property(_shots, "position:x", offset_px, SHAKE_STOP_SEC)


func set_time_speed(time_speed: float) -> void:
	_time_speed = time_speed
	_feathers.speed_scale = time_speed


func _draw_body(tremble_px: float) -> void:
	var tumble: Transform2D = _squash_shape * Transform2D(_turn_rad, Vector2.ZERO)
	_body.show_shape(tumble, _face_rad + _face_extra_rad)
	_picture.position = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * tremble_px
	# 布娃娃的腳是引擎物理擺的，身體不能自己往上提，不然會跟腳分開。
	_picture.position.y -= 0.0 if _is_limp else _pose.get_lift_px()


func _turn_torso(velocity: Vector2, sim_sec: float) -> void:
	if _is_limp:
		return
	_spin *= exp(-SPIN_DAMP * sim_sec)
	var calm: float = clampf(1.0 - velocity.length() / CALM_PX_PER_SEC, 0.0, 1.0)
	# 慢下來就站好，停在平台上才不會頭下腳上。
	var tilt: float = wrapf(_turn_rad, -PI, PI)
	var pull: float = maxf(calm, UPRIGHT_ALWAYS)
	_spin -= (tilt * UPRIGHT_PULL + _spin * UPRIGHT_DAMP) * pull * sim_sec
	_turn_rad += _spin * sim_sec


## 繞著身體轉：臉朝飛的那一邊，射出去時多轉的那一圈慢慢收回來。
func _turn_face(velocity: Vector2, sim_sec: float) -> void:
	if absf(velocity.x) > FACE_FLIP_PX_PER_SEC:
		_is_facing_left = velocity.x < 0
	var rest_rad: float = PI - FACE_REST_RAD if _is_facing_left else FACE_REST_RAD
	_face_rad = lerp_angle(_face_rad, rest_rad, 1.0 - exp(-FACE_TURN_PER_SEC * sim_sec))
	_face_extra_rad *= exp(-FACE_SETTLE_PER_SEC * sim_sec)


func _apply_squash(velocity: Vector2) -> void:
	var stretch: float = minf(velocity.length() / STRETCH_FULL_PX_PER_SEC, 1.0) * STRETCH_AT_SPEED
	var by_speed: Transform2D = _body.scale_along(velocity.angle(), 1.0 + stretch)
	var by_hit: Transform2D = _body.scale_along(_squash_axis, 1.0 + _squash)
	_squash_shape = by_hit * by_speed
