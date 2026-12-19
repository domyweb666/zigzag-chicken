extends Node2D
## 畫面：收點擊、每拍推規則、照規則的狀態畫管道、雞、軌跡、分數，撞牆後跳記分板。不改規則的欄位。

enum Phase { READY, PLAYING, DEAD, BROKEN }

const AdsPlayer := preload("res://features/ads/ads_player.gd")
const BirdBoard := preload("res://features/bird/bird_board.gd")
const BirdRules := preload("res://features/bird/bird_rules.gd")
const BirdSpawn := preload("res://features/bird/bird_spawn.gd")
const CloudTexture := preload("res://features/bird/bird_cloud.png")
const DifficultyJson := preload("res://features/bird/bird.json")
const EndlessReader := preload("res://features/endless/endless_reader.gd")
const EndlessTable := preload("res://features/endless/endless_table.gd")
const SaveStore := preload("res://features/save/save_store.gd")

const MPX_PER_PX: float = 1000.0
const BIRD_SCREEN_X_PX: float = 240.0
const SCREEN_WIDTH_PX: float = 1080.0
# 鳥左邊要留幾段轉折點：硬下限下一段最短約 350 px，鳥左邊 240 px，往回 3 段一定蓋得到畫面左緣。
const NODES_BEHIND_BIRD: int = 3
const DRAW_MARGIN_PX: float = 160.0
# 牆的多邊形往畫面外延伸夠遠，手機再長也看不到邊。
const WALL_FAR_PX: float = 3000.0
const FLAP_TICKS_PER_FRAME: int = 3
const FLAP_FRAME_COUNT: int = 8
# 雞只歪到路線角度的七成：像素圖歪到 45 度會糊成一團，軌跡線才是真正的角度。
const TILT_SHARE: float = 0.7
const PERMILLE: float = 1000.0
# 撞牆後晚一點才跳記分板，死前狂點的那幾下才不會按到「再玩一次」。
const SCOREBOARD_DELAY_SEC: float = 0.5
# 全螢幕廣告整片都能點，要等更久，死前狂點的那幾下才不會按到廣告。
const AD_DELAY_SEC: float = 1.0
const FINGER_TICKS_PER_FRAME: int = 20
const FINGER_FRAME_COUNT: int = 2
const DEATH_FLASH_SEC: float = 0.25
const DEATH_TINT: Color = Color(1.0, 0.45, 0.45)
# 雲少、飄得慢：鳥往右的速度每次轉彎都會變，雲跟得太緊會一頓一頓的。
const CLOUD_COUNT: int = 3
const CLOUD_PARALLAX: float = 0.1
const CLOUD_SCALE: float = 6.0
const CLOUD_TOP_PX: float = 120.0
const CLOUD_BOTTOM_PX: float = 1800.0
const CLOUD_SPAN_PX: float = 1400.0
# 撞牆要像真的狠狠撞上：手機用最大力道震一下，畫面左右猛甩，越甩越小，記分板跳出來前停。
const CRASH_VIBRATE_MS: int = 350
const CRASH_VIBRATE_STRENGTH: float = 1.0
# 轉向只輕輕點一下手，跟撞牆的重震分得出來；太長會糊成一片，每 0.4 秒就有一次。
const TURN_VIBRATE_MS: int = 15
const TURN_VIBRATE_STRENGTH: float = 0.3
const SHAKE_START_PX: float = 110.0
const SHAKE_STEPS: int = 12
const SHAKE_STEP_SEC: float = 0.035
const HINT_BROKEN: String = "難度表壞掉了，遊戲先停住：\n\n%s"

# 按「再玩一次」會重載場景，靜態變數不會跟著重來：記得標題秀過了、音樂播到第幾秒。
static var _has_shown_title: bool = false
static var _music_sec: float = 0.0

var _rules: BirdRules
var _store: SaveStore
var _phase: int = Phase.READY
var _is_tap_pending: bool = false
var _idle_tick: int = 0
var _cloud_base_x: PackedFloat32Array = PackedFloat32Array()

@onready var _sky: Node2D = %Sky
@onready var _world: Node2D = %World
@onready var _top_wall: Polygon2D = %TopWall
@onready var _bottom_wall: Polygon2D = %BottomWall
@onready var _top_edge: Line2D = %TopEdge
@onready var _bottom_edge: Line2D = %BottomEdge
@onready var _trail: Line2D = %Trail
@onready var _bird: Sprite2D = %Bird
@onready var _score_label: Label = %ScoreLabel
@onready var _hint_label: Label = %HintLabel
@onready var _flash: ColorRect = %Flash
@onready var _save_notice: Label = %SaveNotice
@onready var _ready_group: Control = %ReadyGroup
@onready var _logo: Control = %Logo
@onready var _finger: Sprite2D = %Finger
@onready var _board: BirdBoard = %GameOverGroup
@onready var _music: AudioStreamPlayer = %Music
@onready var _button_sound: AudioStreamPlayer = %ButtonSound
@onready var _start_sound: AudioStreamPlayer = %StartSound
@onready var _turn_sound: AudioStreamPlayer = %TurnSound
@onready var _crash_sound: AudioStreamPlayer = %CrashSound


func _ready() -> void:
	var reader: EndlessReader = EndlessReader.new("bird.json")
	reader.load_resource(DifficultyJson)
	var table: EndlessTable = EndlessTable.new(
		reader, "", BirdSpawn.KNOB_NAMES, BirdSpawn.KNOB_FLOORS, BirdSpawn.OPENING_NAMES
	)
	if not table.get_errors().is_empty():
		# 表壞掉不准帶著奇怪的數字開局：停在錯誤畫面，把每個錯列出來。
		_phase = Phase.BROKEN
		_hint_label.text = HINT_BROKEN % "\n".join(table.get_errors())
		_bird.visible = false
		_ready_group.visible = false
		push_error("bird.json 讀取失敗：%s" % "；".join(table.get_errors()))
		return
	# seed 由畫面用引擎的全域亂數產生，再交給規則；這是全域亂數在邏輯上唯一做的事。
	_rules = BirdRules.new(table, randi())
	_make_clouds()
	var bird_pos: Vector2 = _calc_bird_px()
	_trail.add_point(bird_pos)
	_trail.add_point(bird_pos)
	_store = SaveStore.new()
	_show_save_notice()
	_logo.visible = not _has_shown_title
	_button_sound.playing = _has_shown_title
	_music.play(_music_sec)
	_has_shown_title = true
	_board.retry_pressed.connect(_on_retry_pressed)
	_board.settled.connect(_on_board_settled)
	AdsPlayer.start()
	_redraw()


func _unhandled_input(event: InputEvent) -> void:
	var touch: InputEventScreenTouch = event as InputEventScreenTouch
	if touch == null or not touch.pressed:
		return
	if _phase == Phase.READY:
		_phase = Phase.PLAYING
		_ready_group.visible = false
		_save_notice.visible = false
		_score_label.visible = true
		_start_sound.play()
	elif _phase == Phase.PLAYING:
		# 兩拍之間點的也算數：先記下來，下一拍交給規則。
		_is_tap_pending = true


func _physics_process(_delta: float) -> void:
	if _phase == Phase.READY:
		_play_idle()
		return
	if _phase != Phase.PLAYING:
		return
	var action: int = BirdRules.Action.TAP if _is_tap_pending else BirdRules.Action.NONE
	_is_tap_pending = false
	var before_pos: Vector2 = _calc_bird_px()
	var follow_before: int = _rules.get_follow_index()
	_rules.step(action)
	var has_turned: bool = follow_before != _rules.get_follow_index()
	# 照規則真的轉了才響，不是點了就響：聲音跟軌跡的折角對得上。
	if has_turned:
		_turn_sound.play()
		Input.vibrate_handheld(TURN_VIBRATE_MS, TURN_VIBRATE_STRENGTH)
	_update_trail(before_pos, has_turned)
	_redraw()
	if _rules.is_over():
		_on_died()


# 準備畫面：雞在原地拍翅、手指一按一放，規則還沒開始走。
func _play_idle() -> void:
	_idle_tick += 1
	_bird.frame = (_idle_tick / FLAP_TICKS_PER_FRAME) % FLAP_FRAME_COUNT
	_finger.frame = (_idle_tick / FINGER_TICKS_PER_FRAME) % FINGER_FRAME_COUNT


func _on_died() -> void:
	_phase = Phase.DEAD
	_bird.modulate = DEATH_TINT
	_flash.visible = true
	var flash_tween: Tween = create_tween()
	flash_tween.tween_property(_flash, "modulate:a", 0.0, DEATH_FLASH_SEC)
	_crash_sound.play()
	Input.vibrate_handheld(CRASH_VIBRATE_MS, CRASH_VIBRATE_STRENGTH)
	_shake_screen()
	# 一局結算就存檔，這是唯一存檔的時機；記分板晚一點才跳出來。
	var is_new_best: bool = _store.submit_score(_rules.get_progress())
	_board.fill_score(_rules.get_progress(), _store.get_best_score(), is_new_best)
	_board.fill_seed(_rules.get_revision(), _rules.get_seed())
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
	_score_label.visible = false
	_show_save_notice()
	_board.slide_in()


# 存檔出問題的提示也在畫面頂端，那一局讓給提示，不放橫幅。
func _on_board_settled() -> void:
	if not _save_notice.visible:
		AdsPlayer.show_banner()


# 抖的是整個遊戲世界（天空、管道、雞），記分板與分數在另一層不跟著抖。抖動方向只是畫面效果，用全域亂數。
func _shake_screen() -> void:
	var shake: Tween = create_tween()
	for steps_left: int in range(SHAKE_STEPS, -1, -1):
		var reach_px: float = SHAKE_START_PX * steps_left / SHAKE_STEPS
		var offset: Vector2 = Vector2.from_angle(steps_left * PI + randf_range(-1, 1)) * reach_px
		shake.tween_property(self, "position", offset, SHAKE_STEP_SEC)


# 重來直接回準備畫面。重載會切斷聲音，所以音樂記住位置接著播，按鈕聲等新場景好了才響。
func _on_retry_pressed() -> void:
	AdsPlayer.hide_banner()
	_music_sec = _music.get_playback_position()
	get_tree().reload_current_scene()


func _show_save_notice() -> void:
	_save_notice.text = _store.get_problem()
	_save_notice.visible = not _store.get_problem().is_empty()


func _calc_bird_px() -> Vector2:
	return Vector2(_rules.get_bird_x_mpx() / MPX_PER_PX, _rules.get_bird_y_mpx() / MPX_PER_PX)


func _update_trail(before_pos: Vector2, has_turned: bool) -> void:
	var last: int = _trail.get_point_count() - 1
	if has_turned:
		_trail.set_point_position(last, before_pos)
		_trail.add_point(_calc_bird_px())
	else:
		_trail.set_point_position(last, _calc_bird_px())
	var left_edge_px: float = _calc_camera_x_px() - DRAW_MARGIN_PX
	while _trail.get_point_count() > 2 and _trail.get_point_position(1).x < left_edge_px:
		_trail.remove_point(0)


func _calc_camera_x_px() -> float:
	return _rules.get_bird_x_mpx() / MPX_PER_PX - BIRD_SCREEN_X_PX


func _redraw() -> void:
	var camera_x_px: float = _calc_camera_x_px()
	_world.position.x = -roundf(camera_x_px)
	_draw_walls(camera_x_px)
	_bird.position = _calc_bird_px()
	_bird.rotation = atan(_rules.get_bird_slope_permille() / PERMILLE) * TILT_SHARE
	_bird.frame = (_rules.get_tick() / FLAP_TICKS_PER_FRAME) % FLAP_FRAME_COUNT
	_score_label.text = str(_rules.get_progress())
	_move_clouds(camera_x_px)


func _draw_walls(camera_x_px: float) -> void:
	var right_edge_px: float = camera_x_px + SCREEN_WIDTH_PX + DRAW_MARGIN_PX
	var hitbox_px: float = BirdSpawn.HITBOX_HALF_MPX / MPX_PER_PX
	var top_line: PackedVector2Array = PackedVector2Array()
	var bottom_line: PackedVector2Array = PackedVector2Array()
	var first: int = maxi(_rules.get_segment_index() - NODES_BEHIND_BIRD, 0)
	for node_index: int in range(first, _rules.get_node_count()):
		var node_x_px: float = _rules.get_node_pos_mpx(node_index) / MPX_PER_PX
		var center_px: float = _rules.get_node_center_mpx(node_index) / MPX_PER_PX
		var wall_offset_px: float = _rules.get_node_half_mpx(node_index) / MPX_PER_PX + hitbox_px
		top_line.append(Vector2(node_x_px, center_px - wall_offset_px))
		bottom_line.append(Vector2(node_x_px, center_px + wall_offset_px))
		if node_x_px > right_edge_px:
			break
	_top_edge.points = top_line
	_bottom_edge.points = bottom_line
	_top_wall.polygon = _close_wall(top_line, -WALL_FAR_PX)
	_bottom_wall.polygon = _close_wall(bottom_line, WALL_FAR_PX)


func _close_wall(edge_line: PackedVector2Array, far_y_px: float) -> PackedVector2Array:
	var shape: PackedVector2Array = edge_line.duplicate()
	shape.append(Vector2(edge_line[edge_line.size() - 1].x, far_y_px))
	shape.append(Vector2(edge_line[0].x, far_y_px))
	return shape


func _make_clouds() -> void:
	for cloud_index: int in CLOUD_COUNT:
		var cloud: Sprite2D = Sprite2D.new()
		cloud.texture = CloudTexture
		cloud.scale = Vector2(CLOUD_SCALE, CLOUD_SCALE)
		cloud.position.y = randf_range(CLOUD_TOP_PX, CLOUD_BOTTOM_PX)
		_sky.add_child(cloud)
		_cloud_base_x.append(cloud_index * CLOUD_SPAN_PX / CLOUD_COUNT + randf() * DRAW_MARGIN_PX)


func _move_clouds(camera_x_px: float) -> void:
	for cloud_index: int in _sky.get_child_count():
		var cloud: Sprite2D = _sky.get_child(cloud_index) as Sprite2D
		var moved_x: float = _cloud_base_x[cloud_index] - camera_x_px * CLOUD_PARALLAX
		cloud.position.x = roundf(fposmod(moved_x, CLOUD_SPAN_PX) - DRAW_MARGIN_PX)
