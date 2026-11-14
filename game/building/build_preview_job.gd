class_name BuildPreviewJob
extends RefCounted

var service: BuildService
var draft: Dictionary
var kind: String
var dependency_key: Dictionary
var _checked_revision: int = -1
var _prepared_revision: int = -1
var complete: bool = false
var result: Dictionary = {"ok":false,"ready":false,"reason":"正在分片检查当前草案"}
var units_checked: int = 0
var atomic_overruns: int = 0
var maximum_unit_usec: int = 0
var maximum_unit_phase: String = ""
var _phase: String = "shape_start"
var _cursor: int = 0
var _actual: Array = []
var _occupied: Dictionary = {}
var _seen: Dictionary = {}
var _queue: Array[Vector2i] = []
var _low: Vector2i = Vector2i(96,96)
var _high: Vector2i = Vector2i(-1,-1)
var _shape: Dictionary = {}
var _plan: Dictionary = {}
var _candidate: WorldState
var _source: WorldState
var _room_checks: Array = []
var _facility_checks: Array = []
var _public_checks: Array = []
var _actor_checks: Array = []
var _occupancy_views: Dictionary = {}
var _safety_checker: HospitalSpace
var _previous_checker: HospitalSpace
var _prepare_keys: Array = []
var _prepare_room_id: String = ""
var _prepare_room_cursor: int = 0
var _ignored_ids: Array = []

func _init(building: BuildService, world: WorldState, request: Dictionary, basis: Dictionary = {}, navigation: NavigationCache = null, previous_navigation: NavigationCache = null) -> void:
	service = building
	_safety_checker = HospitalSpace.new(service.content)
	_previous_checker = HospitalSpace.new(service.content)
	if navigation!=null: _safety_checker._navigation = navigation
	if previous_navigation!=null: _previous_checker._navigation = previous_navigation
	draft = request.duplicate(true)
	kind = str(draft.get("kind","build_room"))
	if basis.is_empty(): basis = dependency_basis(world)
	dependency_key = dependencies(world,basis)
	_checked_revision = world.safety_revision

func dependency_basis(world: WorldState) -> Dictionary:
	var id: String = str(draft.get("target_id",""))
	var original: Dictionary = world.facts.facilities.get(id,world.facts.rooms.get(id,{}))
	return {"world":world.get_instance_id(),"geometry":world.geometry_revision,"content":service.content.content_fingerprint,"busy":service._busy(world,id),"used":service._used(original),"upgrade_paid":original.get("completed_upgrade_paid_cost",0)}

func dependencies(world: WorldState, basis: Dictionary = {}) -> Dictionary:
	var values: Dictionary = dependency_basis(world) if basis.is_empty() else basis.duplicate()
	if not _plan.is_empty() and _plan.get("ok",false):
		values.solvent = HospitalLedger.balance(world)+int(_plan.refund)-int(_plan.price)>=0
	elif not _plan.is_empty():
		values.retry_cash = HospitalLedger.balance(world)
	return values

func refresh_safety(world: WorldState) -> void:
	_checked_revision = world.safety_revision
	if _candidate==null: return
	# Keep the completed shape and layout proof; current bodies, reservations,
	# goals and balances are checked again without collecting a second world.
	_candidate.facts.sim_tick = world.sim_tick
	_candidate.facts.world_revision = world.revision
	complete = false
	result = {"ok":false,"ready":false,"reason":"正在检查当前安全边界"}
	_room_checks.clear()
	_facility_checks.clear()
	_public_checks.clear()
	_actor_checks.clear()
	_occupancy_views.clear()
	_ignored_ids.clear()
	_cursor = 0
	_phase = "prepare_changes"

func inherit_completed_shape(previous: BuildPreviewJob) -> void:
	# Only completed, pure shape proofs transfer on a dependency restart.
	# The new job still rereads research, money, occupancy and full safety.
	if kind!="build_room" or draft!=previous.draft or not previous._shape.get("ok",false): return
	if service._room_type(str(draft.room_type_id)).is_empty(): return
	_shape = previous._shape
	_phase = "prepare"

func advance(world: WorldState, budget_usec: int, maximum_units: int = 0) -> void:
	var start: int = Time.get_ticks_usec()
	var count: int = 0
	while not complete and (maximum_units<=0 or count<maximum_units) and (count==0 or Time.get_ticks_usec()-start<budget_usec):
		var unit_start: int = Time.get_ticks_usec()
		var phase: String = _phase
		_step(world)
		var elapsed: int = Time.get_ticks_usec()-unit_start
		if elapsed>maximum_unit_usec:
			maximum_unit_usec=elapsed
			maximum_unit_phase=phase
		if elapsed>budget_usec:
			atomic_overruns += 1
		count += 1
		units_checked += 1
	if not complete:
		result = {"ok":false,"ready":false,"reason":"正在分片检查当前草案","phase":_phase,"units_checked":units_checked}

func _step(world: WorldState) -> void:
	match _phase:
		"shape_start":
			if kind!="build_room":
				_phase = "prepare"
				return
			var error: String = service._payload_error(draft)
			if not error.is_empty():
				_fail(error)
				return
			if not draft.get("room_type_id") is String:
				_fail("房间用途必须明确填写")
				return
			var definition: Dictionary = service._room_type(str(draft.room_type_id))
			if definition.is_empty():
				_fail("未知房型")
				return
			if draft.has("cells"):
				if not draft.cells is Array or draft.cells.is_empty() or draft.cells.size()>9216:
					_fail("房间需要1至9216个实际内格")
					return
			else:
				if not BuildGeometry.point(draft.get("origin")) or not BuildGeometry.point(draft.get("size"),true) or int(draft.size[0])>96 or int(draft.size[1])>96:
					_fail("房间原点或尺寸无效")
					return
				_low = Vector2i(int(draft.origin[0]),int(draft.origin[1]))
				_high = _low+Vector2i(int(draft.size[0]),int(draft.size[1]))-Vector2i.ONE
				if _low.x<0 or _low.y<0 or _high.x>=96 or _high.y>=96:
					_fail("房间内格超出本层96×96范围")
					return
				# An integer origin/positive size already proves every generated
				# row is unique, connected and hole-free. Materialize in bounded
				# rows without per-cell hashing or a second flood of the same box.
				_phase = "collect_rectangle"
				return
			_phase = "collect"
		"collect_rectangle":
			if _cursor>=int(draft.size[1]):
				_finish_rectangle()
				return
			for x: int in range(_low.x,_high.x+1):
				_actual.append([x,_low.y+_cursor])
			_cursor += 1
		"collect":
			var total: int = draft.cells.size() if draft.has("cells") else int(draft.size[0])*int(draft.size[1])
			if _cursor>=total:
				# Collection already proved unique in-bounds cells. Filling the
				# bounding rectangle proves continuity and the absence of holes.
				var dimensions: Vector2i = _high-_low+Vector2i.ONE
				if _actual.size()==dimensions.x*dimensions.y:
					_actual.sort_custom(func(a: Array,b: Array) -> bool: return a[1]<b[1] or (a[1]==b[1] and a[0]<b[0]))
					_finish_rectangle()
					return
				_queue = [Vector2i(int(_actual[0][0]),int(_actual[0][1]))]
				_seen[_queue[0]] = true
				_cursor = 0
				_phase = "connected"
				return
			var cell: Variant = draft.cells[_cursor] if draft.has("cells") else [int(draft.origin[0])+_cursor%int(draft.size[0]),int(draft.origin[1])+_cursor/int(draft.size[0])]
			_cursor += 1
			if not BuildGeometry.point(cell) or int(cell[0])<0 or int(cell[0])>=96 or int(cell[1])<0 or int(cell[1])>=96:
				_fail("房间内格超出本层96×96范围")
				return
			var position: Vector2i = Vector2i(int(cell[0]),int(cell[1]))
			if _occupied.has(position):
				_fail("房间内格重复")
				return
			_actual.append([position.x,position.y])
			_occupied[position] = true
			_low = _low.min(position)
			_high = _high.max(position)
		"connected":
			if _cursor>=_queue.size():
				if _seen.size()!=_actual.size():
					_fail("房间内格必须四邻连续")
					return
				_seen = {_low-Vector2i.ONE:true}
				_queue = [_low-Vector2i.ONE]
				_cursor = 0
				_phase = "outside"
				return
			_flood_unit(true,_low,_high)
		"outside":
			if _cursor>=_queue.size():
				_cursor = 0
				_phase = "holes"
				return
			_flood_unit(false,_low-Vector2i.ONE,_high+Vector2i.ONE)
		"holes":
			var width: int = _high.x-_low.x+1
			if _cursor>=width*(_high.y-_low.y+1):
				_actual.sort_custom(func(a: Array,b: Array) -> bool: return a[1]<b[1] or (a[1]==b[1] and a[0]<b[0]))
				_shape = {"ok":true,"cells":_actual,"origin":[_low.x,_low.y],"size":[width,_high.y-_low.y+1],"wall_edges":BuildGeometry.walls(_occupied)}
				_phase = "prepare"
				return
			var point: Vector2i = Vector2i(_low.x+_cursor%width,_low.y+_cursor/width)
			_cursor += 1
			if not _occupied.has(point) and not _seen.has(point):
				_fail("房间不能包含内部孔洞")
		"prepare":
			_prepared_revision = world.revision
			_plan = service.prepare_preview(world,kind,draft,_shape)
			if not _plan.ok:
				_finish(_plan,world)
				return
			_candidate = _plan.candidate
			# Occupancy and previous-layout safety are read-only. The next slice
			# revalidates all dependencies before reading this original source;
			# only the candidate owns edited layout, never a second deep copy.
			_source = world
			dependency_key = dependencies(world)
			_cursor = 0
			_phase = "prepare_changes"
		"prepare_changes":
			if _cursor>=_plan.changed_ids.size():
				_prepare_keys=_candidate.facts.rooms.keys()
				_cursor=0
				_phase="prepare_public"
				return
			var id: String=str(_plan.changed_ids[_cursor])
			_cursor+=1
			if _candidate.facts.facilities.has(id):
				_ignored_ids.append(id)
				_facility_checks.append(id)
			if _candidate.facts.rooms.has(id) and kind in ["build_room","build_move","build_rotate","build_resize"]:
				_prepare_room_id=id
				_prepare_room_cursor=0
				_phase="prepare_room"
		"prepare_room":
			var room: Dictionary=_candidate.facts.rooms[_prepare_room_id]
			var rectangle: bool=not room.has("cells") or room.cells.size()==int(room.size[0])*int(room.size[1])
			var total: int=int(room.size[1]) if rectangle else room.cells.size()
			if _prepare_room_cursor>=total:
				_phase="prepare_changes"
				return
			var rect: Rect2
			if rectangle: rect=Rect2(float(room.origin[0]),int(room.origin[1])+_prepare_room_cursor,float(room.size[0]),1)
			else:
				var cell: Array=room.cells[_prepare_room_cursor]
				rect=Rect2(float(cell[0]),float(cell[1]),1,1)
			_room_checks.append({"room_id":_prepare_room_id,"floor_id":int(room.floor_id),"rect":rect,"ignored":_ignored_ids})
			_prepare_room_cursor+=1
		"prepare_public":
			if _cursor>=_prepare_keys.size():
				_prepare_keys=_candidate.facts.actors.keys()
				_cursor=0
				_phase="prepare_actors"
				return
			var room: Dictionary=_candidate.facts.rooms[_prepare_keys[_cursor]]
			_cursor+=1
			if int(room.floor_id) in _plan.floors and room.has("cells"): _public_checks.append(room.id)
		"prepare_actors":
			if _cursor>=_prepare_keys.size():
				_prepare_keys=[]
				_cursor=0
				_phase="room_occupancy"
				return
			var actor: Dictionary=_candidate.facts.actors[_prepare_keys[_cursor]]
			_cursor+=1
			if actor.location.kind=="floor" and int(actor.location.floor_id) in _plan.floors: _actor_checks.append(actor.id)
		"room_occupancy":
			if _cursor>=_room_checks.size():
				_cursor = 0
				_phase = "facility_occupancy"
				return
			var check: Dictionary = _room_checks[_cursor]
			_cursor += 1
			if not _occupancy_views.has(check.floor_id):
				_occupancy_views[check.floor_id] = BuildGeometry.occupancy_view(_source,service.space,check.floor_id,check.ignored)
			var collision: Dictionary = BuildGeometry.occupied_view_error(_occupancy_views[check.floor_id],check.floor_id,[check.rect])
			if not collision.ok:
				_finish(collision,world)
				return
			for other: Dictionary in _candidate.facts.rooms.values():
				if other.id!=check.room_id and int(other.floor_id)==int(check.floor_id) and BuildGeometry.intersects_room(check.rect,other):
					_fail("房间内格与实际房间重叠")
					return
		"facility_occupancy":
			if _cursor>=_facility_checks.size():
				_cursor = 0
				_phase = "public_access"
				return
			var id: String = _facility_checks[_cursor]
			_cursor += 1
			var positioned: Dictionary = service._facility_position(_candidate,_candidate.facts.facilities[id],[id])
			if not positioned.ok:
				_finish(positioned,world)
		"public_access":
			if _cursor>=_public_checks.size():
				_cursor = 0
				_phase = "floor_access"
				return
			var id: String = _public_checks[_cursor]
			_cursor += 1
			var reason: String = service._public_door(_candidate,_candidate.facts.rooms[id],_safety_checker)
			if not reason.is_empty():
				_fail(reason)
		"floor_access":
			if _cursor>=_plan.floors.size():
				_cursor=0
				_phase="actor_safety"
				return
			var floor_id: int=int(_plan.floors[_cursor])
			_cursor+=1
			var door_error: String=service.door_connections_error(_candidate,floor_id)
			if not door_error.is_empty():
				_fail(door_error)
		"actor_safety":
			if _cursor>=_actor_checks.size():
				_finish(_plan,world)
				return
			var id: String = _actor_checks[_cursor]
			_cursor += 1
			var safety: Dictionary = service.actor_safety(_source,_candidate,_candidate.facts.actors[id],_safety_checker,_previous_checker)
			if not safety.ok:
				_finish(safety,world)

func _finish_rectangle() -> void:
	var dimensions: Array = [_high.x-_low.x+1,_high.y-_low.y+1]
	_shape = {"ok":true,"cells":_actual,"origin":[_low.x,_low.y],"size":dimensions,"wall_edges":BuildGeometry.room_walls({"origin":[_low.x,_low.y],"size":dimensions})}
	_phase = "prepare"

func _flood_unit(filled: bool, low: Vector2i, high: Vector2i) -> void:
	var current: Vector2i = _queue[_cursor]
	_cursor += 1
	for direction: Vector2i in BuildGeometry.DIRECTIONS:
		var next: Vector2i = current+direction
		if next.x<low.x or next.x>high.x or next.y<low.y or next.y>high.y or _seen.has(next) or _occupied.has(next)!=filled:
			continue
		_seen[next] = true
		_queue.append(next)

func _finish(value: Dictionary, world: WorldState) -> void:
	# A sliced visual proof may span steps; only a plan made entirely at the
	# current immutable boundary can transfer its owned facts to a command.
	if _prepared_revision==world.revision: world.remember_layout_plan(kind,draft,value)
	result = value.duplicate()
	result.erase("candidate")
	result.ready = bool(result.ok)
	if result.ok:
		result.world_revision = world.revision
		result.balance_after = HospitalLedger.balance(world)-int(result.price)+int(result.refund)
		result.quote = {"kind":kind,"price":result.price,"refund":result.refund,"targets":service._target_basis(world,kind,draft)}
		result.draft = draft.duplicate(true)
	complete = true

func _fail(reason: String) -> void:
	result = BuildGeometry.failure(reason)
	result.ready = false
	complete = true
