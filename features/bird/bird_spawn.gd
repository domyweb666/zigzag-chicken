extends RefCounted
## 生成：管道是一串轉折點，第 k 個轉折點只看 (難度表, seed, k, 上一個轉折點)，不讀玩家。
## 座標用毫像素（1 px = 1000 mpx），全整數。前進軸 x 往右，橫向軸 y 往下（跟畫面一樣）。
## 每一段有自己的斜率（千分比，1000 = 45 度往下、-1000 = 45 度往上）。
## 速度指沿著路徑走的速度，陡坡緩坡一樣快（多米 2026-12-17：坡長就快、坡短就慢不一致）。
## 玩家點一下，鳥就換成下一段的斜率，所以只要在轉角點對時機就能沿著中線飛。

enum Knob { WINDOW_MS, LOOKAHEAD_MS, TURN_GAP_MS, TURN_PERMILLE, GAP_JITTER_PERMILLE }
enum Opening { RUNWAY_MS }
## make_node 回傳陣列的欄位：新轉折點的位置、中線、半淨寬，以及從上一個點到它那一段的斜率與沿坡速度。
## calc_start_node 只有前三個欄位。
enum NodeField { POS, CENTER, HALF, SLOPE, SPEED }

const EndlessRng := preload("res://features/endless/endless_rng.gd")
const EndlessTable := preload("res://features/endless/endless_table.gd")

const KNOB_NAMES: PackedStringArray = [
	"window_ms", "lookahead_ms", "turn_gap_ms", "turn_permille", "gap_jitter_permille"
]
# 硬下限：可視 600 ms、轉彎間隔 250 ms 照七款評估。時間窗研究定 150 ms，理由是按住型「按下再放開最快約 130 ms」；
# 極速鳥改成點一下型，沒有這個限制，多米 2026-12-17 要一開局就死六成以上，下限降到 50 ms。
# 轉彎間隔長短不一的幅度（千分比）沒有下限，0 就是每段一樣長。
const KNOB_FLOORS: PackedInt64Array = [50, 600, 250, 0, 0]
const OPENING_NAMES: PackedStringArray = ["runway_ms"]

const MPX_PER_PX: int = 1000
const PERMILLE: int = 1000
const MS_PER_SEC: int = 1000
# 斜邊長用百萬分比算，整數開方才夠準。
const PER_MILLION: int = PERMILLE * PERMILLE

# 速度的換算基準，照畫面放大之前定的：直向螢幕寬 1080，鳥在左邊 240，前方看得到 840。
# 畫面後來放大了，實際看得到的比較少，但改這個數字會改速度和難度，所以不跟著改。
# 研究用的 1440 是往上捲的版本，這裡不適用。
const VISIBLE_AHEAD_PX: int = 840
const FIELD_TOP_MPX: int = 300 * MPX_PER_PX
const FIELD_BOTTOM_MPX: int = 1800 * MPX_PER_PX
const FIELD_MID_MPX: int = (FIELD_TOP_MPX + FIELD_BOTTOM_MPX) / 2
# 判定半寬比畫出來的雞小很多：擦到羽毛不算死，玩家才會覺得公平。
const HITBOX_HALF_MPX: int = 12 * MPX_PER_PX
# 鳥身後那一段平的要蓋到畫面左緣（鳥在 240 px）。
const BIRD_BACK_MPX: int = 300 * MPX_PER_PX
# 角度在 20 到 60 度之間變化（多米 2026-12-17：不要都是 45 度）。斜率千分比 = tan(角度) × 1000。
# 最緩 20 度：每個轉角照樣是右上、右下大翻轉，翻轉幅度至少 40 度。
const GENTLEST_SLOPE_PERMILLE: int = 364
# 最陡 60 度。時間窗的換算以「60 度往上接 60 度往下」這種全遊戲最急的轉角為準。
const MAX_SLOPE_PERMILLE: int = 1732
const LEVEL_STREAM: int = 1
# 沿坡速度固定時，轉角早晚 dt 毫秒造成的上下偏差 = 速度 × dt × cos a × (tan a + tan b)，
# a 是誤差那段時間鳥走的方向、b 是另一段。兩段都在 20 到 60 度時，最大值是 a = 30 度、b = 60 度的 2 倍。
const WORST_TURN_PERMILLE: int = 2000


static func calc_speed_px_per_sec(table: EndlessTable, node_index: int) -> int:
	return VISIBLE_AHEAD_PX * MS_PER_SEC / table.get_value(Knob.LOOKAHEAD_MS, node_index)


# 鳥中心可以待的範圍是中線上下各一個半淨寬。轉角早晚可以差的總時間 = 淨寬 ÷ (沿坡速度 × 偏差倍數)。
# 用最壞的偏差倍數反推半淨寬，任何轉角的容許時間都不會少於 WINDOW_MS；
# 大部分轉角沒那麼刁鑽，實際容許的時間比 WINDOW_MS 寬。
static func calc_half_mpx(table: EndlessTable, node_index: int) -> int:
	var speed_px: int = calc_speed_px_per_sec(table, node_index)
	var window_ms: int = table.get_value(Knob.WINDOW_MS, node_index)
	return speed_px * window_ms * WORST_TURN_PERMILLE / (2 * PERMILLE)


## 斜率 slope 的路徑，往右走 1 對應沿坡走多長（百萬分比）。往右的速度 = 沿坡速度 × 百萬 ÷ 這個值。
static func calc_hypot_per_million(slope_permille: int) -> int:
	var rise: int = slope_permille * PERMILLE
	return calc_isqrt(PER_MILLION * PER_MILLION + rise * rise)


# 整數開方（往下取整）。引擎的 sqrt 是浮點，深模組在電腦和手機上要算出一模一樣的整數，所以自己算。
static func calc_isqrt(value: int) -> int:
	if value <= 0:
		return 0
	var root: int = value
	var next_root: int = (root + 1) / 2
	while next_root < root:
		root = next_root
		next_root = (root + value / root) / 2
	return root


static func calc_start_node(table: EndlessTable) -> PackedInt64Array:
	return PackedInt64Array([-BIRD_BACK_MPX, FIELD_MID_MPX, calc_half_mpx(table, 0)])


static func make_node(
	table: EndlessTable,
	run_seed: int,
	node_index: int,
	prev_pos_mpx: int,
	prev_center_mpx: int,
	prev_slope_permille: int
) -> PackedInt64Array:
	var prev: int = node_index - 1
	var speed_px: int = calc_speed_px_per_sec(table, prev)
	var half_mpx: int = calc_half_mpx(table, node_index)
	if node_index == 1:
		# 第一段是起飛跑道：平的、比較長，起飛後有時間看清楚第一個轉角。
		var runway_mpx: int = BIRD_BACK_MPX + speed_px * table.get_opening(Opening.RUNWAY_MS)
		return PackedInt64Array([prev_pos_mpx + runway_mpx, prev_center_mpx, half_mpx, 0, speed_px])
	# 不管用不用得到，每個轉折點固定抽兩個亂數（先斜率、再長短），改抽法才不會牽動別的地方。
	var level_rng: EndlessRng = EndlessRng.new(run_seed, LEVEL_STREAM, node_index)
	var slope_roll: int = level_rng.next_below(PER_MILLION)
	var along_mpx: int = speed_px * _pick_gap_ms(table, prev, level_rng.next_below(PER_MILLION))
	var slope: int = _pick_slope(
		table.get_value(Knob.TURN_PERMILLE, prev),
		-_calc_slope_room(prev_center_mpx - _calc_lowest_center(half_mpx), along_mpx),
		_calc_slope_room(_calc_highest_center(half_mpx) - prev_center_mpx, along_mpx),
		prev_slope_permille,
		slope_roll
	)
	var forward_mpx: int = along_mpx * PER_MILLION / calc_hypot_per_million(slope)
	var center_mpx: int = prev_center_mpx + forward_mpx * slope / PERMILLE
	return PackedInt64Array([prev_pos_mpx + forward_mpx, center_mpx, half_mpx, slope, speed_px])


# 每一段飛多久在「轉彎間隔 ×（1 ± 幅度）」之間均勻抽。多米 2026-12-19 玩第 10 版發現每段一樣長，
# 閉著眼睛照固定節奏點就能過（模擬的閉眼玩家中位活 46 秒，比高手還久），所以長短要不一樣。
# 抽到太短的一律拉回轉彎間隔的硬下限，再短手指來不及。
static func _pick_gap_ms(table: EndlessTable, node_index: int, roll: int) -> int:
	var gap_ms: int = table.get_value(Knob.TURN_GAP_MS, node_index)
	var jitter_permille: int = table.get_value(Knob.GAP_JITTER_PERMILLE, node_index)
	var factor_permille: int = PERMILLE - jitter_permille + roll % (2 * jitter_permille + 1)
	return maxi(gap_ms * factor_permille / PERMILLE, KNOB_FLOORS[Knob.TURN_GAP_MS])


static func _calc_lowest_center(half_mpx: int) -> int:
	return FIELD_TOP_MPX + half_mpx + HITBOX_HALF_MPX


static func _calc_highest_center(half_mpx: int) -> int:
	return FIELD_BOTTOM_MPX - half_mpx - HITBOX_HALF_MPX


# 新轉折點的中線要留在畫面裡：沿坡走 along 之後上下最多只能移動 room，換算成斜率上限。
# 上下移動 = along × sin，sin ≤ room ÷ along 等於 tan ≤ room ÷ √(along² − room²)。
static func _calc_slope_room(room_mpx: int, along_mpx: int) -> int:
	if room_mpx <= 0:
		return 0
	if room_mpx >= along_mpx:
		return MAX_SLOPE_PERMILLE
	return room_mpx * PERMILLE / calc_isqrt(along_mpx * along_mpx - room_mpx * room_mpx)


# 每一段都跟上一段上下反向：上一段往下，這一段就往上；起飛跑道之後第一段往哪邊由亂數決定。
# 陡度在 [20 度, 這時最陡] 之間均勻抽，這時最陡 = 60 度的斜率 × 轉彎幅度千分比；
# 再被畫面上下邊界夾住，夾到沒空間時走平的（只有設定很極端時才會發生）。
static func _pick_slope(
	turn_permille: int, slope_low: int, slope_high: int, prev_slope: int, roll: int
) -> int:
	var direction: int = 1 if roll % 2 == 0 else -1
	if prev_slope != 0:
		direction = -signi(prev_slope)
	var room: int = slope_high if direction > 0 else -slope_low
	var steepest: int = mini(MAX_SLOPE_PERMILLE * turn_permille / PERMILLE, room)
	if steepest <= 0:
		return 0
	var gentlest: int = mini(GENTLEST_SLOPE_PERMILLE, steepest)
	var magnitude: int = gentlest + (roll / 2) % (steepest - gentlest + 1)
	return direction * magnitude
