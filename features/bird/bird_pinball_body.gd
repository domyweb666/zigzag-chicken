extends Node2D
## 畫雞：圖是 tools/draw_bird_pinball_chicken.py 算好的，每一列一個姿勢，每一欄繞著身體多轉 15 度。
## 第 0 欄是正側面朝右，往後依序是正面、朝左、背面，所以雞轉身時看得到臉、側面和屁股。
## 這裡挑一格畫在小畫布上，外面再放大 6 倍、補上外框：在畫面上翻滾和壓扁時像素都是正的。

const SheetTexture := preload("res://features/bird/bird_pinball_chicken.png")
const TorsoTexture := preload("res://features/bird/bird_pinball_torso.png")

const CELL_PX: float = 44.0
const TURNS: int = 24

var pose_row: int = 0

var _sheet: Texture2D = SheetTexture
var _shape: Transform2D
var _column: int = 0


## shape 是在畫面上的翻滾和壓扁；face_rad 是繞著身體轉了多少，取最接近的那一欄。
func show_shape(shape: Transform2D, face_rad: float) -> void:
	_shape = Transform2D(0.0, Vector2.ONE * CELL_PX / 2) * shape
	_column = posmod(roundi(face_rad * TURNS / TAU), TURNS)
	queue_redraw()


## 布娃娃醒了：翅膀和腳改掛在引擎物理的零件上另外畫，這裡換成只有身體的圖。
func drop_limbs() -> void:
	_sheet = TorsoTexture
	queue_redraw()


## 沿著某個方向拉長或壓扁，另一個方向補回來，看起來體積不變。
func scale_along(axis_rad: float, amount: float) -> Transform2D:
	var turned: Transform2D = Transform2D(axis_rad, Vector2.ZERO)
	return turned * Transform2D.IDENTITY.scaled(Vector2(amount, 1.0 / amount)) * turned.inverse()


func _draw() -> void:
	draw_set_transform_matrix(_shape)
	var frame: Rect2 = Rect2(Vector2(_column, pose_row) * CELL_PX, Vector2.ONE * CELL_PX)
	draw_texture_rect_region(_sheet, Rect2(-frame.size / 2, frame.size), frame)
