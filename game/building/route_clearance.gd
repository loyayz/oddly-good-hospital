class_name RouteClearance
extends RefCounted

# Actual rectangle measurements favour the native bridge from five origins.
# Smaller rectangles retain complete script checks, including all candidates.
const MIN_RESIDENT_MASK_ORIGINS: int = 5

# Immutable geometry for one floor and traversal envelope. Reservations are query-local.
var _size: int
var source: Dictionary
var floor_geometry: FloorStaticGeometry
var _plots: Dictionary = {}
var _blocked: Dictionary = {}
var _doors: Array[Dictionary] = []
var _facilities: Array[Dictionary] = []
var _connectors: Array[Dictionary] = []
var _reservations: Array[Dictionary] = []
var _members: Array[Dictionary] = []
var _walls: Array[Dictionary] = []
var _dependencies: Dictionary = {}
var _plain: bool = false
var _indexed_static: bool = false
var _facility_cells: Dictionary = {}
var _connector_cells: Dictionary = {}
var _open_door_cells: Dictionary = {}
var _closed_door_cells: Dictionary = {}
var _horizontal_walls: Dictionary = {}
var _vertical_walls: Dictionary = {}
var _mask_owner: WeakRef
var _mask_geometry_id: int = 0
var _departing_support: String = ""

# Only these original reservation exceptions change query-level clearance.
# Sorted facility identities preserve sharing between equally authorized actors.
static func reservation_exemptions(world: WorldState, actor_id: String, floor_id: int = 0, space: HospitalSpace = null) -> Array:
	var result: Array = []
	var ids: Array = world.ids("adaptations") if space==null or floor_id==0 else space.facility_reservation_ids(world,floor_id).duplicate()
	if space!=null and floor_id!=0: ids.sort()
	for id: String in ids:
		var reservation: Dictionary = world.facts.adaptations[id]
		if reservation.kind=="facility" and (floor_id==0 or int(reservation.floor_id)==floor_id) and reservation_allows(reservation,actor_id):
			result.append(id)
	return result

static func reservation_allows(reservation: Dictionary, actor_id: String, members: Array = []) -> bool:
	return actor_id==reservation.actor_id or actor_id in reservation.staff_ids or reservation.actor_id in members

# A nursing bed keeps its complete use/placement claim. Only its real bed
# rectangle blocks a passer-by; empty bedside roles are not physical walls.
static func is_soft_bed(world: WorldState, reservation: Dictionary) -> bool:
	return reservation.get("kind","")=="facility" and world.facts.facilities.get(reservation.get("facility_id",""),{}).get("definition_id","")=="core:EQ05"

static func passage_regions(world: WorldState, reservation: Dictionary) -> Array:
	return reservation.regions.slice(0,1) if is_soft_bed(world,reservation) else reservation.regions

# Query-local snapshot only. Permission filtering and source order are shared
# by full route clearance and lightweight public waiting-point checks.
static func capture_reservation_regions(world: WorldState, actor_id: String, floor_id: int, members: Array = [], space: HospitalSpace = null) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var ids: Array = world.facts.adaptations.keys() if space==null else space.facility_reservation_ids(world,floor_id)
	for id: String in ids:
		var reservation: Dictionary = world.facts.adaptations[id]
		if reservation.kind=="facility" and int(reservation.floor_id)==floor_id and not reservation_allows(reservation,actor_id,members):
			var regions: Array[Rect2] = []
			for area: Array in passage_regions(world,reservation):
				regions.append(Rect2(float(area[0]),float(area[1]),float(area[2]),float(area[3])))
			result.append({"regions":regions,"id":reservation.facility_id})
	return result

func _init(space: HospitalSpace, world: WorldState, actor: Dictionary, floor_id: int, members: Array = [], offsets: Dictionary = {}, include_reservations: bool = true, floor_source: Dictionary = {}, static_geometry: RouteClearance = null, member_geometries: Dictionary = {}) -> void:
	_indexed_static = not include_reservations
	var width: float = space.passage_width(actor)
	_size = ceili(width/HospitalSpace.CELL_METERS)
	source = capture_source(space,world,floor_id) if floor_source.is_empty() else floor_source
	for member_id: String in members:
		if member_id!=actor.id:
			var offset: Array = offsets[member_id]
			# Borrow only this member's body-specific geometry. Reservation
			# exceptions are still rebuilt for its actual identity below.
			var member_geometry: RouteClearance = member_geometries.get(member_id)
			_members.append({"query":RouteClearance.new(space,world,world.facts.actors[member_id],floor_id,[],{},include_reservations,source,member_geometry),"offset":Vector2(float(offset[0]),float(offset[1]))})
	if static_geometry==null:
		var passage_cells: int = ceili((width+float(space.content.balance.door_safety_margin_m))/HospitalSpace.CELL_METERS)
		_build_static(space,world,floor_id,passage_cells)
	else:
		# The graph owns immutable geometry for this complete body envelope.
		# Only reservations depend on the current actor's identity.
		floor_geometry = static_geometry.floor_geometry
		_indexed_static = static_geometry._indexed_static
		for field: String in ["_plots","_blocked","_doors","_facilities","_connectors","_walls","_dependencies","_facility_cells","_connector_cells","_open_door_cells","_closed_door_cells","_horizontal_walls","_vertical_walls","_mask_owner","_mask_geometry_id"]:
			set(field,static_geometry.get(field))
		if _size!=static_geometry._size:
			_mask_owner = null
			_mask_geometry_id = 0
	if include_reservations:
		_reservations = capture_reservation_regions(world,actor.id,floor_id,members,space)
	_plain = _plain_geometry()

func _build_static(space: HospitalSpace, world: WorldState, floor_id: int, passage_cells: int) -> void:
	var base: FloorStaticGeometry = space._navigation.floor_geometry(space,world,floor_id,source)
	floor_geometry = base
	for field: String in ["_plots","_blocked","_facilities","_connectors","_walls","_facility_cells","_connector_cells","_horizontal_walls","_vertical_walls"]:
		set(field,base.get(field))
	# The wall opening follows the build geometry and the planar envelope.
	# Live door adaptation, appearance and occupancy belong to actual passage.
	_dependencies = base._dependencies.duplicate()
	for item: Dictionary in base.doors:
		var door: Dictionary = item.door
		var span: int = maxi(int(door.span),passage_cells)
		var opening: Rect2 = space._door_rect(door,span)
		var reason: String = base.opening_reason(floor_id,door,opening,_size)
		var record: Dictionary = {"original":item.original,"opening":opening if reason.is_empty() else Rect2(),"ok":reason.is_empty(),"span":span if reason.is_empty() else 0,"reason":reason,"room_id":door.room_id,"axis":door.axis}
		_doors.append(record)
		if _indexed_static:
			if record.ok: _index_rectangle(record.opening,_open_door_cells,true)
			else: _index_rectangle(record.original,_closed_door_cells,record.reason)
		_dependencies["door:"+str(door.id)] = {"rect":Rect2i(record.original.merge(record.opening)),"value":record}

# Scalars only: never expose a writable reference to shared graph records.
# The caller must first acquire this geometry through current-source validation.
# Exact metre dimensions and reservation permission are deliberately absent.
func door_static_fit(door_id: String) -> Dictionary:
	var dependency: Dictionary=_dependencies.get("door:"+door_id,{})
	if dependency.is_empty():return {}
	var record: Dictionary=dependency.value
	if not record.ok:return {"ok":false,"reason":str(record.reason)}
	return {"ok":true,"span":int(record.span)}

func _plain_geometry() -> bool:
	return _members.is_empty() and _blocked.is_empty() and _doors.is_empty() and _facilities.is_empty() and _connectors.is_empty() and _reservations.is_empty() and _walls.is_empty()

func _index_rectangle(rect: Rect2, cells: Dictionary, value: Variant) -> void:
	for y: int in range(maxi(0,ceili(rect.position.y)),mini(FloorNavigation.SIDE,ceili(rect.end.y))):
		for x: int in range(maxi(0,ceili(rect.position.x)),mini(FloorNavigation.SIDE,ceili(rect.end.x))):
			var cell: Vector2i = Vector2i(x,y)
			if not cells.has(cell): cells[cell] = value

func static_masks() -> Dictionary:
	if _size==1: return unit_static_masks()
	if not _indexed_static or _size<1 or not _members.is_empty() or not _reservations.is_empty(): return {"ready":false}
	return preload("res://game/building/large_static_masks.gd").build(self)

func unit_static_masks() -> Dictionary:
	# Only the unit integer static graph can reuse masks assembled from these
	# already resolved business facts. Actual reasons and all other envelopes
	# keep the full predicates, including groups and query-level reservations.
	if not _indexed_static or _size!=1 or not _members.is_empty() or not _reservations.is_empty(): return {"ready":false}
	return PlatformArrivalMath.unit_static_masks({"source":source,"doors":_doors})

func reason(origin: Vector2i) -> String:
	for member: Dictionary in _members:
		var result: String = member.query.position_reason(Vector2(origin)+member.offset)
		if not result.is_empty():
			return result
	if _plain:
		for x: int in range(floori(float(origin.x)/32.0),floori(float(origin.x+_size-1)/32.0)+1):
			for y: int in range(floori(float(origin.y)/32.0),floori(float(origin.y+_size-1)/32.0)+1):
				if not _plots.has(Vector2i(x,y)):
					return "身体超出已取得地块"
		return ""
	for x: int in range(origin.x,origin.x+_size):
		for y: int in range(origin.y,origin.y+_size):
			var cell: Vector2i = Vector2i(x,y)
			var point: Vector2 = Vector2(cell)
			if not _plots.has(Vector2i(floori(float(x)/32.0),floori(float(y)/32.0))):
				return "身体超出已取得地块"
			if _blocked.has(cell):
				var opening: bool = _open_door_cells.has(cell) if _indexed_static else false
				if not _indexed_static:
					for door: Dictionary in _doors:
						if door.ok and door.opening.has_point(point):
							opening = true
							break
				if not opening:
					return "通路不足%d格" % _size
			if _indexed_static:
				if _closed_door_cells.has(cell): return str(_closed_door_cells[cell])
				if _facility_cells.has(cell):
					var facility_id: String = _facility_cells[cell]
					if facility_id!=_departing_support: return "设备真实占地受阻："+facility_id
					# The normal cell index stores the first blocker. Other fixtures
					# can still block this cell when leaving the owned support.
					var index: BodyIndex = floor_geometry.facility_index
					var blockers: Array[String] = index.candidates(index.record(facility_id).floor_id,Rect2(point,Vector2.ONE),[facility_id])
					if not blockers.is_empty(): return "设备真实占地受阻："+blockers[0]
				if _connector_cells.has(cell): return "竖向结构真实占地受阻："+str(_connector_cells[cell])
			else:
				for door: Dictionary in _doors:
					if door.original.has_point(point) and not door.ok:
						return door.reason
				for facility: Dictionary in _facilities:
					if facility.rect.has_point(cell):
						return "设备真实占地受阻："+str(facility.id)
				for connector: Dictionary in _connectors:
					if connector.rect.has_point(cell):
						return "竖向结构真实占地受阻："+str(connector.id)
			for reservation: Dictionary in _reservations:
				for region: Rect2 in reservation.regions:
					if region.has_point(point):
						return "真实展开与岗位预约阻挡："+str(reservation.id)
	# An integer unit rectangle contains no indexed integer wall line. Body,
	# ceiling, floor, fixture, reservation and member checks already ran above.
	if _indexed_static and _size==1: return ""
	return _wall_reason(Rect2(Vector2(origin),Vector2.ONE*_size))

func support_exit_reason(space: HospitalSpace, world: WorldState, actor: Dictionary, floor_id: int, from: Vector2, to: Vector2) -> String:
	var departure := RouteClearance.new(space,world,actor,floor_id,[],{},false,source,self)
	departure._departing_support = str(actor.get("support_facility_id",""))
	var facing: float = atan2(to.x-from.x,to.y-from.y) if from!=to else float(actor.facing)
	return departure.rectangle_reason(space._actor_rect(actor,from).merge(space._actor_rect(actor,from,facing)).merge(space._actor_rect(actor,to,facing)))

func edge_reason(from: Vector2i, to: Vector2i) -> String:
	for member: Dictionary in _members:
		var reason: String = member.query.sweep_reason(Vector2(from)+member.offset,Vector2(to)+member.offset)
		if not reason.is_empty():
			return reason
	# A unit body's adjacent grid step crosses exactly one wall direction/line.
	# Select that original bucket before allocating a sweep rectangle. Larger
	# bodies and nonadjacent edges retain the complete rectangle calculation.
	if _indexed_static and _size==1:
		var walls: Array
		if from.x==to.x and absi(from.y-to.y)==1:
			walls = _horizontal_walls.get(maxi(from.y,to.y),[])
		elif from.y==to.y and absi(from.x-to.x)==1:
			walls = _vertical_walls.get(maxi(from.x,to.x),[])
		else:
			return _wall_reason(Rect2(Vector2(from),Vector2.ONE).merge(Rect2(Vector2(to),Vector2.ONE)))
		if walls.is_empty(): return ""
		var rect: Rect2 = Rect2(Vector2(from.min(to)),Vector2(1,2) if from.x==to.x else Vector2(2,1))
		return _walls_reason(rect,walls)
	return _wall_reason(Rect2(Vector2(from),Vector2.ONE*_size).merge(Rect2(Vector2(to),Vector2.ONE*_size)))

func position_reason(origin: Vector2) -> String:
	for y: int in range(floori(origin.y),ceili(origin.y)+1):
		for x: int in range(floori(origin.x),ceili(origin.x)+1):
			var result: String = reason(Vector2i(x,y))
			if not result.is_empty():
				return result
	return ""

# A caller-proven continuous body/rotation sweep, not a smaller route proxy.
# Used by local door crossings; all floor/structure/claim
# rules remain identical, while geometry is the actual conservative rectangle.
func rectangle_reason(rect: Rect2) -> String:
	# The integer footprint map covers the bounded floor. Its absence proves
	# a miss; a possible hit still uses the original exact rectangles in order.
	var check_facilities: bool = not rect.has_area() or rect.position.x<0 or rect.position.y<0 or rect.end.x>FloorNavigation.SIDE or rect.end.y>FloorNavigation.SIDE
	for x: int in range(floori(rect.position.x),ceili(rect.end.x)):
		for y: int in range(floori(rect.position.y),ceili(rect.end.y)):
			var cell: Vector2i=Vector2i(x,y)
			if _facility_cells.has(cell): check_facilities = true
			if not _plots.has(Vector2i(floori(float(x)/32.0),floori(float(y)/32.0))): return "身体超出已取得地块"
			if _blocked.has(cell):
				var open: bool=false
				for door: Dictionary in _doors:
					if door.ok and door.opening.has_point(Vector2(cell)): open=true;break
				if not open: return "实际扫掠被结构占格阻挡"
	if check_facilities:
		for facility: Dictionary in _facilities:
			if facility.id!=_departing_support and rect.intersects(facility.rect,false): return "设备真实占地受阻："+str(facility.id)
	for connector: Dictionary in _connectors:
		if rect.intersects(connector.rect,false): return "竖向结构真实占地受阻："+str(connector.id)
	for door: Dictionary in _doors:
		if not door.ok and rect.intersects(door.original,false): return door.reason
	for reservation: Dictionary in _reservations:
		for region: Rect2 in reservation.regions:
			if rect.intersects(region,false): return "真实展开与岗位预约阻挡："+str(reservation.id)
	return _wall_reason(rect)

func sweep_reason(from: Vector2, to: Vector2) -> String:
	if _plain:
		var low: Vector2i = Vector2i(floori(minf(from.x,to.x)/32.0),floori(minf(from.y,to.y)/32.0))
		var high: Vector2i = Vector2i(floori(float(ceili(maxf(from.x,to.x))+_size-1)/32.0),floori(float(ceili(maxf(from.y,to.y))+_size-1)/32.0))
		for x: int in range(low.x,high.x+1):
			for y: int in range(low.y,high.y+1):
				if not _plots.has(Vector2i(x,y)):
					return "身体超出已取得地块"
		return ""
	var x0: int = floori(minf(from.x,to.x))
	var y0: int = floori(minf(from.y,to.y))
	var x1: int = ceili(maxf(from.x,to.x))
	var y1: int = ceili(maxf(from.y,to.y))
	var blocked: int = -2
	if (x1-x0+1)*(y1-y0+1)>=MIN_RESIDENT_MASK_ORIGINS and x0>=0 and y0>=0 and x1<FloorNavigation.SIDE and y1<FloorNavigation.SIDE:
		blocked = _resident_first_disabled(Vector2i(x0,y0),Vector2i(x1,y1))
	if blocked>=0:
		var result: String = reason(FloorNavigation._cell(blocked))
		if not result.is_empty(): return result
	if blocked!=-1:
		for y: int in range(y0,y1+1):
			for x: int in range(x0,x1+1):
				var result: String = reason(Vector2i(x,y))
				if not result.is_empty():
					return result
	for member: Dictionary in _members:
		var result: String = member.query.sweep_reason(from+member.offset,to+member.offset)
		if not result.is_empty():
			return result
	return _wall_reason(Rect2(from,Vector2.ONE*_size).merge(Rect2(to,Vector2.ONE*_size)))

# This is an origin rectangle, not the physical body rectangle. The existing
# graph already accounts for the complete integer body at every origin.
func _resident_first_disabled(low: Vector2i, high: Vector2i) -> int:
	if _mask_owner==null or not _indexed_static or _plain or not _members.is_empty() or not _reservations.is_empty() or low.x<0 or low.y<0 or high.x>=FloorNavigation.SIDE or high.y>=FloorNavigation.SIDE or low.x>high.x or low.y>high.y: return -2
	if (high.x-low.x+1)*(high.y-low.y+1)<MIN_RESIDENT_MASK_ORIGINS: return -2
	var owner: FloorNavigation = _mask_owner.get_ref() as FloorNavigation
	if owner==null: return -2
	return owner.resident_first_disabled(_mask_geometry_id,low.y*FloorNavigation.SIDE+low.x,high.y*FloorNavigation.SIDE+high.x)

func reservation_reason(origin: Vector2i) -> String:
	return _reservation_at(Vector2(origin))

func has_reservations() -> bool:
	if not _reservations.is_empty():
		return true
	for member: Dictionary in _members:
		if member.query.has_reservations():
			return true
	return false

# A distance field visits thousands of integer origins. Resolve the already
# authorized reservation rectangles once, retaining exact strict intersections.
# Group members constructed by _init have their own single-body queries.
func reservation_mask() -> PackedByteArray:
	var mask: PackedByteArray = PackedByteArray()
	if not has_reservations(): return mask
	mask.resize(FloorNavigation.LIMIT)
	mask.fill(0)
	mask = _mark_reservation_mask(mask,Vector2.ZERO)
	for member: Dictionary in _members:
		mask = member.query._mark_reservation_mask(mask,member.offset)
	return mask

func _mark_reservation_mask(mask: PackedByteArray, offset: Vector2) -> PackedByteArray:
	if _reservations.is_empty(): return mask
	# Candidate origins are clamped to the fixed grid; reuse scalar row IDs
	# and the identical body size without changing the exact Rect2 predicate.
	var body_size: Vector2 = Vector2.ONE*_size
	for reservation: Dictionary in _reservations:
		for region: Rect2 in reservation.regions:
			# Pad the candidate bounds, then use the original Rect2 predicate.
			# This also preserves float rounding at fractional member offsets.
			var low: Vector2i = Vector2i(maxi(0,floori(region.position.x-offset.x-_size)-1),maxi(0,floori(region.position.y-offset.y-_size)-1))
			var high: Vector2i = Vector2i(mini(FloorNavigation.SIDE,ceili(region.end.x-offset.x)+1),mini(FloorNavigation.SIDE,ceili(region.end.y-offset.y)+1))
			for y: int in range(low.y,high.y):
				var row: int = y*FloorNavigation.SIDE
				for x: int in range(low.x,high.x):
					var id: int = row+x
					if mask[id]==0 and Rect2(Vector2(x,y)+offset,body_size).intersects(region,false): mask[id] = 1
	return mask

func _reservation_at(origin: Vector2) -> String:
	for member: Dictionary in _members:
		var reason: String = member.query._reservation_at(origin+member.offset)
		if not reason.is_empty():
			return reason
	return reservation_regions_reason(origin,_size,_reservations)

static func reservation_regions_reason(origin: Vector2, size: int, reservations: Array[Dictionary]) -> String:
	var footprint: Rect2 = Rect2(origin,Vector2.ONE*size)
	for reservation: Dictionary in reservations:
		for rect: Rect2 in reservation.regions:
			if footprint.intersects(rect,false):
				return "真实展开与岗位预约阻挡："+str(reservation.id)
	return ""

func _wall_reason(rect: Rect2) -> String:
	if not _indexed_static: return _walls_reason(rect,_walls)
	# The static geometry already owns ordered wall buckets. Borrow them in the
	# same horizontal-then-vertical order instead of copying a temporary Array at
	# every node/edge. Integer one-cell rectangles naturally visit no wall line.
	for line: int in range(floori(rect.position.y)+1,ceili(rect.end.y)):
		if not _horizontal_walls.has(line): continue
		var reason: String = _walls_reason(rect,_horizontal_walls[line])
		if not reason.is_empty(): return reason
	for line: int in range(floori(rect.position.x)+1,ceili(rect.end.x)):
		if not _vertical_walls.has(line): continue
		var reason: String = _walls_reason(rect,_vertical_walls[line])
		if not reason.is_empty(): return reason
	return ""

func _walls_reason(rect: Rect2, walls: Array) -> String:
	for wall: Dictionary in walls:
		var low: float = maxf(rect.position.x if wall.axis=="x" else rect.position.y,float(wall.low))
		var high: float = minf(rect.end.x if wall.axis=="x" else rect.end.y,float(wall.high))
		var before: float = rect.position.y if wall.axis=="x" else rect.position.x
		var after: float = rect.end.y if wall.axis=="x" else rect.end.x
		if low>=high or before>=float(wall.line) or after<=float(wall.line):
			continue
		var opening: bool = false
		for door: Dictionary in _doors:
			if door.axis!=wall.axis or not door.ok:
				continue
			var line: float = door.opening.position.y if wall.axis=="x" else door.opening.position.x
			var a: float = door.opening.position.x if wall.axis=="x" else door.opening.position.y
			var b: float = door.opening.end.x if wall.axis=="x" else door.opening.end.y
			if line==float(wall.line) and a<=low and b>=high:
				opening = true
				break
		if not opening:
			return "房间墙边阻挡真实身体"
	return ""

func dirty_regions(previous: RouteClearance) -> Array[Rect2i]:
	var result: Array[Rect2i] = []
	var reach: int = maxi(_size,previous._size)+1
	for member: Dictionary in _members:
		reach = maxi(reach,member.query._size+ceili(absf(member.offset.x)+absf(member.offset.y))+1)
	var keys: Dictionary = previous._dependencies.duplicate()
	keys.merge(_dependencies,true)
	for key: String in keys:
		var old: Dictionary = previous._dependencies.get(key,{})
		var current: Dictionary = _dependencies.get(key,{})
		if old==current:
			continue
		if not old.is_empty():
			result.append((old.rect as Rect2i).grow(reach))
		if not current.is_empty():
			result.append((current.rect as Rect2i).grow(reach))
	for index: int in mini(_members.size(),previous._members.size()):
		for region: Rect2i in _members[index].query.dirty_regions(previous._members[index].query):
			var offset: Vector2 = _members[index].offset
			result.append(Rect2i(region.position-Vector2i(ceili(offset.x),ceili(offset.y)),region.size).grow(1))
	return result

static func capture_source(space: HospitalSpace, world: WorldState, floor_id: int) -> Dictionary:
	return _source_projection(space,world,floor_id).duplicate(true)

# Synchronous validation only: borrowed fact arrays must never be stored or sealed.
static func _source_projection(space: HospitalSpace, world: WorldState, floor_id: int) -> Dictionary:
	var layout: Dictionary = HospitalSpace.floor_layout(world,floor_id)
	var source_layout: Dictionary = {"plots":layout.get("plots",[]),"blocked":layout.get("blocked",[]),"wall_edges":layout.get("wall_edges",[]),"doors":[]}
	for door: Dictionary in layout.get("doors",[]):
		var shape: Dictionary = {}
		for field: String in ["id","cell","span","axis","room_id"]:
			shape[field] = door[field]
		source_layout.doors.append(shape)
	var result: Dictionary = {"layout":source_layout,"rooms":{},"facilities":{},"connectors":{},"occupancy":[]}
	for id: String in world.ids("rooms"):
		var room: Dictionary = world.facts.rooms[id]
		if int(room.floor_id)==floor_id and room.get("structure_valid",true):
			result.rooms[id] = {"origin":room.origin,"size":room.size}
			for field: String in ["cells","wall_edges"]:
				if room.has(field):
					result.rooms[id][field] = room[field]
	for id: String in world.facility_ids_on_floor(floor_id):
		var facility: Dictionary = world.facts.facilities[id]
		if space.content.facility_definition(facility.definition_id).get("blocks_movement",true):
			var footprint: Array = world.facts.adaptations.get(id,{}).get("footprint",facility.footprint)
			result.facilities[id] = {"cell":facility.cell,"footprint":footprint}
	for id: String in world.ids("connectors"):
		var connector: Dictionary = world.facts.connectors[id]
		if HospitalTransit.has_stop(connector,floor_id):
			result.connectors[id] = {"cell":connector.cell,"footprint":connector.footprint}
	result.occupancy = capture_occupancy(world,floor_id,space)
	return result

static func capture_occupancy(world: WorldState, floor_id: int, space: HospitalSpace = null) -> Array:
	var result: Array = []
	var ids: Array = world.ids("adaptations") if space==null else space.facility_reservation_ids(world,floor_id).duplicate()
	if space!=null: ids.sort()
	for id: String in ids:
		var reservation: Dictionary = world.facts.adaptations[id]
		if reservation.kind=="facility" and int(reservation.floor_id)==floor_id:
			result.append([id,reservation.actor_id,reservation.get("staff_ids",[]).duplicate(),reservation.regions.duplicate(true)])
	return result
