extends Node2D
## 彈珠雞試玩版：按住瞄準、放手射出去，撞碎東西算連擊，被頂端的尖刺追上就死。
## 慢動作和頓格都是把這一拍的模擬時間變小。死後布娃娃醒著時引擎的時間會被放慢，所以 delta 一律自己算真實時間。

enum Phase { READY, PLAYING, DEAD }

const Chicken := preload("res://features/bird/bird_pinball_chicken.gd")
const Field := preload("res://features/bird/bird_pinball_field.gd")
const PinballHud := preload("res://features/bird/bird_pinball_hud.gd")
const Ragdoll := preload("res://features/bird/bird_pinball_ragdoll.gd")
const SaveStore := preload("res://features/save/save_store.gd")

const SCREEN_WIDTH_PX: float = 1080.0
const CHICKEN_SCREEN_SHARE: float = 0.4
const FIRST_BOX_BELOW_PX: float = 290.0
const CAMERA_CATCH_PER_SEC: float = 11.0
const SHOT_SPEED_PX: float = 2300.0
const SHOTS_MAX: int = 3
const REFILL_SEC: float = 1.0
const SLOW_SCALE: float = 0.15
const SLOW_BLEND_SEC: float = 0.07
const COMBO_POINTS_MAX: int = 10
const COMBO_CALM_SPEED_PX: float = 280.0
const COMBO_CALM_SEC: float = 0.45
# 剛射出去就撞到尖刺，手上還有羽毛就只被打回來：往上射失手不該直接死。
const RESCUE_SEC: float = 0.6
# 打回來之後的一小段時間，從腳下的平台彈上去再碰到尖刺也不算死，不然等於沒救。
const KNOCK_GRACE_SEC: float = 0.5
const SPIKE_PUSH_PX: float = 1500.0
const BOARD_DELAY_SEC: float = 0.6
const HIT_STOP_SEC: float = 0.05
# 一口氣貫穿一排箱子時，後面幾個頓短一點，不然會覺得卡。
const HIT_STOP_CHAIN_SEC: float = 0.02
const HIT_CHAIN_SEC: float = 0.15
const SHAKE_HIT_PX: float = 9.0
const SHAKE_PER_COMBO_PX: float = 1.6
const SHAKE_SHOT_PX: float = 7.0
const SHAKE_DEATH_PX: float = 60.0
const SHAKE_KNOCK_PX: float = 34.0
const SHAKE_FADE_PER_SEC: float = 9.0
const VIBRATE_HIT_MS: int = 18
const VIBRATE_KNOCK_MS: int = 120
const VIBRATE_DEATH_MS: int = 350
const WALL_MARGIN_PX: float = 200.0

# 重來會重載場景，靜態變數不會跟著重來。
static var _is_retry: bool = false
static var _music_sec: float = 0.0

var _phase: int = Phase.READY
var _ball: Field.Ball = Field.Ball.new()
var _store: SaveStore
var _view_height_px: float = 0.0
var _camera_y_px: float = 0.0
var _score: int = 0
var _combo: int = 0
var _calm_sec: float = 0.0
# 射出去之後撞到的才給分；沒射過、或慢到連擊歸零之後，都要再射一次才重新開始。
var _is_scoring: bool = false
var _since_shot_sec: float = RESCUE_SEC
var _since_knock_sec: float = KNOCK_GRACE_SEC
var _shots: int = SHOTS_MAX
var _refill_sec: float = 0.0
var _is_pressing: bool = false
var _is_aiming: bool = false
var _time_scale: float = 1.0
var _hit_stop_sec: float = 0.0
var _since_smash_sec: float = HIT_CHAIN_SEC
var _shake_px: float = 0.0

@onready var _world: Node2D = %World
@onready var _field: Field = %Field
@onready var _chicken: Chicken = %Chicken
@onready var _ragdoll: Ragdoll = %Ragdoll
@onready var _sides: Node2D = %Sides
@onready var _hud: PinballHud = %PinballHud
@onready var _music: AudioStreamPlayer = %Music
@onready var _smash_sound: AudioStreamPlayer = %SmashSound
@onready var _crash_sound: AudioStreamPlayer = %CrashSound


func _ready() -> void:
	_view_height_px = get_viewport_rect().size.y
	_ball.position = Vector2(SCREEN_WIDTH_PX / 2, _view_height_px * CHICKEN_SCREEN_SHARE)
	_field.start(randi(), _ball.position.y + FIRST_BOX_BELOW_PX)
	_store = SaveStore.new()
	_hud.open(_store.get_best_score(), _store.get_problem())
	_music.play(_music_sec)
	_draw_world(0.0)
	# 重來直接開始往下掉，不再停在開場。
	if _is_retry:
		_is_retry = false
		_begin()


func _unhandled_input(event: InputEvent) -> void:
	var touch: InputEventScreenTouch = event as InputEventScreenTouch
	if touch == null or touch.index != 0:
		return
	if not touch.pressed:
		_is_pressing = false
		if _is_aiming:
			_shoot()
		return
	if _phase == Phase.DEAD:
		if _hud.is_board_ready():
			_restart()
		return
	if _phase == Phase.READY:
		_begin()
	_is_pressing = true
	if _shots == 0:
		_chicken.shake_shots()


func _physics_process(delta: float) -> void:
	if _phase == Phase.READY:
		_hud.play_idle()
		_chicken.hover(delta)
		return
	delta = 1.0 / Engine.physics_ticks_per_second
	var target_scale: float = SLOW_SCALE if _is_aiming else 1.0
	_time_scale = move_toward(_time_scale, target_scale, delta / SLOW_BLEND_SEC)
	var sim_sec: float = 0.0 if _hit_stop_sec > 0 else delta * _time_scale
	_hit_stop_sec -= delta
	_since_smash_sec += delta
	_hud.set_time_speed(_time_scale)
	_chicken.set_time_speed(_time_scale)
	_music.pitch_scale = lerpf(0.7, 1.0, _time_scale)
	_fly(sim_sec)
	if _phase == Phase.PLAYING:
		_update_aim(delta)
		_update_pressure(sim_sec)
		_follow_chicken(delta)
		_field.push_spikes(sim_sec, _camera_y_px)
	if _ball.position.y - Field.BALL_RADIUS_PX < _field.get_spike_y_px():
		_touch_spikes()
	_draw_world(delta)


func _begin() -> void:
	_phase = Phase.PLAYING
	_hud.hide_ready()


func _fly(sim_sec: float) -> void:
	var before: Vector2 = _ball.velocity
	_ragdoll.advance(_ball, sim_sec)
	if _ball.bounce_count > 0:
		_chicken.bump(_ball, before)
	for prop: Field.Prop in _ball.hits:
		_hit(prop, before)
	_chicken.move(_ball.velocity, sim_sec)


func _hit(prop: Field.Prop, before: Vector2) -> void:
	var is_counted: bool = _phase == Phase.PLAYING and not prop.is_spent
	if prop.kind == Field.Kind.SPRING:
		_hud.squeeze_spring(prop)
	else:
		_field.remove_prop(prop)
		_hud.burst_shards(prop, before)
	if prop.kind == Field.Kind.PLATFORM:
		_smash_sound.play()  # 撞碎平台只有聲音和碎片，不給分、不算連擊、不補羽毛
	if not is_counted or prop.kind == Field.Kind.PLATFORM:
		return
	_calm_sec = 0.0
	_shots = SHOTS_MAX if prop.kind == Field.Kind.CORN else mini(_shots + 1, SHOTS_MAX)
	if _is_scoring:
		_combo += 1
		var points: int = mini(_combo, COMBO_POINTS_MAX)
		_score += points
		_hud.pop_hit(_score, _combo, points, prop.center)
	_hud.play_hit_sound(maxi(_combo, 1))
	if prop.kind == Field.Kind.CORN:
		_chicken.eat()
		return
	_shake_px = maxf(_shake_px, SHAKE_HIT_PX + mini(_combo, COMBO_POINTS_MAX) * SHAKE_PER_COMBO_PX)
	Input.vibrate_handheld(VIBRATE_HIT_MS, 0.5)
	if prop.kind == Field.Kind.BOX:
		_hit_stop_sec = HIT_STOP_CHAIN_SEC if _since_smash_sec < HIT_CHAIN_SEC else HIT_STOP_SEC
		_since_smash_sec = 0.0
		_smash_sound.play()
		_chicken.take_hit(-before.normalized(), before.length(), before * 0.4)


func _update_aim(delta: float) -> void:
	if _is_pressing and not _is_aiming and _shots > 0:
		_is_aiming = true
		_chicken.start_aim(_ball.velocity)
	if _is_aiming and _chicken.hold_aim(delta):
		_shoot()


func _shoot() -> void:
	_is_aiming = false
	_is_pressing = false
	_shots -= 1
	_refill_sec = 0.0
	_drop_combo()
	_is_scoring = true
	_since_shot_sec = 0.0
	_ball.velocity = Vector2.from_angle(_chicken.get_aim_rad()) * SHOT_SPEED_PX
	_time_scale = 1.0
	_hit_stop_sec = 0.0
	_shake_px = maxf(_shake_px, SHAKE_SHOT_PX)
	_chicken.launch(_ball.velocity)


func _drop_combo() -> void:
	_is_scoring = false
	_calm_sec = 0.0
	if _combo > 0:
		_combo = 0
		_hud.drop_combo()


func _update_pressure(sim_sec: float) -> void:
	_since_shot_sec += sim_sec
	_since_knock_sec += sim_sec
	_calm_sec = _calm_sec + sim_sec if _ball.velocity.length() < COMBO_CALM_SPEED_PX else 0.0
	if _calm_sec > COMBO_CALM_SEC:
		_drop_combo()
	if _shots == 0:
		_refill_sec += sim_sec
		if _refill_sec >= REFILL_SEC:
			_refill_sec = 0.0
			_shots = 1


func _follow_chicken(delta: float) -> void:
	var target_px: float = _ball.position.y - _view_height_px * CHICKEN_SCREEN_SHARE
	var caught: float = 1.0 - exp(-CAMERA_CATCH_PER_SEC * delta)
	_camera_y_px = maxf(_camera_y_px, lerpf(_camera_y_px, target_px, caught))


func _touch_spikes() -> void:
	if _phase == Phase.DEAD or _since_knock_sec < KNOCK_GRACE_SEC:
		_ball.velocity.y = absf(_ball.velocity.y)
	elif _since_shot_sec < RESCUE_SEC and _shots > 0:
		_knock_down()
	else:
		_die()


## 被尖刺打回來：羽毛全掉光，所以下一次再撞到就會死，不會卡在尖刺裡一直觸發。
func _knock_down() -> void:
	_is_aiming = false
	_is_pressing = false
	_shots = 0
	_since_shot_sec = RESCUE_SEC
	_since_knock_sec = 0.0
	_drop_combo()
	var before: Vector2 = _ball.velocity
	_ball.position.y = _field.get_spike_y_px() + Field.BALL_RADIUS_PX
	_ball.velocity = Vector2(before.x * 0.5, SPIKE_PUSH_PX)
	_chicken.take_hit(Vector2.DOWN, SPIKE_PUSH_PX, before - _ball.velocity)
	_chicken.get_dizzy()
	_slam(SHAKE_KNOCK_PX, VIBRATE_KNOCK_MS)


func _slam(shake_px: float, vibrate_ms: int) -> void:
	_shake_px = shake_px
	_crash_sound.play()
	Input.vibrate_handheld(vibrate_ms, 1.0)


func _die() -> void:
	_phase = Phase.DEAD
	_is_aiming = false
	_ball.velocity = Vector2(randf_range(-0.6, 0.6), 1.0) * SPIKE_PUSH_PX
	_ragdoll.go_limp()
	_slam(SHAKE_DEATH_PX, VIBRATE_DEATH_MS)
	_hud.flash()
	# 一局結算就存檔，這是唯一存檔的時機。
	var is_new_best: bool = _store.submit_score(_score)
	await get_tree().create_timer(BOARD_DELAY_SEC).timeout
	_hud.show_board(_score, _store.get_best_score(), is_new_best, _store.get_problem())


func _restart() -> void:
	_is_retry = true
	_music_sec = _music.get_playback_position()
	get_tree().reload_current_scene()


func _draw_world(delta: float) -> void:
	_shake_px *= exp(-SHAKE_FADE_PER_SEC * delta)
	var shake: Vector2 = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * _shake_px
	_world.position = (Vector2(0, -_camera_y_px) + shake).round()
	var bottom_px: float = _camera_y_px + _view_height_px + WALL_MARGIN_PX
	_field.extend_to(_camera_y_px - WALL_MARGIN_PX, bottom_px)
	_chicken.position = _ball.position
	_chicken.show_shots(_shots)
	_chicken.show_pose(_ball.velocity, _combo, _ball.position.y - _field.get_spike_y_px(), delta)
	# 兩側的泥土牆跟著鏡頭走，一次跳一整格花紋，看起來像無限長。
	_sides.position.y = floorf(_camera_y_px / Field.CELL_PX) * Field.CELL_PX
	_hud.move_clouds(_camera_y_px, _view_height_px)
	if _is_aiming:
		_chicken.show_aim()
