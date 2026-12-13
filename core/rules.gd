extends RefCounted
## A state is a single immutable value for history, search and replay. Four
## clockwise slots per platform (N,E,S,W) are followed by one progress digit
## per ship in input order. For legacy boards with unique singleton ships the
## placement already determines every digit, so their old keys stay unchanged.

const SYMBOLS := "ABCD"
const DIRECTIONS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]

var initial: String
var platform_count: int
var slot_count: int
var goals := {} # Fixed slot -> entire ordered manifest (not just its head).
var _cursor := {} # Fixed slot -> progress digit's absolute index in the state.
var _final: String
var _outgoing := {}
var _incoming := {}
var _errors: Array[String] = []


func _init(level: Dictionary) -> void:
	var positions: Array[Vector2i] = []
	var platforms = level.get("platforms")
	if not platforms is Array or platforms.is_empty():
		_errors.append("Platform listesi eksik.")
		return
	for point in platforms:
		if not _pair(point) or not _integer(point[0]) or not _integer(point[1]):
			_errors.append("Geçersiz platform koordinatı.")
			return
		var pos := Vector2i(int(point[0]), int(point[1]))
		if positions.has(pos):
			_errors.append("Üst üste gelen platformlar.")
		positions.append(pos)
	platform_count = positions.size()
	slot_count = platform_count * 4
	initial = str(level.get("start", ""))
	if initial.length() != slot_count or initial == "-".repeat(initial.length()):
		_errors.append("Başlangıç yükleri veya yuva sayısı geçersiz.")
		return
	var bridges = level.get("bridges")
	var ships = level.get("goals")
	if not bridges is Array or not ships is Array:
		_errors.append("Köprü ve gemi listeleri gerekli.")
		return
	for edge in bridges:
		if not _pair(edge) or not _slot(edge[0]) or not _slot(edge[1]):
			_errors.append("Geçersiz köprü ucu.")
			continue
		var source := int(edge[0])
		var target := int(edge[1])
		if _linked(source) or _linked(target):
			_errors.append("Aynı yuvada birden çok köprü.")
		var delta := positions[target >> 2] - positions[source >> 2]
		if delta != DIRECTIONS[source % 4] or (source + 2) % 4 != target % 4:
			_errors.append("Köprü uçları karşılıklı değil.")
		_outgoing[source] = target
		_incoming[target] = source
	var manifest := ""
	var track := false
	for goal in ships:
		if not _pair(goal) or not _slot(goal[0]) or not _order(goal[1]):
			_errors.append("Geçersiz hedef.")
			continue
		var slot := int(goal[0])
		var order: String = goal[1]
		if _linked(slot) or goals.has(slot):
			_errors.append("Hedef yuvası başka bir bağlantıyla çakışıyor.")
		if initial[slot] == order[0]:
			_errors.append("Başlangıçta teslim edilmiş yük.")
		track = track or order.length()>1 or manifest.contains(order)
		manifest += order
		goals[slot] = order
	for cargo in initial:
		if cargo != "-" and not SYMBOLS.contains(cargo):
			_errors.append("Geçersiz yük: " + cargo)
	for symbol in SYMBOLS:
		if initial.count(symbol) != manifest.count(symbol):
			_errors.append("Sipariş ve yük sayıları farklı: " + symbol)
	_final = "-".repeat(slot_count)
	if track:
		for slot in goals:
			_cursor[slot] = initial.length()
			initial += "0"
			_final += str(goals[slot].length())


static func _integer(value: Variant) -> bool:
	return value is int or (value is float and value == floorf(value))


static func _pair(value: Variant) -> bool:
	return value is Array and value.size() == 2


static func _order(value: Variant) -> bool:
	if not value is String or value.length()<1 or value.length()>3:
		return false
	for symbol in value:
		if not SYMBOLS.contains(symbol):
			return false
	return true


func _slot(value: Variant) -> bool:
	return _integer(value) and value >= 0 and value < slot_count


func _linked(slot: int) -> bool:
	return _outgoing.has(slot) or _incoming.has(slot)


func validate() -> Array[String]:
	return _errors.duplicate()


func bridge_target(slot: int) -> int:
	return _outgoing.get(slot, -1)


func bridge_source(slot: int) -> int:
	return _incoming.get(slot, -1)


func won(state: String) -> bool:
	return state == _final


func progress(state: String, slot: int) -> int:
	if _cursor.is_empty():
		return 0 if state.contains(goals[slot]) else 1
	return state.unicode_at(_cursor[slot])-48


func current(state: String, slot: int) -> String:
	var index := progress(state, slot)
	return goals[slot].substr(index, 1)


func remaining(state: String, slot: int) -> String:
	return goals[slot].substr(progress(state, slot))


## For external solver requests. A malformed state must not produce a proof.
func consistent(state: String) -> bool:
	if state.length()!=initial.length():
		return false
	var pending := ""
	for slot in goals:
		var index := progress(state, slot)
		if index < 0 or index > goals[slot].length():
			return false
		pending += goals[slot].substr(index)
	for i in slot_count:
		if state[i]!="-" and not SYMBOLS.contains(state[i]):
			return false
	for symbol in SYMBOLS:
		if state.count(symbol)!=pending.count(symbol):
			return false
	return true


func _transfer_reason(state: String, slot: int) -> String:
	if state[slot] == "-":
		return "empty"
	if _incoming.has(slot):
		return "wrong_way"
	if not _outgoing.has(slot):
		return "no_bridge"
	if state[_outgoing[slot]] != "-":
		return "occupied"
	return ""


func actions(state: String) -> Array[String]:
	var legal: Array[String] = []
	for source in _outgoing:
		if _transfer_reason(state, source).is_empty():
			legal.append("T%d" % source)
	for platform in platform_count:
		legal.append("R%d" % platform)
	return legal


func apply(state: String, action: String) -> Dictionary:
	var deliveries: Array[int] = []
	var result := {"ok": false, "state": state, "reason": "invalid", "deliveries": deliveries}
	if state.length() != initial.length() or action.length() < 2:
		return result
	var index := action.substr(1).to_int()
	if index < 0 or action.substr(1) != str(index):
		return result
	if action[0] == "R" and index < platform_count:
		var first := index * 4
		state = state.left(first) + state[first + 3] + state.substr(first, 3) + state.substr(first + 4)
	elif action[0] == "T" and index < slot_count:
		var reason := _transfer_reason(state, index)
		if not reason.is_empty():
			result.reason = reason
			return result
		state[_outgoing[index]] = state[index]
		state[index] = "-"
	else:
		return result
	# Delivery is part of this move. No delayed effects mutate the returned board.
	for slot in goals:
		if state[slot] != "-" and state[slot] == current(state, slot):
			deliveries.append(slot)
			state[slot] = "-"
			if not _cursor.is_empty():
				state[_cursor[slot]] = str(progress(state,slot)+1)
	result.ok = true
	result.state = state
	result.reason = ""
	return result
