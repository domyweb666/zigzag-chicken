extends Node2D
## 撞牆後的布娃娃：頭、身體、翅膀、腳用關節接著，撞到牆彈開，之後全交給引擎物理。
## 只是畫面效果，不影響規則和分數。物理在沒放大、不震動的座標裡算，圖再照著擺，震動時雞和牆才對得上。

const LAUNCH_SPEED_PX_PER_SEC: float = 1150.0
# 開始的位置要離牆一點，身體卡在牆裡會被物理引擎猛力推出去。
const WALL_CLEARANCE_PX: float = 30.0
const SPIN_MAX_RAD_PER_SEC: float = 22.0

@onready var _bodies: Node2D = %RagdollBodies
@onready var _parts: Array[RigidBody2D] = [%FeetBody, %TorsoBody, %HeadBody, %WingBody]
@onready var _pictures: Array[Sprite2D] = [%FeetPicture, %TorsoPicture, %HeadPicture, %WingPicture]
@onready var _top_shape: CollisionPolygon2D = %TopWallShape
@onready var _bottom_shape: CollisionPolygon2D = %BottomWallShape
@onready var _left_edge: CollisionShape2D = %LeftEdgeShape
@onready var _right_edge: CollisionShape2D = %RightEdgeShape
@onready var _feathers: CPUParticles2D = %Feathers


func _physics_process(_delta: float) -> void:
	if visible:
		_follow_bodies()


## 兩條牆線是畫面上的草邊，兩個牆形是泥土的多邊形。
func launch(bird: Sprite2D, edges: Array[Line2D], walls: Array[Polygon2D]) -> void:
	_top_shape.polygon = walls[0].polygon
	_bottom_shape.polygon = walls[1].polygon
	# 畫面左右也算牆，不然雞常常一彈就飛出畫面，看不到後面。
	var to_world: Transform2D = get_global_transform().affine_inverse()
	_left_edge.position = to_world * Vector2.ZERO
	_right_edge.position = to_world * Vector2(get_viewport_rect().size.x, 0)
	var top_hit: Vector2 = _find_closest(edges[0].points, bird.position)
	var bottom_hit: Vector2 = _find_closest(edges[1].points, bird.position)
	var is_top: bool = (
		bird.position.distance_squared_to(top_hit) < bird.position.distance_squared_to(bottom_hit)
	)
	var hit_pos: Vector2 = top_hit if is_top else bottom_hit
	var away: Vector2 = (bottom_hit - top_hit if is_top else top_hit - bottom_hit).normalized()
	var direction: Vector2 = Vector2.from_angle(bird.rotation)
	if direction.dot(away) < 0:
		direction = direction.bounce(away)
	_bodies.position = hit_pos + away * WALL_CLEARANCE_PX
	_bodies.rotation = bird.rotation
	for part: RigidBody2D in _parts:
		part.freeze = false
		part.linear_velocity = direction * LAUNCH_SPEED_PX_PER_SEC
		part.angular_velocity = randf_range(-SPIN_MAX_RAD_PER_SEC, SPIN_MAX_RAD_PER_SEC)
	_feathers.position = hit_pos
	_feathers.emitting = true
	bird.visible = false
	visible = true
	_follow_bodies()


func _follow_bodies() -> void:
	for part_index: int in _parts.size():
		_pictures[part_index].position = _parts[part_index].global_position
		_pictures[part_index].rotation = _parts[part_index].global_rotation


func _find_closest(line: PackedVector2Array, from_pos: Vector2) -> Vector2:
	var closest: Vector2 = line[0]
	for point_index: int in range(1, line.size()):
		var candidate: Vector2 = Geometry2D.get_closest_point_to_segment(
			from_pos, line[point_index - 1], line[point_index]
		)
		if from_pos.distance_squared_to(candidate) < from_pos.distance_squared_to(closest):
			closest = candidate
	return closest
