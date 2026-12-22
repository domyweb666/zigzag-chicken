extends Node2D
## 天空：幾朵慢慢飄的雲，跟著鏡頭往左移。

const CloudTexture := preload("res://features/bird/bird_cloud.png")

const DRAW_MARGIN_PX: float = 160.0
# 雲少、飄得慢：鳥往右的速度每次轉彎都會變，雲跟得太緊會一頓一頓的。
const CLOUD_COUNT: int = 3
const CLOUD_PARALLAX: float = 0.1
const CLOUD_SCALE: float = 6.0
const CLOUD_TOP_PX: float = 120.0
const CLOUD_BOTTOM_PX: float = 1800.0
const CLOUD_SPAN_PX: float = 1400.0

var _cloud_base_x: PackedFloat32Array = PackedFloat32Array()


func _ready() -> void:
	for cloud_index: int in CLOUD_COUNT:
		var cloud: Sprite2D = Sprite2D.new()
		cloud.texture = CloudTexture
		cloud.scale = Vector2(CLOUD_SCALE, CLOUD_SCALE)
		cloud.position.y = randf_range(CLOUD_TOP_PX, CLOUD_BOTTOM_PX)
		add_child(cloud)
		_cloud_base_x.append(cloud_index * CLOUD_SPAN_PX / CLOUD_COUNT + randf() * DRAW_MARGIN_PX)


func move_clouds(camera_x_px: float) -> void:
	for cloud_index: int in get_child_count():
		var cloud: Sprite2D = get_child(cloud_index) as Sprite2D
		var moved_x: float = _cloud_base_x[cloud_index] - camera_x_px * CLOUD_PARALLAX
		cloud.position.x = roundf(fposmod(moved_x, CLOUD_SPAN_PX) - DRAW_MARGIN_PX)
