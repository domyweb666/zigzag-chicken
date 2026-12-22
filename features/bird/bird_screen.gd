extends Node2D
## 畫面：收點擊、每拍推規則、照規則的狀態畫管道、雞、軌跡、分數，撞牆後跳記分板。不改規則的欄位。

enum Phase { READY, PLAYING, DEAD, BROKEN }

const AdsPlayer := preload("res://features/ads/ads_player.gd")
const BirdBoard := preload("res://features/bird/bird_board.gd")
const BirdHud := preload("res://features/bird/bird_hud.gd")
const BirdRagdoll := preload("res://features/bird/bird_ragdoll.gd")
const BirdRules := preload("res://features/bird/bird_rules.gd")
const BirdSky := preload("res://features/bird/bird_sky.gd")
const BirdSpawn := preload("res://features/bird/bird_spawn.gd")
const DifficultyJson := preload("res://features/bird/bird.json")
const EndlessReader := preload("res://features/endless/endless_reader.gd")
const EndlessTable := preload("res://features/endless/endless_table.gd")
const SaveStore := preload("res://features/save/save_store.gd")

const MPX_PER_PX: float = 1000.0
const BIRD_SCREEN_X_PX: float = 180.0
const SCREEN_WIDTH_PX: float = 1080.0
# 雞和路線一起放大，規則不變。1.25 倍時前方剛好看得到 600 ms，再大來不及看。短螢幕放不下就縮小。
const ZOOM_MAX: float = 1.25
# 鳥左邊要留幾段轉折點：硬下限下一段最短約 150 px，鳥左邊最多 180 px，往回 3 段一定蓋得到畫面左緣。
const NODES_BEHIND_BIRD: int = 3
const DRAW_MARGIN_PX: float = 160.0
# 牆的多邊形往畫面外延伸夠遠，手機再長也看不到邊。
const WALL_FAR_PX: float = 3000.0
const FLAP_TICKS_PER_FRAME: int = 3
const FLAP_FRAME_COUNT: int = 8
# 雞只歪到路線角度的七成：像素圖歪到 45 度會糊成一團，軌跡線才是真正的角度。
const TILT_SHARE: float = 0.7
const PERMILLE: float = 1000.0
# 撞牆後晚一點才跳記分板：先看得到雞彈開，死前狂點的那幾下也不會直接重來。
const SCOREBOARD_DELAY_SEC: float = 0.7
# 全螢幕廣告整片都能點，要等更久，死前狂點的那幾下才不會按到廣告。
const AD_DELAY_SEC: float = 1.0
const FINGER_TICKS_PER_FRAME: int = 20
const FINGER_FRAME_COUNT: int = 2
const DEATH_FLASH_SEC: float = 0.25
# 撞牆要像真的狠狠撞上：手機用最大力道震一下，畫面左右猛甩，越甩越小，記分板跳出來前停。
const CRASH_VIBRATE_MS: int = 350
const CRASH_VIBRATE_STRENGTH: float = 1.0
# 轉向只輕輕點一下手，跟撞牆的重震分得出來；太長會糊成一片，每 0.4 秒就有一次。
const TURN_VIBRATE_MS: int = 15
const TURN_VIBRATE_STRENGTH: float = 0.3
const SHAKE_START_PX: float = 110.0
const SHAKE_STEPS: int = 12
const SHAKE_STEP_SEC: float = 0.035
# 連續晚轉的音一次爬一階（大調音階，單位半音），爬到頂就停在最高音，再高會刺耳。
const COMBO_SEMITONES: PackedInt32Array = [0, 2, 4, 5, 7, 9, 11, 12, 14, 16]
const SEMITONES_PER_OCTAVE: float = 12.0
const HINT_BROKEN: String = "難度表壞掉了，遊戲先停住：\n\n%s"

# 重來會重載場景，靜態變數不會跟著重來：記得是不是重來的、音樂播到第幾秒。
static var _is_retry: bool = false
static var _music_sec: float = 0.0

var _rules: BirdRules
var _store: SaveStore
var _phase: int = Phase.READY
var _is_tap_pending: bool = false
var _idle_tick: int = 0
var _zoom: float = ZOOM_MAX

@onready var _sky: BirdSky = %Sky
@onready var _world: Node2D = %World
@onready var _top_wall: Polygon2D = %TopWall
@onready var _bottom_wall: Polygon2D = %BottomWall
@onready var _top_edge: Line2D = %TopEdge
@onready var _bottom_edge: Line2D = %BottomEdge
@onready var _trail: Line2D = %Trail
@onready var _bird: Sprite2D = %Bird
@onready var _ragdoll: BirdRagdoll = %Ragdoll
@onready var _hud: BirdHud = %FlightHud
@onready var _hint_label: Label = %HintLabel
@onready var _flash: ColorRect = %Flash
@onready var _save_notice: Label = %SaveNotice
@onready var _ready_group: Control = %ReadyGroup
@onready var _finger: Sprite2D = %Finger
@onready var _board: BirdBoard = %GameOverGroup
@onready var _music: AudioStreamPlayer = %Music
@onready var _button_sound: AudioStreamPlayer = %ButtonSound
@onready var _start_sound: AudioStreamPlayer = %StartSound
@onready var _turn_sound: AudioStreamPlayer = %TurnSound
@onready var _combo_sound: AudioStreamPlayer = %ComboSound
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
	var field_top_px: float = BirdSpawn.FIELD_TOP_MPX / MPX_PER_PX
	var field_height_px: float = BirdSpawn.FIELD_BOTTOM_MPX / MPX_PER_PX - field_top_px
	var screen_top_px: float = field_top_px + _hud.offset_top
	_zoom = minf(ZOOM_MAX, (get_viewport_rect().size.y - screen_top_px) / field_height_px)
	_world.scale = Vector2(_zoom, _zoom)
	_world.position.y = screen_top_px - field_top_px * _zoom
	var bird_pos: Vector2 = _calc_bird_px()
	_trail.add_point(bird_pos)
	_trail.add_point(bird_pos)
	_store = SaveStore.new()
	_show_save_notice()
	_music.play(_music_sec)
	_board.settled.connect(_on_board_settled)
	AdsPlayer.start()
	_redraw()
	# 重來直接起飛，不再停在準備畫面等第二下。
	if _is_retry:
		_is_retry = false
		_button_sound.play()
		_take_off()


func _unhandled_input(event: InputEvent) -> void:
	var touch: InputEventScreenTouch = event as InputEventScreenTouch
	if touch == null or not touch.pressed:
		return
	if _phase == Phase.READY:
		_start_sound.play()
		_take_off()
	elif _phase == Phase.DEAD and _board.is_settled():
		_restart()
	elif _phase == Phase.PLAYING:
		# 兩拍之間點的也算數：先記下來，下一拍交給規則。
		_is_tap_pending = true


func _take_off() -> void:
	_phase = Phase.PLAYING
	_ready_group.visible = false
	_save_notice.visible = false
	_hud.visible = true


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
		var combo: int = _rules.get_combo()
		if combo == 0:
			_turn_sound.play()
		else:
			var semitones: int = COMBO_SEMITONES[mini(combo, COMBO_SEMITONES.size()) - 1]
			_combo_sound.pitch_scale = pow(2.0, semitones / SEMITONES_PER_OCTAVE)
			_combo_sound.play()
			_hud.pop_late(combo)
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
	_ragdoll.launch(_bird, [_top_edge, _bottom_edge], [_top_wall, _bottom_wall])
	_flash.visible = true
	var flash_tween: Tween = create_tween()
	flash_tween.tween_property(_flash, "modulate:a", 0.0, DEATH_FLASH_SEC)
	_crash_sound.play()
	Input.vibrate_handheld(CRASH_VIBRATE_MS, CRASH_VIBRATE_STRENGTH)
	_shake_screen()
	# 一局結算就存檔，這是唯一存檔的時機；記分板晚一點才跳出來。
	var is_new_best: bool = _store.submit_score(_rules.get_score())
	_board.fill_death(_rules.get_death_error_ms())
	_board.fill_score(_rules.get_score(), _store.get_best_score(), is_new_best)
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
	_hud.visible = false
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


# 重載會切斷聲音，所以音樂記住位置接著播，按鈕聲等新場景好了才響。
func _restart() -> void:
	AdsPlayer.hide_banner()
	_is_retry = true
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
	return _rules.get_bird_x_mpx() / MPX_PER_PX - BIRD_SCREEN_X_PX / _zoom


func _redraw() -> void:
	var camera_x_px: float = _calc_camera_x_px()
	_world.position.x = -roundf(camera_x_px * _zoom)
	_draw_walls(camera_x_px)
	_bird.position = _calc_bird_px()
	_bird.rotation = atan(_rules.get_bird_slope_permille() / PERMILLE) * TILT_SHARE
	_bird.frame = (_rules.get_tick() / FLAP_TICKS_PER_FRAME) % FLAP_FRAME_COUNT
	_hud.show_score(_rules.get_score(), _store.get_best_score())
	_sky.move_clouds(camera_x_px)


func _draw_walls(camera_x_px: float) -> void:
	var right_edge_px: float = camera_x_px + SCREEN_WIDTH_PX / _zoom + DRAW_MARGIN_PX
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
