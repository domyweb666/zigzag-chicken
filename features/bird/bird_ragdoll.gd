extends Node2D
## 布娃娃：死掉那一下雞才換成引擎物理的身體，翅膀和腳用關節掛在上面，摔在牆和平台上。
## 只是死後的畫面，分數和死因在那之前就定了。屍體還會撞碎箱子，但只拿掉圖，不改規則裡的井。

const BirdBody := preload("res://features/bird/bird_body.gd")
const BirdChicken := preload("res://features/bird/bird_chicken.gd")
const BirdField := preload("res://features/bird/bird_field.gd")
const BirdFlightRules := preload("res://features/bird/bird_flight_rules.gd")
const BirdRules := preload("res://features/bird/bird_rules.gd")
const BirdSpawn := preload("res://features/bird/bird_spawn.gd")

const GRAVITY_SETTING: String = "physics/2d/default_gravity"
const PLATFORM_FRICTION: float = 0.3
# 死掉那一下被尖刺往下打飛，左右隨機偏一點。
const THROW_PX_PER_SEC: float = 1500.0
const THROW_SIDE_SHARE: float = 0.6
# 讀回來的速度跟預期差超過這麼多才算撞到東西，翅膀和腳拉扯的小晃動不算。
const BOUNCE_KICK_PX_PER_SEC: float = 220.0
const LIMB_FLAIL_RAD_PER_SEC: float = 24.0
# 翅膀和腳的接點最多離身體這麼遠。高速撞牆時引擎會把身體和零件各自推開，關節要好幾拍才拉得回來。
const JOINT_SLACK_PX: float = 14.0
const WING_LEFT: int = 0
const WING_RIGHT: int = 1

var _rules: BirdRules
var _corpse: BirdFlightRules.Ball = BirdFlightRules.Ball.new()
# 每個零件接在身體上的哪一點（身體自己的座標）。
var _joints: PackedVector2Array = []

@onready var _field: BirdField = %Field
@onready var _chicken: BirdChicken = %Chicken
@onready var _body: BirdBody = %Body
@onready var _bodies: Node2D = %RagdollBodies
@onready var _walls: StaticBody2D = %RagdollWalls
@onready var _platforms: StaticBody2D = %RagdollPlatforms
@onready var _torso: RigidBody2D = %Torso
@onready var _limbs: Array[RigidBody2D] = [%WingLeft, %WingRight, %LegLeft, %LegRight]
@onready var _pictures: Array[Sprite2D] = [
	%WingLeftPicture, %WingRightPicture, %LegLeftPicture, %LegRightPicture
]


func _ready() -> void:
	var engine_gravity_px: float = ProjectSettings.get_setting(GRAVITY_SETTING)
	_torso.gravity_scale = BirdFlightRules.GRAVITY_PX_PER_SEC2 / engine_gravity_px
	for limb: RigidBody2D in _limbs:
		limb.gravity_scale = _torso.gravity_scale
		_joints.append(limb.position)
	# 引擎把兩邊的彈性加起來，雞自己設 0，彈多高寫在牆和平台上。
	_walls.physics_material_override.bounce = BirdFlightRules.WALL_BOUNCE
	_platforms.physics_material_override.bounce = BirdFlightRules.PLATFORM_BOUNCE
	_platforms.physics_material_override.friction = PLATFORM_FRICTION


## 死掉：這時候才醒，整隻打轉，翅膀和腳亂甩。
func wake(rules: BirdRules) -> void:
	_rules = rules
	_corpse.at_x_px = rules.ball.at_x_px
	_corpse.at_y_px = rules.ball.at_y_px
	_corpse.vx = randf_range(-THROW_SIDE_SHARE, THROW_SIDE_SHARE) * THROW_PX_PER_SEC
	_corpse.vy = THROW_PX_PER_SEC
	_place_platforms()
	_bodies.position = Vector2(_corpse.at_x_px, _corpse.at_y_px)
	_bodies.rotation = _chicken.get_turn_rad()
	_chicken.go_limp()
	_body.drop_limbs()
	var side: float = 1.0 if _corpse.vx > 0 else -1.0
	_torso.freeze = false
	_torso.linear_velocity = Vector2(_corpse.vx, _corpse.vy)
	_torso.angular_velocity = side * BirdChicken.SPIN_MAX_RAD_PER_SEC
	for index: int in _limbs.size():
		_limbs[index].freeze = false
		_limbs[index].linear_velocity = _torso.linear_velocity
		_limbs[index].angular_velocity = side * LIMB_FLAIL_RAD_PER_SEC
		_pictures[index].visible = true
		side = -side
	_follow_bodies()


## 引擎上一拍把身體推到哪、撞成多快，抄回屍體上；再補上引擎不知道的事：箱子、彈簧、玉米、尖刺。
func advance(step_sec: float) -> void:
	_read_velocity(step_sec)
	var flown: Vector2 = Vector2(_corpse.vx, _corpse.vy)
	var flown_px: Vector2 = _torso.global_position
	_rules.flight.slow_to_cruise(_corpse, step_sec)
	# 平台交給引擎物理擋，這裡只碰箱子、彈簧、玉米。passed 不清掉，撞碎過的不會再撞一次。
	_rules.flight.touch_things(_corpse, _rules.flight.list_near_cells(_corpse))
	for hit: BirdFlightRules.Hit in _corpse.hits:
		_field.break_thing(hit, flown)
	if _corpse.at_y_px - BirdFlightRules.BALL_RADIUS_PX < _rules.spike_y_px:
		_corpse.vy = absf(_corpse.vy)
	var shift: Vector2 = Vector2(_corpse.at_x_px, _corpse.at_y_px) - flown_px
	var push: Vector2 = Vector2(_corpse.vx, _corpse.vy) - flown
	_shove(_torso, shift, push)
	for limb: RigidBody2D in _limbs:
		_shove(limb, shift, push)
	_hold_limbs()
	_follow_bodies()
	if _corpse.bounce_count > 0:
		_chicken.bump(_corpse)
	_chicken.move(Vector2(_corpse.vx, _corpse.vy), step_sec)
	_chicken.follow_corpse(_torso.global_position, _torso.global_rotation)


func _read_velocity(step_sec: float) -> void:
	_corpse.clear_contacts()
	var gravity: Vector2 = Vector2.DOWN * BirdFlightRules.GRAVITY_PX_PER_SEC2 * step_sec
	var expected: Vector2 = Vector2(_corpse.vx, _corpse.vy) + gravity
	_corpse.at_x_px = _torso.global_position.x
	_corpse.at_y_px = _torso.global_position.y
	_corpse.vx = _torso.linear_velocity.x
	_corpse.vy = _torso.linear_velocity.y
	var kick: Vector2 = _torso.linear_velocity - expected
	if kick.length() > BOUNCE_KICK_PX_PER_SEC:
		var normal: Vector2 = kick.normalized()
		_corpse.bounce_count = 1
		_corpse.bounce_nx = normal.x
		_corpse.bounce_ny = normal.y
		_corpse.bounce_speed = absf(expected.dot(normal))


func _shove(part: RigidBody2D, shift: Vector2, push: Vector2) -> void:
	# 位置有變才寫：硬搬引擎物理的東西會打斷它正在算的碰撞。
	if shift.length() > 1:
		part.global_position += shift
	part.linear_velocity += push


func _hold_limbs() -> void:
	for index: int in _limbs.size():
		var joint_px: Vector2 = _torso.global_transform * _joints[index]
		var stretch: Vector2 = _limbs[index].global_position - joint_px
		if stretch.length() > JOINT_SLACK_PX:
			_limbs[index].global_position = joint_px + stretch.limit_length(JOINT_SLACK_PX)


func _follow_bodies() -> void:
	var is_facing_left: bool = _chicken.is_facing_left()
	for index: int in _limbs.size():
		_pictures[index].position = _limbs[index].global_position
		_pictures[index].rotation = _limbs[index].global_rotation
		_pictures[index].flip_h = is_facing_left
	# 雞側身站，靠鏡頭那一側的翅膀畫在身體前面，另一隻在後面。
	_pictures[WING_LEFT].z_index = 0 if is_facing_left else 1
	_pictures[WING_RIGHT].z_index = 1 if is_facing_left else 0


## 還在的平台一塊放一個碰撞體。死掉那一刻才放，活著的時候不用養這些東西。
func _place_platforms() -> void:
	var box: RectangleShape2D = RectangleShape2D.new()
	box.size = Vector2(BirdSpawn.CELL_PX, BirdFlightRules.PLATFORM_HEIGHT_PX)
	var rise_px: float = (BirdSpawn.CELL_PX - BirdFlightRules.PLATFORM_HEIGHT_PX) / 2
	for center: Vector2 in _field.list_platform_centers():
		var shape: CollisionShape2D = CollisionShape2D.new()
		shape.shape = box
		shape.position = center + Vector2.UP * rise_px
		_platforms.add_child(shape)
