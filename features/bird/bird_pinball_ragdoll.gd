extends Node2D
## 布娃娃：身體是一顆引擎物理的圓球，翅膀和腳用關節掛在上面，牆和平台是引擎的靜態碰撞體。
## 活著的時候不做事，球照舊由 Field 自己算。死掉那一下才醒，之後球交給引擎推：每拍開頭把身體的
## 位置和速度讀回 ball，畫面照舊只看 ball；畫面改過 ball 之後，這裡的 _physics_process 排在畫面
## 後面跑，再寫回身體。箱子、彈簧、玉米不是碰撞體，照舊用 Field 的碰觸判定。

const Body := preload("res://features/bird/bird_pinball_body.gd")
const Chicken := preload("res://features/bird/bird_pinball_chicken.gd")
const Field := preload("res://features/bird/bird_pinball_field.gd")

const GRAVITY_SETTING: String = "physics/2d/default_gravity"
const PLATFORM_FRICTION: float = 0.3
# 讀回來的速度跟預期差超過這麼多才算撞到東西，翅膀和腳拉扯的小晃動不算。
const BOUNCE_KICK_PX: float = 220.0
# 畫面一口氣把速度改這麼多（屍體又被尖刺打回來），身體跟著打轉。
const SHOT_KICK_PX: float = 600.0
const LIMB_FLAIL_RAD_PER_SEC: float = 24.0
# 翅膀和腳的接點最多離身體這麼遠。高速撞牆時引擎會把身體和零件各自推開，關節要好幾拍才拉得回來。
const JOINT_SLACK_PX: float = 14.0
const WING_LEFT: int = 0
const WING_RIGHT: int = 1

var _is_awake: bool = false
var _ball: Field.Ball
# 引擎和碰觸判定算出來的速度。畫面之後改了多少，拿這個來比。
var _flown_velocity: Vector2
# 引擎這一拍實際會推多久；頓格時是 0，下一拍就不用讀回。
var _step_sec: float = 0.0
# 每個零件接在身體上的哪一點（身體自己的座標）。
var _joints: PackedVector2Array = []
var _platform_material: PhysicsMaterial = PhysicsMaterial.new()
var _platform_box: RectangleShape2D = RectangleShape2D.new()

@onready var _field: Field = %Field
@onready var _chicken: Chicken = %Chicken
@onready var _body: Body = %Body
@onready var _bodies: Node2D = %RagdollBodies
@onready var _walls: StaticBody2D = %RagdollWalls
@onready var _torso: RigidBody2D = %Torso
@onready var _limbs: Array[RigidBody2D] = [%WingLeft, %WingRight, %LegLeft, %LegRight]
@onready var _pictures: Array[Sprite2D] = [
	%WingLeftPicture, %WingRightPicture, %LegLeftPicture, %LegRightPicture
]


func _ready() -> void:
	var engine_gravity_px: float = ProjectSettings.get_setting(GRAVITY_SETTING)
	_torso.gravity_scale = Field.GRAVITY_PX / engine_gravity_px
	for limb: RigidBody2D in _limbs:
		limb.gravity_scale = _torso.gravity_scale
		_joints.append(limb.position)
	# 引擎把兩邊的彈性加起來，雞自己設 0，彈多高寫在牆和平台上。
	_walls.physics_material_override.bounce = Field.WALL_BOUNCE
	_platform_material.bounce = Field.PLATFORM_BOUNCE
	_platform_material.friction = PLATFORM_FRICTION
	_platform_box.size = Vector2(Field.CELL_PX, Field.PLATFORM_HEIGHT_PX)
	_field.child_entered_tree.connect(_on_field_child_entered)


func _exit_tree() -> void:
	# 重來或關掉遊戲時把引擎的時間還原，不然下一局會殘留慢動作或停住。
	Engine.time_scale = 1.0
	PhysicsServer2D.set_active(true)


func _physics_process(_delta: float) -> void:
	if not _is_awake:
		return
	_write_back()
	_hold_limbs()
	_follow_bodies()


## 每一拍推一次球。活著時跟原本一樣交給 Field 算。
func advance(ball: Field.Ball, sim_sec: float) -> void:
	_ball = ball
	ball.bounce_count = 0
	ball.bounce_speed = 0.0
	ball.hits.clear()
	ball.passed.clear()
	if not _is_awake:
		_field.advance(ball, sim_sec)
		return
	if _step_sec > 0:
		_read_back()
	# 慢動作只能放慢整個引擎，下一拍才生效；頓格是這一拍先不推。
	PhysicsServer2D.set_active(sim_sec > 0)
	_step_sec = get_physics_process_delta_time() if sim_sec > 0 else 0.0
	if sim_sec > 0:
		Engine.time_scale = sim_sec * Engine.physics_ticks_per_second


## 死掉：這時候才醒，整隻打轉，翅膀和腳亂甩。
func go_limp() -> void:
	_chicken.go_limp()
	if _ball == null:
		push_error("布娃娃還沒拿到球就被叫去死，這一局沒有布娃娃")
		return
	_wake()
	# 用球被打飛的方向決定往哪邊甩，不另外抽亂數。
	var side: float = 1.0 if _ball.velocity.x > 0 else -1.0
	_torso.angular_velocity = side * Chicken.SPIN_MAX_RAD_PER_SEC
	for limb: RigidBody2D in _limbs:
		limb.angular_velocity = side * LIMB_FLAIL_RAD_PER_SEC
		side = -side


func _wake() -> void:
	_is_awake = true
	_bodies.position = _ball.position
	_bodies.rotation = _chicken.get_turn_rad()
	_torso.freeze = false
	for index: int in _limbs.size():
		_limbs[index].freeze = false
		_pictures[index].visible = true
	_body.drop_limbs()
	_step_sec = get_physics_process_delta_time()
	_flown_velocity = _ball.velocity
	_follow_bodies()


## 引擎上一拍把身體推到哪、撞成多快，抄回球上；再補上引擎不知道的事。
func _read_back() -> void:
	_ball.position = _torso.global_position
	_read_velocity()
	_field.slow_to_cruise(_ball, _step_sec)
	# 平台交給引擎物理擋（傳 false），這裡只觸發箱子、彈簧、玉米。
	_field.hit_props(_ball, false)
	_chicken.follow_turn(_torso.global_rotation)


func _read_velocity() -> void:
	var expected: Vector2 = _ball.velocity + Vector2.DOWN * Field.GRAVITY_PX * _step_sec
	_ball.velocity = _torso.linear_velocity
	_flown_velocity = _ball.velocity
	var kick: Vector2 = _ball.velocity - expected
	if kick.length() > BOUNCE_KICK_PX:
		_ball.bounce_count = 1
		_ball.bounce_normal = kick.normalized()
		_ball.bounce_speed = absf(expected.dot(_ball.bounce_normal))


## 畫面這一拍改過球（死掉那一下、被尖刺打回來、撞到箱子）就寫回身體，翅膀和腳一起帶走。
func _write_back() -> void:
	var shift: Vector2 = _ball.position - _torso.global_position
	var push: Vector2 = _ball.velocity - _torso.linear_velocity
	_shove(_torso, shift, push)
	for limb: RigidBody2D in _limbs:
		_shove(limb, shift, push)
	if (_ball.velocity - _flown_velocity).length() > SHOT_KICK_PX:
		var side: float = 1.0 if _ball.velocity.x > 0 else -1.0
		_torso.angular_velocity = side * Chicken.SPIN_MAX_RAD_PER_SEC * 0.5
	_flown_velocity = _ball.velocity


func _shove(part: RigidBody2D, shift: Vector2, push: Vector2) -> void:
	# 位置有變才寫：硬搬引擎物理的東西會打斷它正在算的碰撞。
	if shift != Vector2.ZERO:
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


## Field 每生一塊平台的圖，就在同一個位置放一塊引擎的碰撞體；圖被清掉時跟著消失。
func _on_field_child_entered(child: Node) -> void:
	var picture: Sprite2D = child as Sprite2D
	if picture == null or picture.frame != Field.Kind.PLATFORM:
		return
	var shape: CollisionShape2D = CollisionShape2D.new()
	shape.shape = _platform_box
	var platform: StaticBody2D = StaticBody2D.new()
	platform.add_child(shape)
	platform.physics_material_override = _platform_material
	platform.collision_mask = 0
	# 圖跟著鏡頭和震動移動，碰撞體不能跟著晃，所以不吃上層的位置和放大。
	platform.top_level = true
	var rise_px: float = (Field.CELL_PX - Field.PLATFORM_HEIGHT_PX) / 2
	platform.position = picture.position + Vector2.UP * rise_px
	picture.add_child(platform)
