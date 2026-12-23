extends RefCounted
## 分數、連擊、集氣、著火。撞到什麼、什麼時候斷連擊由 bird_rules.gd 決定，這裡只管算。
## 不加底線的欄位給畫面讀，不准改。

const BirdFlightRules := preload("res://features/bird/bird_flight_rules.gd")
const BirdSpawn := preload("res://features/bird/bird_spawn.gd")

# 時間的單位：一拍的千分之一。60 個等於 1 毫秒。
const PARTS_PER_MS: int = 60
const COMBO_POINTS_MAX: int = 30
const FULL_CHARGE: int = 15
const BURN_PARTS: int = 3000 * PARTS_PER_MS
# 爆炸碰得到兩格內的箱子，斜角太遠的不算。
const BLAST_CELLS: int = 2
const BLAST_REACH_SQUARED: int = 5

var score: int = 0
var combo: int = 0
var charge: int = 0
var burn_parts: int = 0
# 射出去之後撞到的才給分；沒射過、或慢到連擊歸零之後，都要再射一次才重新開始。
var is_scoring: bool = false


func is_burning() -> bool:
	return burn_parts > 0


## 撞到一個：加連擊、加分、集氣，結果寫回 hit 給畫面跳字。
func score_hit(hit: BirdFlightRules.Hit, bonus_points: int) -> void:
	if is_scoring:
		combo += 1
		hit.points = mini(combo, COMBO_POINTS_MAX) + bonus_points
		score += hit.points
		_add_charge()
	hit.combo = combo
	hit.score = score


## 周圍的箱子全碎，每個都算連擊，碰到別的炸彈箱就接著爆。不推開雞，飛行才不會變。
func take_blast(well: BirdSpawn, bomb_cell: int) -> Array[BirdFlightRules.Hit]:
	var blasted: Array[BirdFlightRules.Hit] = []
	var bombs: PackedInt32Array = [bomb_cell]
	while not bombs.is_empty():
		var middle: int = bombs[0]
		bombs.remove_at(0)
		for cell: int in _list_blast_cells(well, middle):
			var hit: BirdFlightRules.Hit = BirdFlightRules.Hit.new()
			hit.kind = well.get_kind(cell)
			hit.cell = cell
			hit.at_x_px = well.get_center_x_px(cell)
			hit.at_y_px = well.get_center_y_px(cell)
			if hit.kind == BirdSpawn.Kind.BOMB:
				bombs.append(cell)
			well.take_hit(cell, hit.kind)
			score_hit(hit, 0)
			blasted.append(hit)
	return blasted


func burn_down(moved_permille: int) -> void:
	if burn_parts == 0:
		return
	burn_parts = maxi(burn_parts - moved_permille, 0)
	charge = charge if burn_parts > 0 else 0


## 著火時不斷連擊。真的斷了才回傳 true。
func drop_combo() -> bool:
	if combo == 0 or burn_parts > 0:
		return false
	combo = 0
	charge = 0
	return true


## 在這一格爆炸會碎掉哪幾格。只有箱子和炸彈箱會碎。
func _list_blast_cells(well: BirdSpawn, middle: int) -> PackedInt32Array:
	var cells: PackedInt32Array = PackedInt32Array()
	for down: int in range(-BLAST_CELLS, BLAST_CELLS + 1):
		for across: int in range(-BLAST_CELLS, BLAST_CELLS + 1):
			var column: int = middle % BirdSpawn.COLUMNS + across
			var cell: int = middle + down * BirdSpawn.COLUMNS + across
			if down * down + across * across > BLAST_REACH_SQUARED:
				continue
			if (
				column < 0
				or column >= BirdSpawn.COLUMNS
				or cell < 0
				or cell >= well.get_cell_count()
			):
				continue
			var kind: int = well.get_kind(cell)
			if kind == BirdSpawn.Kind.BOX or kind == BirdSpawn.Kind.BOMB:
				cells.append(cell)
	return cells


func _add_charge() -> void:
	if burn_parts > 0:
		return
	charge += 1
	if charge >= FULL_CHARGE:
		burn_parts = BURN_PARTS
