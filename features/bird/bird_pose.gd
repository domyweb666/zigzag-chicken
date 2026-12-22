extends Node
## 雞的表情和姿勢：看現在的狀況挑圖上的哪一列。打轉和壓扁在 bird_chicken.gd，這裡不管。

# 順序就是 tools/draw_bird_chicken.py 的 ROWS。會拍翅膀的每種連續三列：翅膀往上、平舉、往下。
enum Row {
	STAND,
	BLINK,
	AIM,
	FLAP,
	FLAP_LEVEL,
	FLAP_DOWN,
	FALL,
	FALL_LEVEL,
	FALL_DOWN,
	SCARED,
	SCARED_LEVEL,
	SCARED_DOWN,
	EXCITED,
	EXCITED_LEVEL,
	EXCITED_DOWN,
	DASH,
	OUCH,
	CHEW,
	CHEW_SHUT,
	DIZZY,
	DIZZY_TURN,
	DEAD,
}
enum Mood { HOVER, REST, FALL, AIM, DASH, SCARED, EXCITED }

const BirdBody := preload("res://features/bird/bird_body.gd")
const BirdFlightRules := preload("res://features/bird/bird_flight_rules.gd")

const OUCH_SEC: float = 0.22
const CHEW_SEC: float = 0.7
const DIZZY_SEC: float = 1.0
const TURNS_PER_SEC: float = 7.0
const BLINK_EVERY_SEC: float = 2.2
const BLINK_SEC: float = 0.12
# 拍一下翅膀依序用哪幾列：往上、平舉、往下、平舉。
const FLAP_STEPS: PackedInt32Array = [0, 1, 2, 1]
const HOVER_FLAPS_PER_SEC: float = 2.5
const FALL_FLAPS_PER_SEC: float = 5.0
const SCARED_FLAPS_PER_SEC: float = 8.0
# 站著的時候整隻往上提，腳才會踩在草上，不會陷進土裡。
const STAND_LIFT_PX: float = 26.0
const LIFT_PX_PER_SEC: float = 260.0
const REST_PX_PER_SEC: float = 150.0
const FALL_PX_PER_SEC: float = 300.0
const SCARED_GAP_PX: float = 420.0
const EXCITED_COMBO: int = 8
const MOOD_ROWS: Dictionary[int, int] = {
	Mood.HOVER: Row.FLAP,
	Mood.REST: Row.STAND,
	Mood.FALL: Row.FALL,
	Mood.AIM: Row.AIM,
	Mood.DASH: Row.DASH,
	Mood.SCARED: Row.SCARED,
	Mood.EXCITED: Row.EXCITED,
}
const FLAPS_PER_SEC: Dictionary[int, float] = {
	Mood.HOVER: HOVER_FLAPS_PER_SEC,
	Mood.FALL: FALL_FLAPS_PER_SEC,
	Mood.SCARED: SCARED_FLAPS_PER_SEC,
	Mood.EXCITED: FALL_FLAPS_PER_SEC,
}

var _clock_sec: float = 0.0
var _flap_turns: float = 0.0
var _react_row: int = Row.STAND
var _react_sec: float = 0.0
var _lift_px: float = 0.0

@onready var _body: BirdBody = %Body


## 一下子的反應（撞到、吃到、頭昏），時間到就回到原本的表情。
func react(row: int, seconds: float) -> void:
	# 頭昏的時候撞到東西還是頭昏。
	if _react_sec > 0 and _react_row == Row.DIZZY:
		return
	_react_row = row
	_react_sec = seconds


## 同時符合好幾個時，寫在前面的先算。
func pick_mood(velocity: Vector2, combo: int, spike_gap_px: float) -> int:
	if combo >= EXCITED_COMBO:
		return Mood.EXCITED
	if velocity.length() > BirdFlightRules.PLOW_PX_PER_SEC:
		return Mood.DASH
	if spike_gap_px < SCARED_GAP_PX:
		return Mood.SCARED
	if velocity.length() < REST_PX_PER_SEC:
		return Mood.REST
	return Mood.FALL if velocity.y > FALL_PX_PER_SEC else Mood.HOVER


func show_mood(mood: int, delta: float) -> void:
	_clock_sec += delta
	_react_sec -= delta
	if FLAPS_PER_SEC.has(mood):
		_flap_turns += FLAPS_PER_SEC[mood] * delta
	_body.pose_row = _pick_row(mood)
	# 站著瞄準時維持原本的高度，不要一按就陷下去。
	if mood != Mood.AIM:
		var lift_px: float = STAND_LIFT_PX if mood == Mood.REST else 0.0
		_lift_px = move_toward(_lift_px, lift_px, LIFT_PX_PER_SEC * delta)


func get_lift_px() -> float:
	return _lift_px


## 死掉：X 眼，翅膀攤開不再動。
func go_limp() -> void:
	_body.pose_row = Row.DEAD


func _pick_row(mood: int) -> int:
	# 連擊高的時候一直在撞東西，撞到也維持興奮的臉，不然永遠看不到。
	var is_thrilled: bool = mood == Mood.EXCITED and _react_row == Row.OUCH
	if _react_sec > 0 and not is_thrilled:
		return _react_row + _get_turn() if _react_row != Row.OUCH else Row.OUCH
	if FLAPS_PER_SEC.has(mood):
		var step: int = int(_flap_turns * FLAP_STEPS.size()) % FLAP_STEPS.size()
		return MOOD_ROWS[mood] + FLAP_STEPS[step]
	var is_blinking: bool = fmod(_clock_sec, BLINK_EVERY_SEC) < BLINK_SEC
	return Row.BLINK if is_blinking and mood == Mood.REST else MOOD_ROWS[mood]


# 兩格輪流：嚼玉米、頭昏打轉都用同一個節拍。
func _get_turn() -> int:
	return int(_clock_sec * TURNS_PER_SEC) % 2
