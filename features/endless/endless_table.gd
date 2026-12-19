extends RefCounted
## 分段線性整數表：每顆旋鈕是一串 [進度, 值, 進度, 值, ...]，中間整數內插（往 0 截尾），超過最後一點持平。
## 旋鈕的名字、硬下限、開局參數的名字由遊戲傳進來，這支不認識任何一款遊戲。

const EndlessReader := preload("res://features/endless/endless_reader.gd")

const SCHEMA_TEXT: String = "difficulty/1"

var _knob_names: PackedStringArray = PackedStringArray()
var _knobs: Array[PackedInt64Array] = []
var _openings: PackedInt64Array = PackedInt64Array()
var _revision: int = 0
var _errors: PackedStringArray = PackedStringArray()


func _init(
	reader: EndlessReader,
	prefix: String,
	knob_names: PackedStringArray,
	knob_floors: PackedInt64Array,
	opening_names: PackedStringArray
) -> void:
	_knob_names = knob_names
	var schema: String = reader.take_text(prefix + "schema")
	if schema != SCHEMA_TEXT:
		_errors.append("schema 要是 %s，收到 %s" % [SCHEMA_TEXT, schema])
	_revision = reader.take_int(prefix + "revision")
	for knob_index: int in knob_names.size():
		var points: PackedInt64Array = reader.take_int_list(
			prefix + "knobs." + knob_names[knob_index]
		)
		_knobs.append(_validate_points(knob_names[knob_index], points, knob_floors[knob_index]))
	for opening_name: String in opening_names:
		_openings.append(reader.take_int(prefix + "opening." + opening_name))
	_errors.append_array(reader.finish())


func get_value(knob: int, progress: int) -> int:
	var points: PackedInt64Array = _knobs[knob]
	if progress <= points[0]:
		return points[1]
	var count: int = points.size() / 2
	for index: int in range(1, count):
		var next_progress: int = points[index * 2]
		if progress <= next_progress:
			var prev_progress: int = points[index * 2 - 2]
			var prev_value: int = points[index * 2 - 1]
			var next_value: int = points[index * 2 + 1]
			var span: int = next_progress - prev_progress
			return prev_value + (next_value - prev_value) * (progress - prev_progress) / span
	return points[count * 2 - 1]


func get_opening(index: int) -> int:
	return _openings[index]


func get_revision() -> int:
	return _revision


func get_errors() -> PackedStringArray:
	return _errors


# 點數不成對、進度沒往上、值低於硬下限，一律記錯，由呼叫的人停在錯誤畫面。
# 點數不成對時換成一個只有硬下限的點，get_value 才不會讀到陣列外面。
func _validate_points(
	knob_name: String, points: PackedInt64Array, floor_value: int
) -> PackedInt64Array:
	if points.size() < 2 or points.size() % 2 != 0:
		_errors.append("knobs.%s 要是 [進度, 值, 進度, 值, ...] 成對的數字" % knob_name)
		return PackedInt64Array([0, floor_value])
	for index: int in points.size() / 2:
		if index > 0 and points[index * 2] <= points[index * 2 - 2]:
			_errors.append("knobs.%s 的進度要一路變大，第 %d 點沒有" % [knob_name, index + 1])
		if points[index * 2 + 1] < floor_value:
			_errors.append(
				(
					"knobs.%s 第 %d 點的值 %d 低於硬下限 %d"
					% [knob_name, index + 1, points[index * 2 + 1], floor_value]
				)
			)
	return points
