extends RefCounted
## 讀 JSON、照路徑取整數，收集錯誤。全專案除了存檔，只有這支可以碰 Variant 與 JSON 解析。
## 每取一個鍵就記下來；finish() 會把「從頭到尾沒人取用的鍵」也當錯誤，拼錯的鍵才不會被默默忽略。

const PATH_SEPARATOR: String = "."

var _source_name: String = ""
var _root: Dictionary = {}
var _errors: PackedStringArray = PackedStringArray()
var _leaf_paths: PackedStringArray = PackedStringArray()
var _taken_paths: Dictionary = {}


func _init(source_name: String) -> void:
	_source_name = source_name


func load_resource(resource: JSON) -> void:
	if resource == null:
		_errors.append("%s：讀不到檔案" % _source_name)
		return
	var parsed: Variant = resource.data
	if typeof(parsed) != TYPE_DICTIONARY:
		_errors.append("%s：最外層要是 { }" % _source_name)
		return
	_root = parsed
	_collect_leaves(_root, "")


func take_int(path: String) -> int:
	var found: Variant = _find(path)
	if found == null:
		return 0
	return _to_int(path, found)


func take_int_list(path: String) -> PackedInt64Array:
	var result: PackedInt64Array = PackedInt64Array()
	var found: Variant = _find(path)
	if found == null:
		return result
	if typeof(found) != TYPE_ARRAY:
		_errors.append("%s：%s 要是一串數字 [ ]" % [_source_name, path])
		return result
	var items: Array = found
	for item: Variant in items:
		result.append(_to_int(path, item))
	return result


func take_text(path: String) -> String:
	var found: Variant = _find(path)
	if found == null:
		return ""
	if typeof(found) != TYPE_STRING:
		_errors.append("%s：%s 要是文字" % [_source_name, path])
		return ""
	var text: String = found
	return text


func finish() -> PackedStringArray:
	var result: PackedStringArray = _errors.duplicate()
	for leaf_path: String in _leaf_paths:
		if not _taken_paths.has(leaf_path):
			result.append("%s：%s 沒有程式在用，是不是拼錯了" % [_source_name, leaf_path])
	return result


func _find(path: String) -> Variant:
	_taken_paths[path] = true
	var current: Variant = _root
	for part: String in path.split(PATH_SEPARATOR):
		if typeof(current) != TYPE_DICTIONARY:
			_errors.append("%s：找不到 %s" % [_source_name, path])
			return null
		var level: Dictionary = current
		if not level.has(part):
			_errors.append("%s：找不到 %s" % [_source_name, path])
			return null
		current = level[part]
	return current


# Godot 把 JSON 的數字一律讀成 float，這裡確認它真的是整數才轉。
func _to_int(path: String, raw: Variant) -> int:
	var kind: int = typeof(raw)
	if kind == TYPE_INT:
		var whole: int = raw
		return whole
	if kind != TYPE_FLOAT:
		_errors.append("%s：%s 要是整數" % [_source_name, path])
		return 0
	var number: float = raw
	if number != floorf(number):
		_errors.append("%s：%s 有小數 %s，要寫整數" % [_source_name, path, str(number)])
		return 0
	return int(number)


func _collect_leaves(node: Dictionary, prefix: String) -> void:
	for key: Variant in node.keys():
		var name: String = str(key)
		var path: String = name if prefix.is_empty() else prefix + PATH_SEPARATOR + name
		var child: Variant = node[key]
		if typeof(child) == TYPE_DICTIONARY:
			var child_dict: Dictionary = child
			_collect_leaves(child_dict, path)
		else:
			_leaf_paths.append(path)
