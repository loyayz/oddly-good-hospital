class_name HospitalClinicWaitingScope
extends RefCounted

# A six-cell public approach outside actual room doors; walls and real
# connectivity still constrain the legal waiting and chair access positions.
const ADJACENT_CELLS: int = 6
var space: HospitalSpace
var _cache: Dictionary = {}
var _world: WeakRef
var _revision: int = -1

func _init(geometry: HospitalSpace) -> void:
	space = geometry

func area(world: WorldState, actor_id: String, facility_id: String) -> Dictionary:
	if _world==null or _world.get_ref()!=world or _revision!=world.geometry_revision:
		_world = weakref(world)
		_revision = world.geometry_revision
		_cache.clear()
	var facility: Dictionary = world.facts.facilities.get(facility_id,{})
	var actor: Dictionary = world.facts.actors.get(actor_id,{})
	if facility.is_empty() or actor.is_empty(): return {}
	var room: Dictionary = world.facts.rooms.get(facility.get("room_id",""),{})
	var geometry: RouteClearance = space.navigation.structural_clearance(world,actor,int(facility.floor_id))
	var key: Array = [facility.get("room_id",""),facility_id if room.is_empty() else "",geometry.get_instance_id()]
	if not _cache.has(key):
		_cache[key] = _build(world,actor,facility,room,geometry)
	return _cache[key]

func _build(world: WorldState, actor: Dictionary, facility: Dictionary, room: Dictionary, geometry: RouteClearance) -> Dictionary:
	var floor_id: int = int(facility.floor_id)
	# Use a resident graph's masks when available. A cold scope only needs to
	# check the local candidate cells and their four-neighbor edges.
	var graph: FloorNavigation = geometry._mask_owner.get_ref() as FloorNavigation if geometry._mask_owner!=null else null
	var masks: Dictionary = graph.structural_field_input(Vector2i.ZERO) if graph!=null and graph.geometry==geometry else {}
	var points: Dictionary = {}
	var seeds: Array = []
	var candidates: Dictionary = {}
	var size: int = space.clearance(actor)
	var indexed: Array = []
	if room.is_empty():
		var p: Array = space.facility_layout(world,facility.id).patient_cell
		var bounds := Rect2i(Vector2i(int(p[0]),int(p[1]))-Vector2i.ONE*ADJACENT_CELLS,Vector2i.ONE*(ADJACENT_CELLS*2+1))
		seeds.append(Vector2i(int(p[0]),int(p[1])))
		for x: int in range(maxi(0,bounds.position.x),mini(FloorNavigation.SIDE,bounds.end.x)):
			for y: int in range(maxi(0,bounds.position.y),mini(FloorNavigation.SIDE,bounds.end.y)): indexed.append(Vector2i(x,y))
	else:
		indexed = space.room_use.waiting_cells(world,str(room.id))
		for door: Dictionary in world.facts.floors.overrides.get(str(floor_id),{}).get("doors",[]):
			if door.get("room_id","")!=room.id: continue
			var quote: Dictionary = geometry.door_static_fit(str(door.id))
			if quote.is_empty(): quote = space.door_quote(world,actor,floor_id,door)
			if not quote.get("ok",false): continue
			var opening: Rect2 = space._door_rect(door,int(quote.get("span",door.span)))
			for x: int in range(floori(opening.position.x)-size,ceili(opening.end.x)+1):
				for y: int in range(floori(opening.position.y)-size,ceili(opening.end.y)+1):
					var point: Vector2i = Vector2i(x,y)
					var body: Rect2 = space._actor_rect(actor,Vector2(point))
					if body.intersects(opening,false) or space.room_contains(room,body): continue
					if Rect2(Vector2(point),Vector2.ONE*size).grow(0.01).intersects(opening,false): seeds.append(point)
	var geometry_points: Array = []
	for point: Vector2i in indexed:
		var blocked: bool = masks.enabled[point.y*FloorNavigation.SIDE+point.x]==0 if not masks.is_empty() and FloorNavigation._inside(point) else not geometry.reason(point).is_empty()
		if blocked: continue
		if not room.is_empty() and space.room_contains(room,space._actor_rect(actor,Vector2(point))): continue
		geometry_points.append(point)
	for point: Vector2i in space.room_use.public_points(world,floor_id,geometry_points): candidates[point]=true
	var queue: Array = []
	for seed: Vector2i in seeds:
		if candidates.has(seed) and not points.has(seed):
			points[seed] = true
			queue.append(seed)
	var cursor: int = 0
	var observed_edge: bool = false
	while cursor<queue.size():
		var point: Vector2i = queue[cursor]
		cursor += 1
		for offset: Vector2i in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN]:
			var next: Vector2i = point+offset
			if points.has(next) or not candidates.has(next): continue
			if not observed_edge:
				space.navigation._observe_floor(world,actor.id,floor_id)
				observed_edge = true
			if not masks.is_empty() and FloorNavigation._inside(point) and FloorNavigation._inside(next):
				var bit: int = 2 if offset.x<0 else 4 if offset.x>0 else 1 if offset.y<0 else 8
				if (int(masks.edges[point.y*FloorNavigation.SIDE+point.x]) & bit)==0: continue
			elif not geometry.edge_reason(point,next).is_empty(): continue
			points[next] = true
			queue.append(next)
	return {"floor_id":floor_id,"room_id":str(facility.get("room_id","")),"points":points}

func allows(world: WorldState, actor_id: String, facility_id: String, floor_id: int, cell: Array) -> bool:
	var scope: Dictionary = area(world,actor_id,facility_id)
	return not scope.is_empty() and int(scope.floor_id)==floor_id and scope.points.has(Vector2i(roundi(cell[0]),roundi(cell[1])))

func point(world: WorldState, actor_id: String, facility_id: String, avoid: Rect2 = Rect2()) -> Dictionary:
	var scope: Dictionary = area(world,actor_id,facility_id)
	if scope.is_empty() or scope.points.is_empty(): return {}
	var actor: Dictionary = world.facts.actors[actor_id]
	if actor.location.kind!="floor": return {}
	var floor_id: int = int(scope.floor_id)
	var origin: Vector2 = Vector2(float(actor.location.cell[0]),float(actor.location.cell[1]))
	var options: Array[Vector3] = []
	for point: Vector2i in scope.points:
		options.append(Vector3(Vector2(point).distance_squared_to(origin),point.x,point.y))
	options.sort()
	space.public_areas._ensure(world,floor_id)
	var geometry: Dictionary = space.public_areas._entry_geometry_view(world,actor,{"ref":{"floor_id":floor_id}})
	for option: Vector3 in options:
		var cell := Vector2i(int(option.y),int(option.z))
		if avoid.has_area() and space._actor_rect(actor,Vector2(cell)).intersects(avoid,false): continue
		if not space.public_areas._safe_wait_at(world,actor_id,floor_id,cell,Vector2(cell),actor,geometry): continue
		var target: Array = [cell.x,cell.y]
		if not space.can_reach(world,actor_id,floor_id,target): continue
		return {"floor_id":floor_id,"cell":target}
	return {}

func covers_chair(world: WorldState, room_id: String, chair: Dictionary) -> bool:
	var indexed: Array = space.room_use.waiting_cells(world,room_id)
	for x: int in range(int(chair.cell[0]),int(chair.cell[0])+int(chair.footprint[0])):
		for y: int in range(int(chair.cell[1]),int(chair.cell[1])+int(chair.footprint[1])):
			if not Vector2i(x,y) in indexed: return false
	return true

func allows_seat(world: WorldState, actor_id: String, destination_id: String, chair_id: String) -> bool:
	var chair: Dictionary = world.facts.facilities.get(chair_id,{})
	var scoped: Dictionary = area(world,actor_id,destination_id)
	if chair.is_empty() or scoped.is_empty() or int(chair.floor_id)!=int(scoped.floor_id) or not covers_chair(world,str(scoped.room_id),chair): return false
	var layout: Dictionary = space.facility_layout(world,chair_id)
	if scoped.points.has(Vector2i(roundi(layout.patient_cell[0]),roundi(layout.patient_cell[1]))): return true
	var base: Rect2 = Rect2(Vector2(float(chair.cell[0]),float(chair.cell[1])),Vector2(float(chair.footprint[0]),float(chair.footprint[1])))
	var goal: Vector2i = Vector2i(int(layout.patient_cell[0]),int(layout.patient_cell[1]))
	var actor: Dictionary = world.facts.actors[actor_id]
	var limit: int = space.clearance(actor)+2*maxi(int(chair.footprint[0]),int(chair.footprint[1]))
	for point: Vector2i in scoped.points:
		if not base.grow(1.0).intersects(Rect2(Vector2(point),Vector2.ONE),false): continue
		if absi(point.x-goal.x)+absi(point.y-goal.y)>limit: continue
		var access: Dictionary = space.navigation._floor_route(world,actor,int(chair.floor_id),point,goal,[],{},true,{},true,true)
		if access.get("ok",false) and float(access.walking_distance)<=limit: return true
	return false
