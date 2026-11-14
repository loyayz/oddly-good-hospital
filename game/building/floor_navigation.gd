class_name FloorNavigation
extends AStar2D

const SIDE: int = 96
const LIMIT: int = SIDE*SIDE
const FLOOR_BOUNDS := Rect2(0,0,SIDE,SIDE)
const NEIGHBOURS: Array[Vector2i] = [Vector2i.UP,Vector2i.LEFT,Vector2i.RIGHT,Vector2i.DOWN]
static var _mask_native_available: bool = ClassDB.class_has_method("PlatformArrivalMath","grid_first_disabled")

var geometry: RouteClearance
var _enabled: PackedByteArray = PackedByteArray()
var _edges: PackedByteArray = PackedByteArray()
var _query: RouteClearance
var _people: Callable
var _people_bounds: Rect2
var _filter_reservations: bool
var _bases: Array[FloorNavigation] = []
var _shifts: Array[Vector2i] = []
var _overlay: bool = false
var _mask_ready: bool = false
# Conservative hint: false means no field was installed for this geometry.
# Eviction may leave true; the cache still validates every positive lookup.
var has_prepared_structural_fields: bool = false

func _init(projection: RouteClearance) -> void:
	geometry = projection
	_enabled.resize(LIMIT)
	_edges.resize(LIMIT)
	_build()
	_publish_static_mask()
	neighbor_filter_enabled = true

func _publish_static_mask() -> void:
	geometry._mask_owner = weakref(self)
	geometry._mask_geometry_id = geometry.get_instance_id()
	_mask_ready = true

# The caller obtained this geometry through current-source/body validation.
# Only a complete, unchanged owner may lend its existing mask for this call.
func resident_first_disabled(geometry_id: int, first: int, last: int) -> int:
	if not _mask_ready or not _mask_native_available or geometry.get_instance_id()!=geometry_id or _enabled.size()!=LIMIT: return -2
	var result: Dictionary = ClassDB.class_call_static("PlatformArrivalMath","grid_first_disabled",_enabled,first,last)
	if not result.get("ok",false): return -2
	return int(result.get("blocked_id",-2))

func _build() -> void:
	var prepared: Dictionary = geometry.static_masks()
	if prepared.get("ready",false):
		_enabled = prepared.enabled
		_edges = prepared.edges
	else:
		# Unsupported envelopes and special coordinates are normal complete
		# fallbacks. A genuine native failure remains visible to validation.
		if prepared.has("error"): push_error("层内单格静态掩码失败："+str(prepared.get("bottleneck",prepared.error)))
		var ids: Array[int] = []
		for plot: Vector2i in geometry._plots:
			for y: int in range(plot.y*32,(plot.y+1)*32):
				for x: int in range(plot.x*32,(plot.x+1)*32): ids.append(y*SIDE+x)
		ids.sort()
		for id: int in ids:
			var cell: Vector2i = _cell(id)
			_enabled[id] = int(geometry.reason(cell).is_empty())
		for id: int in ids:
			if _enabled[id]==0: continue
			var cell: Vector2i = _cell(id)
			# Static sweeps are symmetric. Earlier IDs already inserted UP/LEFT;
			# add RIGHT/DOWN once, preserving the original neighbour order.
			for direction: int in range(2,4):
				var next: Vector2i = cell+NEIGHBOURS[direction]
				if _inside(next) and _enabled[_id(next)]!=0 and geometry.edge_reason(cell,next).is_empty():
					var other: int = _id(next)
					_edges[id] |= 1<<direction
					_edges[other] |= 1<<(3-direction)
	# A blocked origin has no edges and cannot be part of a complete route.
	# Keep its zero in the clearance mask and omit the unused engine point.
	if not _enabled.has(1): return
	var built: Dictionary = PlatformArrivalMath.floor_graph_build(self,_enabled,_enabled,_edges)
	if not built.get("ok",false):
		push_error("层内导航图批量装配失败："+str(built.get("bottleneck",built.get("error","未知原因"))))
		_populate_script()

func _populate_script() -> void:
	# Retain complete engine assembly if the bulk adapter rejects its input.
	# The adapter validates all inputs before changing an empty graph.
	reserve_space(_enabled.count(1))
	for id: int in LIMIT:
		if _enabled[id]!=0: add_point(id,Vector2(_cell(id)))
	for id: int in LIMIT:
		if _edges[id]&4: connect_points(id,id+1,true)
		if _edges[id]&8: connect_points(id,id+SIDE,true)

func refresh(projection: RouteClearance) -> void:
	has_prepared_structural_fields = false
	var regions: Array[Rect2i] = projection.dirty_regions(geometry)
	_mask_ready = false
	geometry = projection
	_repair(regions)
	_publish_static_mask()

func _repair(regions: Array[Rect2i]) -> void:
	var affected: Dictionary = {}
	for region: Rect2i in regions:
		var clipped: Rect2i = region.intersection(Rect2i(0,0,SIDE,SIDE))
		for y: int in range(clipped.position.y,clipped.end.y):
			for x: int in range(clipped.position.x,clipped.end.x):
				affected[y*SIDE+x] = true
	var touched: Dictionary = affected.duplicate()
	for id: int in affected:
		var cell: Vector2i = _cell(id)
		var available: bool = geometry.reason(cell).is_empty()
		var present: bool = has_point(id)
		_enabled[id] = int(available)
		if available and not present:
			add_point(id,Vector2(cell))
		elif present and not available:
			remove_point(id)
		for offset: Vector2i in NEIGHBOURS:
			var next: Vector2i = cell+offset
			if _inside(next) and has_point(_id(next)):
				touched[_id(next)] = true
	var ids: Array = touched.keys()
	ids.sort()
	for id: int in ids:
		_edges[id] = 0
		if _enabled[id]==0: continue
		for other: int in get_point_connections(id):
			_disconnect_edge(id,other)
		var adjacent: Array[int] = []
		for offset: Vector2i in NEIGHBOURS:
			var next: Vector2i = _cell(id)+offset
			if _inside(next) and _enabled[_id(next)]!=0:
				if geometry.edge_reason(_cell(id),next).is_empty():
					adjacent.append(_id(next))
		adjacent.sort()
		for other: int in adjacent:
			_connect_edge(id,other)

func _connect_edge(from_id: int, to_id: int) -> void:
	connect_points(from_id,to_id,false)
	var step: int = to_id-from_id
	_edges[from_id] |= 1 if step==-SIDE else 2 if step==-1 else 4 if step==1 else 8

func _disconnect_edge(from_id: int, to_id: int) -> void:
	disconnect_points(from_id,to_id,false)
	var step: int = to_id-from_id
	_edges[from_id] &= ~(1 if step==-SIDE else 2 if step==-1 else 4 if step==1 else 8)

# The graph updates this bounded edge mask at the same ownership points as
# AStar2D. A field borrows the masks once; failures never become cached no-path.
func structural_field_input(origin: Vector2i) -> Dictionary:
	return {"enabled":_enabled,"edges":_edges,"root":_id(origin) if _inside(origin) else -1}

func distance_field(query: RouteClearance, origin: Vector2i, reverse: bool = false, maximum_distance: int = -1) -> Dictionary:
	var enabled: PackedByteArray = _enabled
	if maximum_distance>=0:
		# A four-neighbour path of at most r steps cannot leave this Manhattan
		# neighbourhood. Boost still owns traversal and directed-edge handling.
		enabled = PackedByteArray()
		enabled.resize(LIMIT)
		enabled.fill(0)
		for y: int in range(maxi(0,origin.y-maximum_distance),mini(SIDE,origin.y+maximum_distance+1)):
			var reach: int = maximum_distance-absi(y-origin.y)
			for x: int in range(maxi(0,origin.x-reach),mini(SIDE,origin.x+reach+1)):
				var id: int = _id(Vector2i(x,y))
				enabled[id] = _enabled[id]
	var result: Dictionary = PlatformArrivalMath.grid_distance_field(enabled,_edges,query.reservation_mask(),{"root":_id(origin) if _inside(origin) else -1,"reverse":reverse})
	if not result.get("ok",false):
		return {"ready":false,"error":str(result.get("error","距离场计算失败"))}
	result.ready = true
	return result

# Integer translations preserve each constituent's complete footprint and edge
# sweep. Only the current search borrows bases; cache eviction does not pin them.
func _composed_node(cell: Vector2i, bases: Array[FloorNavigation], shifts: Array[Vector2i]) -> bool:
	for index: int in bases.size():
		var point: Vector2i = cell+shifts[index]
		if not _inside(point) or bases[index]._enabled[_id(point)]==0:
			return false
	return true

func _composed_edge(from: Vector2i, to: Vector2i, bases: Array[FloorNavigation], shifts: Array[Vector2i]) -> bool:
	for index: int in bases.size():
		if not bases[index].are_points_connected(_id(from+shifts[index]),_id(to+shifts[index]),false):
			return false
	return true

func find_path(start: Vector2i, goal: Vector2i, query: RouteClearance, people: Callable = Callable(), bases: Array[FloorNavigation] = [], shifts: Array[Vector2i] = [], overlay: bool = false, cost_only: bool = false, people_bounds: Rect2 = FLOOR_BOUNDS) -> Dictionary:
	if not _inside(start) or not _inside(goal):
		return {"ok":false,"status":"unreachable","reason":"目标超出96×96真实楼面"}
	var reason: String = query.reason(goal)
	if not reason.is_empty():
		return {"ok":false,"status":"unreachable","reason":reason}
	if _enabled[_id(start)]==0 or _enabled[_id(goal)]==0 or not _composed_node(start,bases,shifts):
		return {"ok":false,"status":"unreachable","reason":"真实身体无法到达目标"}
	# A nonempty walk must enter the goal on a real directed edge. The
	# same fixed contact or convoy tail can rule out every last step.
	if start!=goal and people.is_valid() and not _has_clear_entrance(start,goal,people,people_bounds):
		return {"ok":false,"status":"unreachable","reason":"真实身体无法到达目标"}
	_query = query
	_people = people
	_people_bounds = people_bounds
	_bases = bases
	_shifts = shifts
	_overlay = overlay
	_filter_reservations = query.has_reservations()
	neighbor_filter_enabled = overlay or not bases.is_empty() or people.is_valid() or _filter_reservations
	var ids: PackedInt64Array = get_id_path(_id(start),_id(goal))
	_query = null
	_people = Callable()
	_bases = []
	_shifts = []
	_overlay = false
	neighbor_filter_enabled = false
	if ids.is_empty():
		return {"ok":false,"status":"unreachable","reason":"真实身体无法到达目标"}
	var result: Dictionary = {"ok":true,"status":"complete","reason":"","walking_distance":ids.size()-1}
	# AStar2D exposes the native ID path. Cost queries retain its exact search
	# and tie order without materializing script cells or executable segments.
	if cost_only: return result
	var path: Array = []
	for index: int in range(1,ids.size()):
		var cell: Vector2i = _cell(ids[index])
		path.append([cell.x,cell.y])
	result.cells = path
	return result

func _has_clear_entrance(start: Vector2i, goal: Vector2i, people: Callable, people_bounds: Rect2) -> bool:
	if people_bounds!=FLOOR_BOUNDS:
		# A fixed contact can isolate a small room even with open edges next
		# to its goal. Exhaust its incoming component or defer to full AStar2D.
		# Ignoring reservations here only enlarges the component.
		var cells: Array[Vector2i] = [goal]
		var seen: Dictionary = {goal:true}
		var cursor: int = 0
		while cursor<cells.size():
			var cell: Vector2i = cells[cursor]
			cursor+=1
			for direction: int in NEIGHBOURS.size():
				var previous: Vector2i = cell+NEIGHBOURS[direction]
				if not _inside(previous) or seen.has(previous): continue
				var id: int = _id(previous)
				if not (_edges[id] & (1 << (3-direction))): continue
				if people_bounds.has_point(cell) and not people.call(previous,cell): continue
				if previous==start or cells.size()>=32: return true
				seen[previous]=true
				cells.append(previous)
		return false
	for offset: Vector2i in NEIGHBOURS:
		var previous: Vector2i = goal+offset
		if _inside(previous) and has_point(_id(previous)) and are_points_connected(_id(previous),_id(goal),false) and people.call(previous,goal):
			return true
	return false

func _filter_neighbor(from_id: int, to_id: int) -> bool:
	var cell: Vector2i = _cell(to_id)
	if _overlay and (not _query.reason(cell).is_empty() or not _query.edge_reason(_cell(from_id),cell).is_empty()):
		return true
	if not _bases.is_empty() and (not _composed_node(cell,_bases,_shifts) or not _composed_edge(_cell(from_id),cell,_bases,_shifts)):
		return true
	if _filter_reservations and not _query.reservation_reason(cell).is_empty(): return true
	return _people.is_valid() and _people_bounds.has_point(cell) and not bool(_people.call(_cell(from_id),cell))

func _estimate_cost(from_id: int, end_id: int) -> float:
	# Nodes are bounded 96x96 IDs. Keep the exact integer Manhattan
	# heuristic without constructing two temporary cell vectors per callback.
	return float(absi(from_id%SIDE-end_id%SIDE)+absi(from_id/SIDE-end_id/SIDE))

static func _inside(cell: Vector2i) -> bool:
	return cell.x>=0 and cell.y>=0 and cell.x<SIDE and cell.y<SIDE

static func _id(cell: Vector2i) -> int:
	return cell.y*SIDE+cell.x

static func _cell(id: int) -> Vector2i:
	return Vector2i(id%SIDE,id/SIDE)
