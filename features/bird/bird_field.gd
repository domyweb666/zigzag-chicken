extends Node2D
## 畫井裡的東西：箱子、平台、彈簧、玉米、狐狸、烏鴉、碎片、頂端的尖刺、兩側的土牆。照規則的狀態畫，不改規則。

const BirdCrow := preload("res://features/bird/bird_crow.gd")
const BirdFlightRules := preload("res://features/bird/bird_flight_rules.gd")
const BirdFox := preload("res://features/bird/bird_fox.gd")
const BirdRules := preload("res://features/bird/bird_rules.gd")
const BirdScoreRules := preload("res://features/bird/bird_score_rules.gd")
const BirdSpawn := preload("res://features/bird/bird_spawn.gd")
const OutlineShader := preload("res://features/bird/bird_outline.gdshader")
const ThingsTexture := preload("res://features/bird/bird_things.png")

const PICTURE_SCALE: float = 6.0
const PICTURE_FRAMES: int = 9
const FRAME_OF_KIND: Dictionary[int, int] = {
	BirdSpawn.Kind.BOX: 0,
	BirdSpawn.Kind.PLATFORM: 1,
	BirdSpawn.Kind.SPRING: 2,
	BirdSpawn.Kind.CORN: 3,
	BirdSpawn.Kind.BOMB: 8,
}
const OUTLINE_PARAMETER: StringName = &"outline_color"
const SPENT_COLOR: Color = Color(0.62, 0.62, 0.72)
const SQUEEZE_SCALE: float = 1.45
const SQUEEZE_SEC: float = 0.5
const CLEAR_ABOVE_PX: float = 200.0
# 一次可能碎二三十個箱子，每個少噴幾片，手機才跑得動。
const BLAST_SHARDS: int = 4
const BLAST_SHARD_PX_PER_SEC: float = 900.0
const BLAST_SIDES: int = 8
const BLAST_FROM_SCALE: float = 0.4
const BLAST_SEC: float = 0.22
const BLAST_COLOR: Color = Color("fbf236")
const BLAST_END_COLOR: Color = Color("df712600")

var _pictures: Dictionary[int, Sprite2D] = {}
var _fox_pictures: Dictionary[int, BirdFox] = {}
var _crow_pictures: Dictionary[int, BirdCrow] = {}
var _drawn_cells: int = 0
var _corn_ring: ShaderMaterial = ShaderMaterial.new()

@onready var _spikes: Node2D = %Spikes
@onready var _sides: Node2D = %Sides
@onready var _wood_shards: CPUParticles2D = %WoodShards
@onready var _corn_shards: CPUParticles2D = %CornShards
@onready var _flying_shards: Node2D = %FlyingShards
@onready var _blast_sound: AudioStreamPlayer = %BlastSound


func _ready() -> void:
	# 玉米的圖自己有黑邊，綠圈直接貼在黑邊外面。
	_corn_ring.shader = OutlineShader
	_corn_ring.set_shader_parameter(OUTLINE_PARAMETER, BirdFox.RING_COLOR)


func show_state(rules: BirdRules) -> void:
	_add_pictures(rules.well)
	_move_foxes(rules)
	_clear_above(rules)
	_spikes.position.y = rules.spike_y_px
	# 兩側的泥土牆跟著鏡頭走，一次跳一整格花紋，看起來像無限長。
	_sides.position.y = floorf(rules.camera_y_px / BirdSpawn.CELL_PX) * BirdSpawn.CELL_PX


## 撞到東西：彈簧壓一下變暗，其他的碎掉。flying 是雞撞上去的速度，碎片往那邊噴。
func break_thing(hit: BirdFlightRules.Hit, flying: Vector2) -> void:
	if hit.kind == BirdSpawn.Kind.FOX:
		if _fox_pictures.has(hit.cell):
			_fox_pictures[hit.cell].fly_off()
			_fox_pictures.erase(hit.cell)
	elif hit.kind == BirdSpawn.Kind.CROW:
		_send_off_crow(hit)
		return
	elif _pictures.has(hit.cell):
		if hit.kind == BirdSpawn.Kind.SPRING or hit.kind == BirdSpawn.Kind.SPENT_SPRING:
			_squeeze_spring(_pictures[hit.cell])
			return
		_pictures[hit.cell].queue_free()
		_pictures.erase(hit.cell)
	_burst_shards(hit, flying)


## 炸彈箱爆開：每個炸彈箱閃一下，旁邊的箱子往外碎。雞撞到的那一個已經照平常的方式碎掉了。
func show_blast(bomb: BirdFlightRules.Hit, blasted: Array[BirdFlightRules.Hit]) -> void:
	var bomb_px: Vector2 = Vector2(bomb.at_x_px, bomb.at_y_px)
	_blast_sound.play()
	_flash_blast(bomb_px)
	for hit: BirdFlightRules.Hit in blasted:
		var hit_px: Vector2 = Vector2(hit.at_x_px, hit.at_y_px)
		if _pictures.has(hit.cell):
			_pictures[hit.cell].queue_free()
			_pictures.erase(hit.cell)
		_burst_shards(hit, bomb_px.direction_to(hit_px) * BLAST_SHARD_PX_PER_SEC, BLAST_SHARDS)
		if hit.kind == BirdSpawn.Kind.BOMB:
			_flash_blast(hit_px)


func set_time_speed(time_speed: float) -> void:
	for effect: Node in _flying_shards.get_children():
		var shards: CPUParticles2D = effect as CPUParticles2D
		if shards != null:
			shards.speed_scale = time_speed


## 還留在畫面上的平台在哪，布娃娃要摔在上面。
func list_platform_centers() -> PackedVector2Array:
	var centers: PackedVector2Array = PackedVector2Array()
	for picture: Sprite2D in _pictures.values():
		if picture.frame == FRAME_OF_KIND[BirdSpawn.Kind.PLATFORM]:
			centers.append(picture.position)
	return centers


func _add_pictures(well: BirdSpawn) -> void:
	for cell: int in range(_drawn_cells, well.get_cell_count()):
		var kind: int = well.get_kind(cell)
		if not FRAME_OF_KIND.has(kind):
			continue
		var picture: Sprite2D = Sprite2D.new()
		picture.texture = ThingsTexture
		picture.hframes = PICTURE_FRAMES
		picture.frame = FRAME_OF_KIND[kind]
		picture.scale = Vector2.ONE * PICTURE_SCALE
		picture.position = Vector2(well.get_center_x_px(cell), well.get_center_y_px(cell))
		if kind == BirdSpawn.Kind.CORN:
			picture.material = _corn_ring
		add_child(picture)
		_pictures[cell] = picture
	_drawn_cells = well.get_cell_count()


func _move_foxes(rules: BirdRules) -> void:
	for fox: BirdSpawn.Fox in rules.well.get_foxes():
		if rules.well.get_kind(fox.cell) == BirdSpawn.Kind.CROW:
			_move_crow(fox, rules.get_sim_sec())
			continue
		if not _fox_pictures.has(fox.cell):
			_fox_pictures[fox.cell] = BirdFox.new()
			add_child(_fox_pictures[fox.cell])
		var at_px: Vector2 = Vector2(fox.at_x_px, fox.at_y_px)
		_fox_pictures[fox.cell].drift(at_px, fox.direction, rules.get_sim_sec())


func _move_crow(crow: BirdSpawn.Fox, sim_sec: float) -> void:
	if not _crow_pictures.has(crow.cell):
		_crow_pictures[crow.cell] = BirdCrow.new()
		add_child(_crow_pictures[crow.cell])
	_crow_pictures[crow.cell].drift(Vector2(crow.at_x_px, crow.at_y_px), crow.direction, sim_sec)


func _send_off_crow(hit: BirdFlightRules.Hit) -> void:
	if not _crow_pictures.has(hit.cell):
		return
	if hit.is_theft:
		_crow_pictures[hit.cell].leave_with_feather()
	else:
		_crow_pictures[hit.cell].fall_off()
	_crow_pictures.erase(hit.cell)


func _clear_above(rules: BirdRules) -> void:
	var top_px: float = rules.camera_y_px - CLEAR_ABOVE_PX
	for cell: int in _pictures.keys():
		if _pictures[cell].position.y < top_px:
			_pictures[cell].queue_free()
			_pictures.erase(cell)
	for cell: int in _fox_pictures.keys():
		if _fox_pictures[cell].position.y < top_px:
			_fox_pictures[cell].queue_free()
			_fox_pictures.erase(cell)
	for cell: int in _crow_pictures.keys():
		if _crow_pictures[cell].position.y < top_px:
			_crow_pictures[cell].queue_free()
			_crow_pictures.erase(cell)


func _flash_blast(at_px: Vector2) -> void:
	var corners: PackedVector2Array = PackedVector2Array()
	for side: int in BLAST_SIDES:
		var turn_rad: float = TAU * (side + 0.5) / BLAST_SIDES
		corners.append(
			Vector2.from_angle(turn_rad) * BirdSpawn.CELL_PX * (BirdScoreRules.BLAST_CELLS + 0.5)
		)
	var flash: Polygon2D = Polygon2D.new()
	flash.polygon = corners
	flash.position = at_px
	flash.color = BLAST_COLOR
	flash.scale = Vector2.ONE * BLAST_FROM_SCALE
	_flying_shards.add_child(flash)
	var spread: Tween = flash.create_tween().set_parallel().set_ease(Tween.EASE_OUT)
	spread.tween_property(flash, "scale", Vector2.ONE, BLAST_SEC)
	spread.tween_property(flash, "color", BLAST_END_COLOR, BLAST_SEC)
	spread.finished.connect(flash.queue_free)


## amount 是 0 就照場景裡設定的片數。
func _burst_shards(hit: BirdFlightRules.Hit, flying: Vector2, amount: int = 0) -> void:
	var is_soft: bool = hit.kind == BirdSpawn.Kind.CORN or hit.kind == BirdSpawn.Kind.FOX
	var source: CPUParticles2D = _corn_shards if is_soft else _wood_shards
	var shards: CPUParticles2D = source.duplicate() as CPUParticles2D
	shards.position = Vector2(hit.at_x_px, hit.at_y_px)
	shards.direction = flying.normalized()
	if amount > 0:
		shards.amount = amount
	shards.finished.connect(shards.queue_free)
	_flying_shards.add_child(shards)
	shards.emitting = true


func _squeeze_spring(picture: Sprite2D) -> void:
	picture.modulate = SPENT_COLOR
	picture.scale = Vector2.ONE * PICTURE_SCALE * SQUEEZE_SCALE
	var relax: Tween = picture.create_tween().set_trans(Tween.TRANS_ELASTIC)
	relax.set_ease(Tween.EASE_OUT)
	relax.tween_property(picture, "scale", Vector2.ONE * PICTURE_SCALE, SQUEEZE_SEC)
