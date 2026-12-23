extends Node2D
## 畫面：收手指、每拍推規則、照規則的狀態叫大家畫、震動、廣告、存檔。不改規則的欄位。

enum Phase { READY, PLAYING, DEAD, BROKEN }

const AdsPlayer := preload("res://features/ads/ads_player.gd")
const BirdBoard := preload("res://features/bird/bird_board.gd")
const BirdChicken := preload("res://features/bird/bird_chicken.gd")
const BirdField := preload("res://features/bird/bird_field.gd")
const BirdFlightRules := preload("res://features/bird/bird_flight_rules.gd")
const BirdHud := preload("res://features/bird/bird_hud.gd")
const BirdRagdoll := preload("res://features/bird/bird_ragdoll.gd")
const BirdRules := preload("res://features/bird/bird_rules.gd")
const BirdSelfcheck := preload("res://features/bird/bird_selfcheck.gd")
const BirdSpawn := preload("res://features/bird/bird_spawn.gd")
const DifficultyJson := preload("res://features/bird/bird.json")
const EndlessReader := preload("res://features/endless/endless_reader.gd")
const EndlessTable := preload("res://features/endless/endless_table.gd")
const SaveStore := preload("res://features/save/save_store.gd")

const TICK_SEC: float = 1.0 / BirdRules.TICKS_PER_SEC
const PERMILLE: float = 1000.0
const SCOREBOARD_DELAY_SEC: float = 0.6
# 全螢幕廣告整片都能點，要等更久，死前狂點的那幾下才不會按到廣告。
const AD_DELAY_SEC: float = 1.0
# 徽章播完之前就算得完，手機也來得及每拍畫一次。
const SELFCHECK_TICKS: int = 40
const HIT_KNOCK_SHARE: float = 0.4
const SHAKE_HIT_PX: float = 9.0
const SHAKE_PER_COMBO_PX: float = 1.6
# 加分的上限比這個高，震動不跟著加，不然連擊一高就看不清楚井裡的東西。
const SHAKE_COMBO_MAX: int = 10
const SHAKE_SHOT_PX: float = 7.0
const SHAKE_THEFT_PX: float = 20.0
const SHAKE_BLAST_PX: float = 30.0
const SHAKE_DEATH_PX: float = 60.0
const SHAKE_KNOCK_PX: float = 34.0
const SHAKE_FADE_PER_SEC: float = 9.0
const VIBRATE_HIT_MS: int = 18
const VIBRATE_HIT_STRENGTH: float = 0.5
const VIBRATE_BLAST_MS: int = 45
const VIBRATE_KNOCK_MS: int = 120
const VIBRATE_DEATH_MS: int = 350
# 慢動作時音樂跟著變低，著火時稍微變快。
const MUSIC_SLOW_PITCH: float = 0.7
const MUSIC_BURN_PITCH: float = 1.12
const INTRO_ANIMATION: String = "intro"
const HINT_BROKEN: String = "難度表壞掉了，遊戲先停住：\n\n%s"

# 重來會重載場景，靜態變數不會跟著重來。
static var _is_retry: bool = false
static var _music_sec: float = 0.0

var _phase: int = Phase.READY
var _rules: BirdRules
var _store: SaveStore
var _selfcheck: BirdSelfcheck
var _finger_px: Vector2
# 兩拍之間按下去和放開都要算數：先排隊，一拍交一個給規則。
var _pending_touches: Array[bool] = []
var _is_held: bool = false
var _shake_px: float = 0.0
# 死的時候雞常常已經被彈回上面，記分板要寫的是這一局最深到過哪。
var _deepest_row: int = 0

@onready var _world: Node2D = %World
@onready var _field: BirdField = %Field
@onready var _chicken: BirdChicken = %Chicken
@onready var _ragdoll: BirdRagdoll = %Ragdoll
@onready var _hud: BirdHud = %FlightHud
@onready var _board: BirdBoard = %BoardGroup
@onready var _hint_label: Label = %HintLabel
@onready var _intro_player: AnimationPlayer = %IntroPlayer
@onready var _music: AudioStreamPlayer = %Music
@onready var _button_sound: AudioStreamPlayer = %ButtonSound
@onready var _start_sound: AudioStreamPlayer = %StartSound
@onready var _smash_sound: AudioStreamPlayer = %SmashSound
@onready var _crash_sound: AudioStreamPlayer = %CrashSound


func _ready() -> void:
	var reader: EndlessReader = EndlessReader.new("bird.json")
	reader.load_resource(DifficultyJson)
	var table: EndlessTable = EndlessTable.new(
		reader, "", BirdSpawn.KNOB_NAMES, BirdSpawn.KNOB_FLOORS, PackedStringArray()
	)
	if not table.get_errors().is_empty():
		# 表壞掉不准帶著奇怪的數字開局：停在錯誤畫面，把每個錯列出來。
		_phase = Phase.BROKEN
		_hint_label.text = HINT_BROKEN % "\n".join(table.get_errors())
		_world.visible = false
		_hud.visible = false
		push_error("bird.json 讀取失敗：%s" % "；".join(table.get_errors()))
		return
	# seed 由畫面用引擎的全域亂數產生，再交給規則；這是全域亂數在邏輯上唯一做的事。
	_rules = BirdRules.new(table, randi())
	_store = SaveStore.new()
	_hud.open(_store.get_best_score(), _store.get_problem())
	_music.play(_music_sec)
	_board.settled.connect(_on_board_settled)
	AdsPlayer.start()
	_draw_world()
	# 重來直接開始往下掉，不再停在開場。
	if _is_retry:
		_is_retry = false
		_button_sound.play()
		_begin()
		return
	_selfcheck = BirdSelfcheck.new()
	# 徽章平常是藏著的。馬上算第一格，不然會先閃過一拍標題畫面。
	_intro_player.play(INTRO_ANIMATION)
	_intro_player.advance(0.0)


func _unhandled_input(event: InputEvent) -> void:
	var drag: InputEventScreenDrag = event as InputEventScreenDrag
	if drag != null and drag.index == 0:
		_finger_px = drag.position
	var touch: InputEventScreenTouch = event as InputEventScreenTouch
	if touch == null or touch.index != 0:
		return
	_finger_px = touch.position
	if _phase == Phase.DEAD and touch.pressed and _board.is_settled():
		_restart()
	if touch.pressed and _phase == Phase.READY:
		_start_sound.play()
		_begin()
	if _phase != Phase.PLAYING:
		return
	_pending_touches.append(touch.pressed)
	if touch.pressed and _rules.shots == 0:
		_chicken.shake_shots()


func _physics_process(_delta: float) -> void:
	if _phase == Phase.READY:
		_hud.play_idle()
		_selfcheck.advance(SELFCHECK_TICKS)
		_hud.show_selfcheck(_selfcheck.get_text())
		_chicken.hover(TICK_SEC)
	elif _phase == Phase.PLAYING:
		if not _pending_touches.is_empty():
			_is_held = _pending_touches.pop_front()
		var finger_y_px: float = _finger_px.y + _rules.camera_y_px
		_rules.step(_is_held, roundi(_finger_px.x), roundi(finger_y_px))
		_deepest_row = maxi(_deepest_row, _rules.get_progress())
		_show_step()
		if _rules.is_over():
			_die()
		_draw_world()
	elif _phase == Phase.DEAD:
		_ragdoll.advance(TICK_SEC)
		_move_world()


func _begin() -> void:
	_phase = Phase.PLAYING
	_hud.hide_ready()


## 把這一拍發生的事變成聲音、特效和震動。
func _show_step() -> void:
	var time_speed: float = _rules.pace_permille / PERMILLE
	var is_burning: bool = _rules.tally.is_burning()
	_field.set_time_speed(time_speed)
	_chicken.set_time_speed(time_speed)
	var music_pitch: float = MUSIC_BURN_PITCH if is_burning else 1.0
	_music.pitch_scale = lerpf(MUSIC_SLOW_PITCH, music_pitch, time_speed)
	var ball: BirdFlightRules.Ball = _rules.ball
	if ball.bounce_count > 0:
		_chicken.bump(ball)
	for hit: BirdFlightRules.Hit in ball.hits:
		_show_hit(hit, Vector2(ball.before_vx, ball.before_vy))
		if hit.kind == BirdSpawn.Kind.BOMB:
			_show_blast(hit)
	if _rules.has_event(BirdRules.Event.SHOT):
		_shake_px = maxf(_shake_px, SHAKE_SHOT_PX)
		_chicken.launch(_rules.aim_x)
	if _rules.has_event(BirdRules.Event.IGNITED):
		_shake_px = SHAKE_KNOCK_PX
	if _rules.has_event(BirdRules.Event.COMBO_DROPPED) and _rules.tally.combo == 0:
		_hud.drop_combo()
	if _rules.has_event(BirdRules.Event.KNOCKED):
		var push: Vector2 = Vector2(ball.before_vx - ball.vx, ball.before_vy - ball.vy)
		_chicken.take_hit(Vector2.DOWN, BirdRules.KNOCK_PX_PER_SEC, push)
		_chicken.get_dizzy()
		_slam(SHAKE_KNOCK_PX, VIBRATE_KNOCK_MS)
	_chicken.move(Vector2(ball.vx, ball.vy), _rules.get_sim_sec())
	_hud.show_charge(_rules.tally)
	_hud.change_scenery(ball.at_y_px, _rules.well)


func _show_hit(hit: BirdFlightRules.Hit, flying: Vector2) -> void:
	_field.break_thing(hit, flying)
	if hit.is_theft:
		_chicken.lose_feather()
		_shake_px = maxf(_shake_px, SHAKE_THEFT_PX)
		Input.vibrate_handheld(VIBRATE_KNOCK_MS, 1.0)
		return
	if hit.kind == BirdSpawn.Kind.PLATFORM:
		_smash_sound.play()
	if hit.kind == BirdSpawn.Kind.PLATFORM or hit.kind == BirdSpawn.Kind.SPENT_SPRING:
		return
	if hit.points > 0:
		_hud.pop_hit(hit.score, hit.combo, hit.points, Vector2(hit.at_x_px, hit.at_y_px))
	_hud.play_hit_sound(maxi(hit.combo, 1))
	if hit.kind == BirdSpawn.Kind.CORN:
		_chicken.eat()
		return
	var weight: int = mini(hit.combo, SHAKE_COMBO_MAX)
	_shake_px = maxf(_shake_px, SHAKE_HIT_PX + weight * SHAKE_PER_COMBO_PX)
	Input.vibrate_handheld(VIBRATE_HIT_MS, VIBRATE_HIT_STRENGTH)
	if hit.kind != BirdSpawn.Kind.SPRING:
		_smash_sound.play()
		_chicken.take_hit(-flying.normalized(), flying.length(), flying * HIT_KNOCK_SHARE)
	if hit.kind == BirdSpawn.Kind.FOX:
		_chicken.eat()


## 一串箱子一起碎，加的分合起來只跳一個字。
func _show_blast(bomb: BirdFlightRules.Hit) -> void:
	var points: int = bomb.points
	for hit: BirdFlightRules.Hit in _rules.blasted:
		points += hit.points
	_field.show_blast(bomb, _rules.blasted)
	if points > 0:
		var at_px: Vector2 = Vector2(bomb.at_x_px, bomb.at_y_px)
		_hud.pop_hit(_rules.tally.score, _rules.tally.combo, points, at_px)
	_shake_px = maxf(_shake_px, SHAKE_BLAST_PX)
	Input.vibrate_handheld(VIBRATE_BLAST_MS, 1.0)


func _slam(shake_px: float, vibrate_ms: int) -> void:
	_shake_px = shake_px
	_crash_sound.play()
	Input.vibrate_handheld(vibrate_ms, 1.0)


func _die() -> void:
	_phase = Phase.DEAD
	_field.set_time_speed(1.0)
	_chicken.set_time_speed(1.0)
	_music.pitch_scale = 1.0
	_ragdoll.wake(_rules)
	_slam(SHAKE_DEATH_PX, VIBRATE_DEATH_MS)
	_hud.flash()
	# 一局結算就存檔，這是唯一存檔的時機。
	var is_new_best: bool = _store.submit_score(_rules.tally.score)
	_board.fill_score(_rules.tally.score, _store.get_best_score(), is_new_best, _deepest_row)
	AdsPlayer.count_round()
	# 破紀錄是最開心的一刻，不拿廣告打斷，順延到下一局。
	if not is_new_best and AdsPlayer.is_full_screen_due():
		get_tree().create_timer(AD_DELAY_SEC).timeout.connect(_show_full_screen_ad)
		return
	get_tree().create_timer(SCOREBOARD_DELAY_SEC).timeout.connect(_show_board)


func _show_full_screen_ad() -> void:
	_music.stream_paused = true
	AdsPlayer.show_full_screen(_show_board)


func _show_board() -> void:
	_music.stream_paused = false
	_hud.hide_flight()
	_hud.show_problem(_store.get_problem())
	_board.slide_in()


# 存檔出問題的提示也在畫面頂端，那一局讓給提示，不放橫幅。
func _on_board_settled() -> void:
	if _store.get_problem().is_empty():
		AdsPlayer.show_banner()


# 重載會切斷聲音，所以音樂記住位置接著播，按鈕聲等新場景好了才響。
func _restart() -> void:
	AdsPlayer.hide_banner()
	_is_retry = true
	_music_sec = _music.get_playback_position()
	get_tree().reload_current_scene()


func _draw_world() -> void:
	_field.show_state(_rules)
	if _phase != Phase.DEAD:
		_chicken.show_state(_rules, TICK_SEC)
	_move_world()


## 鏡頭加上震動。震動方向只是畫面效果，用全域亂數。
func _move_world() -> void:
	_shake_px *= exp(-SHAKE_FADE_PER_SEC * TICK_SEC)
	var shake: Vector2 = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * _shake_px
	_world.position = (Vector2(0, -_rules.camera_y_px) + shake).round()
	_hud.move_clouds(_rules.camera_y_px, get_viewport_rect().size.y)
