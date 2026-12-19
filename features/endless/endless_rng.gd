extends RefCounted
## 邏輯亂數：xoshiro128++，狀態是 4 個 32 位元整數。
## 每條串流由 (這局的 seed, 用途編號, 第幾格) 派生，派生用 32 位元混合函式。
## 全程不靠 64 位元整數溢位繞回：乘法拆成 16 位元兩段，中間值都小於 2 的 49 次方。
## 顯示與聲音不准用這個物件，邏輯不准用全域 randf()。

const RNG_VERSION: int = 1
const MASK_32: int = 0xFFFFFFFF
const MASK_16: int = 0xFFFF
const GOLDEN_GAMMA: int = 0x9E3779B9
const MIX_MULTIPLIER_A: int = 0x21F0AAAD
const MIX_MULTIPLIER_B: int = 0x735A2D97
const U32_RANGE: float = 4294967296.0
const MAX_BELOW_COUNT: int = 0x7FFFFFFF

var _s0: int = 0
var _s1: int = 0
var _s2: int = 0
var _s3: int = 0


func _init(run_seed: int, stream_id: int, slot: int) -> void:
	var words: PackedInt64Array = PackedInt64Array()
	words.resize(4)
	for word_index: int in 4:
		var mixed: int = mix32((run_seed + GOLDEN_GAMMA * (word_index + 1)) & MASK_32)
		mixed = mix32(mixed ^ (slot & MASK_32))
		words[word_index] = mix32(mixed ^ (stream_id & MASK_32))
	_s0 = words[0]
	_s1 = words[1]
	_s2 = words[2]
	_s3 = words[3]
	# xoshiro 的狀態不能全是 0，全 0 會一直吐 0。
	if _s0 == 0 and _s1 == 0 and _s2 == 0 and _s3 == 0:
		_s0 = 1


# 兩個 0 到 2^32-1 的整數相乘取低 32 位元，不靠溢位繞回。
static func imul32(left: int, right: int) -> int:
	var low_part: int = left * (right & MASK_16)
	var high_part: int = (left * ((right >> 16) & MASK_16)) & MASK_16
	return (low_part + (high_part << 16)) & MASK_32


static func mix32(value: int) -> int:
	var mixed: int = value & MASK_32
	mixed ^= mixed >> 16
	mixed = imul32(mixed, MIX_MULTIPLIER_A)
	mixed ^= mixed >> 15
	mixed = imul32(mixed, MIX_MULTIPLIER_B)
	mixed ^= mixed >> 15
	return mixed


static func rotl32(value: int, amount: int) -> int:
	return ((value << amount) | (value >> (32 - amount))) & MASK_32


func next_u32() -> int:
	var result: int = (rotl32((_s0 + _s3) & MASK_32, 7) + _s0) & MASK_32
	var shifted: int = (_s1 << 9) & MASK_32
	_s2 ^= _s0
	_s3 ^= _s1
	_s1 ^= _s2
	_s0 ^= _s3
	_s2 ^= shifted
	_s3 = rotl32(_s3, 11)
	return result


# 0 到 count-1。count 限 1 到 2^31-1，乘積才不會超過 2^63。
func next_below(count: int) -> int:
	if count < 1 or count > MAX_BELOW_COUNT:
		push_error("EndlessRng.next_below: count 超出範圍 %d" % count)
		return 0
	return (next_u32() * count) >> 32


# [0, 1)。u32 除以 2^32 在 64 位元浮點數裡是精確的。
func next_unit() -> float:
	return float(next_u32()) / U32_RANGE


func get_state() -> PackedInt64Array:
	return PackedInt64Array([_s0, _s1, _s2, _s3])
