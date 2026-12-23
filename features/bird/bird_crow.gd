extends Node2D
## 畫會叼羽毛的烏鴉：左右飛、拍翅膀，叼到就帶著羽毛往上飛走，被著火的雞撞到就翻出畫面。
## 飛到哪、碰到沒有由規則算。

const CrowTexture := preload("res://features/bird/bird_crow.png")
const OutlineShader := preload("res://features/bird/bird_outline.gdshader")
const ThingsTexture := preload("res://features/bird/bird_things.png")

const TURNS: int = 24
const POSES: int = 3
const POSE_HIT: int = 2
const PICTURE_SCALE: float = 6.0
# 紅圈是要閃的。夜空和地底的背景都很暗，也靠這一圈才看得到牠。
const RING_COLOR: Color = Color("ff2a2a")
const RING_PARAMETER: StringName = &"ring_color"
# 朝右、朝左時停在哪一欄：都偏向鏡頭一點，看得到臉。
const TURN_RIGHT: float = 1.0
const TURN_LEFT: float = 11.0
const TURN_PER_SEC: float = 20.0
const FLAP_SEC: float = 0.16
const BOB_PX: float = 10.0
const BOB_RAD_PER_SEC: float = 5.0
const THINGS_FRAMES: int = 9
const FRAME_FEATHER: int = 6
const FEATHER_SIDE_PX: float = 84.0
const LEAVE_SEC: float = 0.9
const LEAVE_UP_PX: float = 1100.0
const LEAVE_SIDE_PX: float = 500.0
const FALL_PX: float = 1500.0
const FALL_SPIN_RAD: float = 14.0

var _turn: float = TURN_RIGHT
var _drift_sec: float = 0.0
var _direction: int = 1
var _picture: Sprite2D = Sprite2D.new()


func _init() -> void:
	var outline: ShaderMaterial = ShaderMaterial.new()
	outline.shader = OutlineShader
	outline.set_shader_parameter(RING_PARAMETER, RING_COLOR)
	_picture.material = outline
	_picture.texture = CrowTexture
	_picture.hframes = TURNS
	_picture.vframes = POSES
	_picture.scale = Vector2.ONE * PICTURE_SCALE
	add_child(_picture)


## 飛到規則算好的位置。慢動作時傳進來的時間比較短，拍翅膀也跟著變慢。
func drift(at_px: Vector2, direction: int, sim_sec: float) -> void:
	position = at_px
	_direction = direction
	_flap(sim_sec)
	_picture.position.y = sin(_drift_sec * BOB_RAD_PER_SEC) * BOB_PX


## 叼到羽毛：嘴上多一根，斜斜往上飛出畫面，飛完自己消失。
func leave_with_feather() -> void:
	z_index = 1
	var feather: Sprite2D = Sprite2D.new()
	feather.texture = ThingsTexture
	feather.hframes = THINGS_FRAMES
	feather.frame = FRAME_FEATHER
	feather.scale = Vector2.ONE * PICTURE_SCALE
	feather.position.x = FEATHER_SIDE_PX * _direction
	add_child(feather)
	var away_px: Vector2 = Vector2(LEAVE_SIDE_PX * _direction, -LEAVE_UP_PX)
	var leave: Tween = create_tween().set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	leave.tween_property(self, "position", position + away_px, LEAVE_SEC)
	leave.parallel().tween_method(_flap_from.bind(_drift_sec), 0.0, LEAVE_SEC, LEAVE_SEC)
	leave.finished.connect(queue_free)


## 被著火的雞撞到：打轉掉出畫面，掉完自己消失。
func fall_off() -> void:
	z_index = 1
	_picture.frame_coords = Vector2i(roundi(_turn), POSE_HIT)
	var fall: Tween = create_tween().set_parallel()
	fall.tween_property(self, "rotation", FALL_SPIN_RAD * _direction, LEAVE_SEC)
	fall.tween_property(self, "position:x", position.x + LEAVE_SIDE_PX * _direction, LEAVE_SEC)
	var drop: PropertyTweener = fall.tween_property(
		self, "position:y", position.y + FALL_PX, LEAVE_SEC
	)
	drop.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	fall.finished.connect(queue_free)


func _flap_from(gone_sec: float, start_sec: float) -> void:
	_flap(start_sec + gone_sec - _drift_sec)


func _flap(sim_sec: float) -> void:
	_drift_sec += sim_sec
	var rest_turn: float = TURN_RIGHT if _direction > 0 else TURN_LEFT
	_turn = move_toward(_turn, rest_turn, TURN_PER_SEC * sim_sec)
	_picture.frame_coords = Vector2i(roundi(_turn), int(_drift_sec / FLAP_SEC) % POSE_HIT)
