extends RefCounted
## 狀態雜湊：把一局的狀態壓成一串指紋碼，用來比兩台機器算的是不是同一局。
## 小數直接寫位元組，不轉成文字，差一個位元就會不一樣。寫入的順序就是呼叫的順序。

const DIGEST_LENGTH: int = 16

var _context: HashingContext = HashingContext.new()


func _init() -> void:
	_context.start(HashingContext.HASH_SHA1)


func put_ints(values: PackedInt64Array) -> void:
	put_bytes(values.to_byte_array())


func put_floats(values: PackedFloat64Array) -> void:
	put_bytes(values.to_byte_array())


## 長度也寫進去，不然兩段相鄰的資料換個切法會算出一樣的結果。
func put_bytes(bytes: PackedByteArray) -> void:
	_context.update(PackedInt64Array([bytes.size()]).to_byte_array())
	# 引擎不收空的內容。
	if not bytes.is_empty():
		_context.update(bytes)


## 只能呼叫一次，回傳 SHA-1 的前 16 個字。
func finish() -> String:
	return _context.finish().hex_encode().left(DIGEST_LENGTH)
