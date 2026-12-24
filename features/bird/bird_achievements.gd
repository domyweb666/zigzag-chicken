extends RefCounted
## 成就清單、一局裡的計數、結算時判定拿到哪幾個。不碰畫面、不碰檔案。
## 門檻照難度表第 16 版的模擬玩家訂的，之後改難度要重新量。
## 加一個成就：LIST 加一行，再到 tools/draw_bird_badges.py 照同樣的順序加一張徽章。

## 前四個會一局一局往上累積，「下一個成就」可以畫進度。後面的只看這一局。
enum Stat {
	BEST_SCORE,
	DEEPEST_ROW,
	LONGEST_COMBO,
	TOTAL_BOXES,
	RUN_BURNS,
	RUN_FOXES,
	RUN_BOMBS,
	RUN_CROWS,
	DIED_EARLY,
	NEAR_BEST
}
enum Tier { BRONZE, SILVER, GOLD }
## 結束畫面上分數的四個來源。被炸碎的箱子算在炸彈那一份。
enum Source { BOXES, BOMBS, FLYING, OTHERS }

const BirdFlightRules := preload("res://features/bird/bird_flight_rules.gd")
const BirdRules := preload("res://features/bird/bird_rules.gd")
const BirdSpawn := preload("res://features/bird/bird_spawn.gd")
const SaveStore := preload("res://features/save/save_store.gd")

const EARLY_TICKS: int = 300
const NEAR_POINTS: int = 200
# 紀錄還很低的時候，差一點很容易，不算。
const NEAR_MIN_BEST: int = 2000
# 編號（存檔用，出去之後不准改）、名字、條件、看哪個數字、門檻、等級。順序就是成就頁的排法。
const LIST: Array[Array] = [
	["row_50", "熱身完畢", "往下 50 排", Stat.DEEPEST_ROW, 50, Tier.BRONZE],
	["row_100", "越掉越深", "往下 100 排", Stat.DEEPEST_ROW, 100, Tier.BRONZE],
	["row_200", "地心引力", "往下 200 排", Stat.DEEPEST_ROW, 200, Tier.SILVER],
	["row_400", "還沒到底", "往下 400 排", Stat.DEEPEST_ROW, 400, Tier.GOLD],
	["score_1000", "四位數", "一局 1000 分", Stat.BEST_SCORE, 1000, Tier.BRONZE],
	["score_5000", "半萬", "一局 5000 分", Stat.BEST_SCORE, 5000, Tier.SILVER],
	["score_10000", "萬分感謝", "一局 10000 分", Stat.BEST_SCORE, 10000, Tier.GOLD],
	["combo_30", "停不下來", "連擊 30", Stat.LONGEST_COMBO, 30, Tier.BRONZE],
	["combo_100", "一路撞到底", "連擊 100", Stat.LONGEST_COMBO, 100, Tier.SILVER],
	["combo_200", "哪有平台", "連擊 200", Stat.LONGEST_COMBO, 200, Tier.GOLD],
	["burn_1", "火雞出爐", "第一次貫穿", Stat.RUN_BURNS, 1, Tier.BRONZE],
	["burn_5", "外酥內嫩", "一局貫穿 5 次", Stat.RUN_BURNS, 5, Tier.GOLD],
	["fox_3", "狐狸再見", "一局撞 3 隻狐狸", Stat.RUN_FOXES, 3, Tier.SILVER],
	["bomb_5", "拆除大隊", "一局引爆 5 個", Stat.RUN_BOMBS, 5, Tier.SILVER],
	["crow_1", "還我羽毛", "貫穿時撞死烏鴉", Stat.RUN_CROWS, 1, Tier.SILVER],
	["boxes_5000", "拆箱達人", "總共撞碎 5000 箱", Stat.TOTAL_BOXES, 5000, Tier.GOLD],
	["early", "忘記飛了", "5 秒內就死掉", Stat.DIED_EARLY, 1, Tier.BRONZE],
	["near", "就差一點", "差一點點破紀錄", Stat.NEAR_BEST, 1, Tier.BRONZE],
]
const SOURCE_OF_KIND: Dictionary[int, int] = {
	BirdSpawn.Kind.BOX: Source.BOXES,
	BirdSpawn.Kind.BOMB: Source.BOMBS,
	BirdSpawn.Kind.FOX: Source.FLYING,
	BirdSpawn.Kind.CROW: Source.FLYING,
	BirdSpawn.Kind.SPRING: Source.OTHERS,
	BirdSpawn.Kind.CORN: Source.OTHERS,
}

var badges: Array[Badge] = []
var ticks: int = 0
var deepest_row: int = 0
var longest_combo: int = 0
var burns: int = 0
var foxes: int = 0
var crows: int = 0
var blasted_boxes: int = 0
# 照 Source 的順序，撞了幾個、給了幾分。
var counts: PackedInt32Array = [0, 0, 0, 0]
var points: PackedInt32Array = [0, 0, 0, 0]


class Badge:
	extends RefCounted
	var id: String = ""
	var title: String = ""
	var condition: String = ""
	var stat: int = 0
	var goal: int = 0
	var tier: int = 0
	# 徽章圖上的第幾格。
	var picture: int = 0


func _init() -> void:
	for row: Array in LIST:
		var badge: Badge = Badge.new()
		badge.picture = badges.size()
		badge.id = row[0]
		badge.title = row[1]
		badge.condition = row[2]
		badge.stat = row[3]
		badge.goal = row[4]
		badge.tier = row[5]
		badges.append(badge)


## 每一拍 rules.step() 之後呼叫，數這一拍撞到什麼。
func watch(rules: BirdRules) -> void:
	ticks += 1
	# 死的時候雞常常已經被彈回上面，要記的是這一局最深到過哪。
	deepest_row = maxi(deepest_row, rules.get_progress())
	if rules.has_event(BirdRules.Event.IGNITED):
		burns += 1
	for hit: BirdFlightRules.Hit in rules.ball.hits:
		longest_combo = maxi(longest_combo, hit.combo)
		if hit.is_theft or not SOURCE_OF_KIND.has(hit.kind):
			continue
		_count(hit, SOURCE_OF_KIND[hit.kind])
	for hit: BirdFlightRules.Hit in rules.blasted:
		longest_combo = maxi(longest_combo, hit.combo)
		points[Source.BOMBS] += hit.points
		if hit.kind == BirdSpawn.Kind.BOMB:
			counts[Source.BOMBS] += 1
		else:
			blasted_boxes += 1


func get_boxes() -> int:
	return counts[Source.BOXES] + blasted_boxes


## 這一局已經加進存檔之後呼叫。回傳這一局才拿到的，old_best 是這一局之前的最高分。
## 加成就之前就有的最高分，對應的分數成就直接補給他，不算這一局拿到的。
func take_new(store: SaveStore, score: int, old_best: int) -> Array[Badge]:
	var fresh: Array[Badge] = []
	var got_ids: PackedStringArray = PackedStringArray()
	for badge: Badge in badges:
		if store.has_badge(badge.id) or _get_value(store, badge.stat, score, old_best) < badge.goal:
			continue
		got_ids.append(badge.id)
		if badge.stat != Stat.BEST_SCORE or old_best < badge.goal:
			fresh.append(badge)
	store.add_badges(got_ids)
	return fresh


func get_got_count(store: SaveStore) -> int:
	var got_count: int = 0
	for badge: Badge in badges:
		got_count += int(store.has_badge(badge.id))
	return got_count


## 還沒拿到、數得出進度的成就裡，完成比例最高的那個。都拿完了回傳 null。
func get_next(store: SaveStore) -> Badge:
	var closest: Badge = null
	var closest_share: float = -1.0
	for badge: Badge in badges:
		if store.has_badge(badge.id) or badge.stat > Stat.TOTAL_BOXES:
			continue
		var share: float = float(get_reached(store, badge)) / badge.goal
		if share > closest_share:
			closest_share = share
			closest = badge
	return closest


## 會累積的成就現在到多少。
func get_reached(store: SaveStore, badge: Badge) -> int:
	return _get_value(store, badge.stat, 0, 0)


func _count(hit: BirdFlightRules.Hit, source: int) -> void:
	points[source] += hit.points
	# 彈簧撞第二次以後就不算了，分數也是。
	if hit.points == 0 and hit.kind == BirdSpawn.Kind.SPRING:
		return
	counts[source] += 1
	foxes += int(hit.kind == BirdSpawn.Kind.FOX)
	crows += int(hit.kind == BirdSpawn.Kind.CROW)


func _get_value(store: SaveStore, stat: int, score: int, old_best: int) -> int:
	var is_near: bool = score <= old_best and old_best - score <= NEAR_POINTS
	var values: Dictionary[int, int] = {
		Stat.BEST_SCORE: store.get_best_score(),
		Stat.DEEPEST_ROW: store.get_deepest_row(),
		Stat.LONGEST_COMBO: store.get_longest_combo(),
		Stat.TOTAL_BOXES: store.get_total_boxes(),
		Stat.RUN_BURNS: burns,
		Stat.RUN_FOXES: foxes,
		Stat.RUN_BOMBS: counts[Source.BOMBS],
		Stat.RUN_CROWS: crows,
		Stat.DIED_EARLY: int(ticks < EARLY_TICKS),
		Stat.NEAR_BEST: int(is_near and old_best >= NEAR_MIN_BEST),
	}
	return values[stat]
