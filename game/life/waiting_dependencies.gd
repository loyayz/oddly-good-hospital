extends RefCounted

# Runtime reverse dependencies only. Tasks, queues and permission facts stay
# with their existing owners; a dirty waiter is consumed in their original order.
var resources: Dictionary = {}
var waiters: Dictionary = {}
var _regions: BodyIndex = BodyIndex.new()
var _region_waiters: Dictionary = {}
# Exact floor/rectangle identities share only spatial observation, never decisions.
var _region_tokens: Dictionary = {}
var _next_region: int = 0
var _kinds: Dictionary = {}
var _pending: Dictionary = {}

func clear() -> void:
	resources.clear()
	waiters.clear()
	_regions.clear()
	_region_waiters.clear()
	_region_tokens.clear()
	_kinds.clear()
	_pending.clear()
	_next_region = 0

func remove(id: String) -> void:
	var saved: Dictionary = waiters.get(id,{})
	if saved.is_empty(): return
	for key: String in saved.resources:
		resources[key].waiters.erase(id)
		if resources[key].waiters.is_empty():
			var kind: String = str(resources[key].source.kind)
			_kinds[kind].erase(key)
			if _kinds[kind].is_empty(): _kinds.erase(kind)
			_pending.erase(key)
			resources.erase(key)
	for token: String in saved.regions:
		var shared: Dictionary = _region_waiters[token]
		shared.waiters.erase(id)
		if not shared.waiters.is_empty(): continue
		_regions.remove(token)
		_region_waiters.erase(token)
		_region_tokens[shared.floor_id].erase(shared.rect)
		if _region_tokens[shared.floor_id].is_empty(): _region_tokens.erase(shared.floor_id)
	waiters.erase(id)

func remember(id: String, observed: Dictionary, floor_id: int, bounds: Array[Rect2]) -> void:
	remove(id)
	var saved: Dictionary = {"dirty":false,"resources":[],"regions":[]}
	waiters[id] = saved
	for key: String in observed:
		var current: Dictionary = observed[key]
		if not resources.has(key):
			var source: Dictionary = current.duplicate()
			source.erase("value")
			resources[key] = {"source":source.duplicate(true),"value":current.value.duplicate(true),"waiters":{}}
			_kinds.get_or_add(str(source.kind),{})[key] = true
		elif resources[key].value!=current.value:
			mark(key)
			resources[key].value = current.value.duplicate(true)
		resources[key].waiters[id] = true
		saved.resources.append(key)
	for rect: Rect2 in bounds:
		var floor_tokens: Dictionary = _region_tokens.get_or_add(floor_id,{})
		var token: String = str(floor_tokens.get(rect,""))
		if token.is_empty():
			_next_region += 1
			token = str(_next_region)
			floor_tokens[rect] = token
			_regions.update(token,floor_id,rect)
			_region_waiters[token] = {"floor_id":floor_id,"rect":rect,"waiters":{}}
		var shared: Dictionary = _region_waiters[token].waiters
		if shared.has(id): continue
		shared[id] = true
		saved.regions.append(token)

func dirty(id: String) -> bool:
	return not waiters.has(id) or bool(waiters[id].dirty)

func mark(key: String) -> void:
	if not resources.has(key): return
	for id: String in resources[key].waiters: waiters[id].dirty = true

func invalidate(key: String) -> void:
	if resources.has(key): _pending[key] = true

func invalidate_kind(kind: String) -> void:
	if not _kinds.has(kind): return
	for key: String in _kinds[kind]: _pending[key] = true

func pending_count() -> int:
	return _pending.size()

func refresh(read: Callable) -> int:
	var changed: int = 0
	var pending: Dictionary = _pending
	_pending = {}
	for key: String in pending:
		var saved: Dictionary = resources[key]
		var value: Array = read.call(saved.source)
		if value==saved.value: continue
		saved.value = value.duplicate(true)
		mark(key)
		changed += 1
	return changed

func _mark_bounds(floor_id: int, rect: Rect2, previous: Variant = null) -> void:
	if floor_id<=0 or not _region_tokens.has(floor_id): return
	var touched: Array[String] = _regions.candidates(floor_id,rect) if previous==null else _regions.candidates_in_regions(floor_id,[previous,rect])
	for token: String in touched:
		for id: String in _region_waiters[token].waiters: waiters[id].dirty = true

func actor_changed(id: String, old_floor: int, old_rect: Rect2, floor_id: int, rect: Rect2) -> void:
	# Facing, posture and movement ownership can change without moving a rect.
	invalidate("actor:"+id)
	if old_floor==floor_id:
		if old_rect!=rect: _mark_bounds(floor_id,rect,old_rect)
		return
	_mark_bounds(old_floor,old_rect)
	_mark_bounds(floor_id,rect)

func reservation_changed(id: String, reservation: Dictionary, previous_regions: Array) -> void:
	invalidate("reservation:"+id)
	invalidate("facility:"+id)
	# Old regions come from the reservation owner's existing spatial index.
	# This observer retains neither another adaptation map nor a full poll.
	for previous: Dictionary in previous_regions:
		_mark_bounds(int(previous.floor_id),previous.rect)
	if reservation.is_empty(): return
	var floor_id: int = int(reservation.floor_id)
	for rect: Array in reservation.get("regions",[]):
		_mark_bounds(floor_id,Rect2(float(rect[0]),float(rect[1]),float(rect[2]),float(rect[3])))
