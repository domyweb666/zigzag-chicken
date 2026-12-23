extends Node2D
## 畫火雞：雞身邊那圈火、身上的火焰、整隻變色、點燃的聲音。集了幾格、還要燒多久由規則算。
## 那圈平常亮幾格就是集了幾下，著火時一格一格退，看得出還剩多久。

const BirdScoreRules := preload("res://features/bird/bird_score_rules.gd")

const RING_RADIUS_PX: float = 98.0
const DOT_PX: float = 12.0
const DOT_EDGE_PX: float = 24.0
const LIT_COLOR: Color = Color("fbf236")
const BURN_COLOR: Color = Color("df7126")
const EMPTY_COLOR: Color = Color(1.0, 1.0, 1.0, 0.35)
const EDGE_COLOR: Color = Color("222034")
const TINT_COLOR: Color = Color("ffb84d")
# 頭上是羽毛，那圈火在正上方留一段空的，不然頭幾格會被擋住。
const RING_FROM_TURN: float = 0.11
const RING_TO_TURN: float = 0.89
const OUTLINE_PARAMETER: StringName = &"outline_color"
const TINT_PARAMETER: StringName = &"body_tint"

var _charge: int = 0
var _burn_share: float = 0.0
var _outline: ShaderMaterial

@onready var _picture: Sprite2D = %Picture
@onready var _flames: CPUParticles2D = %Flames
@onready var _ignite_sound: AudioStreamPlayer = %IgniteSound


func _ready() -> void:
	# 外框的材質跟布娃娃的翅膀、腳共用，自己留一份，變色才不會染到別人。
	_outline = _picture.material.duplicate() as ShaderMaterial
	_picture.material = _outline


## 每拍照規則的狀態畫。burn_share 是還剩幾成沒燒完，0 是沒著火。
func show_state(charge: int, burn_share: float, time_speed: float) -> void:
	_flames.speed_scale = time_speed
	if charge == _charge and burn_share == _burn_share:
		return
	if burn_share > 0 and _burn_share == 0:
		_ignite_sound.play()
		_show_flames(true)
	elif burn_share == 0 and _burn_share > 0:
		_show_flames(false)
	_charge = charge
	_burn_share = burn_share
	queue_redraw()


## 死了馬上熄，那圈也收掉。
func put_out() -> void:
	visible = false
	_show_flames(false)


func _show_flames(is_on: bool) -> void:
	_flames.emitting = is_on
	_outline.set_shader_parameter(TINT_PARAMETER, TINT_COLOR if is_on else Color.WHITE)
	_outline.set_shader_parameter(OUTLINE_PARAMETER, BURN_COLOR if is_on else EDGE_COLOR)


func _draw() -> void:
	if _charge == 0:
		return
	var is_burning: bool = _burn_share > 0
	var lit: int = ceili(BirdScoreRules.FULL_CHARGE * _burn_share) if is_burning else _charge
	for slot: int in BirdScoreRules.FULL_CHARGE:
		var turn: float = lerpf(
			RING_FROM_TURN, RING_TO_TURN, slot / (BirdScoreRules.FULL_CHARGE - 1.0)
		)
		var middle: Vector2 = Vector2.UP.rotated(TAU * turn) * RING_RADIUS_PX
		if slot >= lit:
			_draw_dot(middle, DOT_PX, EMPTY_COLOR)
			continue
		_draw_dot(middle, DOT_EDGE_PX, EDGE_COLOR)
		_draw_dot(middle, DOT_PX, BURN_COLOR if is_burning else LIT_COLOR)


func _draw_dot(middle: Vector2, size_px: float, color: Color) -> void:
	draw_rect(Rect2(middle - Vector2.ONE * size_px / 2, Vector2.ONE * size_px), color)
