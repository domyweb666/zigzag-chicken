extends Node2D
## 畫抓著氣球飄的狐狸：轉身、踢腿、上下晃，被雞撞到就翻出畫面。飄到哪、撞到沒有由規則算。

const FoxTexture := preload("res://features/bird/bird_fox.png")
const OutlineShader := preload("res://features/bird/bird_outline.gdshader")

const TURNS: int = 24
const POSES: int = 3
const POSE_HIT: int = 2
const PICTURE_SCALE: float = 6.0
# 綠圈是特別值得撞的，跟玉米同一個顏色。
const RING_COLOR: Color = Color("99e550")
const RING_PARAMETER: StringName = &"ring_color"
# 朝右、朝左時停在哪一欄：都偏向鏡頭一點，看得到臉。轉身時從正面那一欄繞過去。
const TURN_RIGHT: float = 3.0
const TURN_LEFT: float = 9.0
const TURN_PER_SEC: float = 14.0
const KICK_SEC: float = 0.3
const BOB_PX: float = 12.0
const BOB_RAD_PER_SEC: float = 3.6
const FLY_OFF_SEC: float = 0.9
const FLY_RISE_PX: float = 260.0
const FLY_DROP_PX: float = 1500.0
const FLY_SIDE_PX: float = 420.0
const FLY_SPIN_RAD: float = 14.0

var _turn: float = TURN_RIGHT
var _drift_sec: float = 0.0
var _picture: Sprite2D = Sprite2D.new()


func _init() -> void:
	var outline: ShaderMaterial = ShaderMaterial.new()
	outline.shader = OutlineShader
	outline.set_shader_parameter(RING_PARAMETER, RING_COLOR)
	_picture.material = outline
	_picture.texture = FoxTexture
	_picture.hframes = TURNS
	_picture.vframes = POSES
	_picture.scale = Vector2.ONE * PICTURE_SCALE
	add_child(_picture)


## 飄到規則算好的位置。慢動作時傳進來的時間比較短，轉身和踢腿也跟著變慢。
func drift(at_px: Vector2, direction: int, sim_sec: float) -> void:
	position = at_px
	_drift_sec += sim_sec
	var rest_turn: float = TURN_RIGHT if direction > 0 else TURN_LEFT
	_turn = move_toward(_turn, rest_turn, TURN_PER_SEC * sim_sec)
	var pose: int = int(_drift_sec / KICK_SEC) % POSE_HIT
	_picture.frame_coords = Vector2i(roundi(_turn), pose)
	_picture.position.y = sin(_drift_sec * BOB_RAD_PER_SEC) * BOB_PX


## 氣球破了：先往上彈一下，再打轉掉出畫面，掉完自己消失。
func fly_off() -> void:
	z_index = 1
	_picture.frame_coords = Vector2i(roundi(_turn), POSE_HIT)
	var side: float = 1.0 if randf() > 0.5 else -1.0
	var fly: Tween = create_tween()
	fly.tween_method(_fly_at.bind(position, side), 0.0, 1.0, FLY_OFF_SEC)
	fly.finished.connect(queue_free)


func _fly_at(along: float, start: Vector2, side: float) -> void:
	var drop_px: float = (FLY_DROP_PX + FLY_RISE_PX) * along * along - FLY_RISE_PX * 2 * along
	position = start + Vector2(FLY_SIDE_PX * side * along, drop_px)
	rotation = FLY_SPIN_RAD * side * along
