class_name LiftLandingQueue
extends RefCounted

const PhysicalQueue = preload("res://game/building/physical_queue.gd")
const BOARDING_LANE: float = 3.0

var _world: WeakRef
var _connectors: Dictionary = {}
var _queue_owners: Dictionary = {}
var _queue_layouts: Dictionary = {}
var _family_world: WeakRef
var _family_records: Dictionary = {}
var _family_revision: int = -1
var _family: Dictionary = {}
var _patient_by_relative: Dictionary = {}

func bind(world: WorldState) -> bool:
	var replaced: bool = _world==null or _world.get_ref()!=world or not is_same(_connectors,world.facts.connectors)
	if replaced:
		_world = weakref(world)
		_connectors = world.facts.connectors
		_queue_owners.clear()
		_queue_layouts.clear()
		for connection: Dictionary in _connectors.values():
			for line: Array in connection.get("landing_queues",{}).values():
				for entry: Dictionary in line:
					_register(connection,entry)
	return replaced

func _register(connection: Dictionary, entry: Dictionary) -> void:
	for owner: String in entry.leader_ids:
		_queue_owners[owner] = {"connection":connection,"entry":entry}

func _forget(world: WorldState, connection: Dictionary, entry: Dictionary) -> void:
	for owner: String in entry.leader_ids:
		_queue_owners.erase(owner)
		var movement: Dictionary = world.facts.moves.get(owner,{})
		var call: Dictionary = movement.get("lift_boarding_call",{})
		if call.get("connector_id","")==connection.id and call.get("group_leader","")==entry.actor_id:
			movement.erase("lift_boarding_call")

func remove(world: WorldState, connection: Dictionary, entry: Dictionary) -> void:
	if is_same(connection.get("door_approach"),entry):
		connection.erase("door_approach")
	else:
		connection.landing_queues[_key(int(entry.floor_id),int(entry.direction))].erase(entry)
	_forget(world,connection,entry)

func started_boarding_walk(actor_id: String) -> void:
	var current: Variant = _queue_owners.get(actor_id)
	if current==null: return
	var c: Dictionary = current.connection
	var entry: Dictionary = current.entry
	c.landing_queues[_key(entry.floor_id,entry.direction)].pop_front()
	c.door_approach = entry
	for owner: String in entry.leader_ids: _queue_owners.erase(owner)

func cancel_waiting(world: WorldState, actor_id: String) -> void:
	bind(world)
	var current: Variant = _queue_owners.get(actor_id)
	if current!=null:
		remove(world,current.connection,current.entry)
		return
	var call: Dictionary = world.facts.moves.get(actor_id,{}).get("lift_boarding_call",{})
	var c: Dictionary = _connectors.get(call.get("connector_id",""),{})
	var entry: Dictionary = c.get("door_approach",{})
	if actor_id in entry.get("leader_ids",[]): remove(world,c,entry)

func queued(actor_id: String) -> bool:
	return _queue_owners.has(actor_id)

func check_ride(world: WorldState, actor_id: String, trip: Dictionary) -> void:
	var current: Variant = _queue_owners.get(actor_id)
	if current==null: return
	if current.connection.id==trip.get("connector_id","") and int(current.entry.floor_id)==int(trip.from) and int(current.entry.destination)==int(trip.to):
		return
	remove(world,current.connection,current.entry)

func _current_family(world: WorldState) -> Dictionary:
	var records: Dictionary = world.facts.get("visitors",{}).get("stays",{})
	var revision: int = world.fact_revision("visitor_stays")
	if _family_world!=null and _family_world.get_ref()==world and is_same(_family_records,records) and _family_revision==revision:
		return _family
	_family_world = weakref(world)
	_family_records = records
	_family_revision = revision
	_family = _family_members(world)
	_patient_by_relative.clear()
	for patient: String in _family:
		for stay: Dictionary in _family[patient]:
			_patient_by_relative[stay.actor_id] = patient
	return _family

func _approaching_owners(space: HospitalSpace, world: WorldState, movement: Dictionary, trip: Dictionary) -> Array:
	var owner: String = movement.actor_id
	for member: String in movement.get("members",[owner]):
		var patient: String = _patient_by_relative.get(member,"")
		if not patient.is_empty():
			var other: String = space.movement._member_owner(world,patient)
			if other.is_empty(): other = patient
			if other!=owner and _matching_approach(world,other,trip): return [other,owner]
		for stay: Dictionary in _family.get(member,[]):
			if stay.phase=="outside": continue
			var other: String = space.movement._member_owner(world,stay.actor_id)
			if other.is_empty(): other = stay.actor_id
			if other!=owner and _matching_approach(world,other,trip): return [owner,other]
	return [owner]

func _matching_approach(world: WorldState, owner: String, trip: Dictionary) -> bool:
	var movement: Variant = world.facts.moves.get(owner)
	if movement==null or HospitalTransit.journey(movement)!=trip: return false
	var location: Dictionary=world.facts.actors[owner].location
	return location.kind=="floor" and int(location.floor_id)==int(trip.from)

func advance(space: HospitalSpace, world: WorldState, connection: Dictionary, movement: Dictionary, trip: Dictionary) -> void:
	var floor_id: int = int(trip.from)
	var direction: int = signi(int(trip.to)-floor_id)
	var key: String = _key(floor_id,direction)
	var line: Array = connection.landing_queues.get(key,[])
	var current: Variant=_queue_owners.get(movement.actor_id)
	var entry: Dictionary={}
	var owners: Array
	var members: Array=[]
	if current==null:
		owners=[movement.actor_id]
		members=movement.get("members",owners)
		var family: Dictionary = _current_family(world)
		if not family.is_empty() and (members.size()!=1 or family.has(members[0]) or _patient_by_relative.has(members[0])):
			owners=_approaching_owners(space,world,movement,trip)
			if owners[0]!=movement.actor_id: return
			members=[]
			for id: String in owners:
				if queued(id): return
				members.append_array(world.facts.moves[id].get("members",[id]))
			if not has_required_companions(members,_family): return
	else:
		entry=current.entry
		if entry.actor_id!=movement.actor_id or PhysicalQueue.is_head(line,entry): return
		owners=entry.leader_ids
	var saved: Dictionary = _queue_state(space,world,connection,floor_id,direction,line,key)
	if current!=null:
		var area: Dictionary=movement.get("queue_area",{})
		var index: int=int(area.get("index",-1))
		var edge: Vector2=saved.packing.edge
		if index>0 and index<line.size() and is_same(line[index],entry) and area.get("floor_id")==floor_id and area.get("x")==edge.x and area.get("y")==edge.y:
			return
	var points: Callable=_party_points.bind(space,world,saved,owners,current==null)
	if not PhysicalQueue.advance(space,world,saved.packing,line,entry,owners,movement,points,_walk.bind(space,world),current==null): return
	if current==null:
		entry.merge({"actor_id":owners[0],"leader_ids":owners,"members":members.duplicate(),"destination":int(trip.to),"floor_id":floor_id,"direction":direction,"arrived_tick":world.sim_tick,"request_identity":_identity(world,owners)})
		connection.landing_queues[key]=line
		_register(connection,entry)

static func _party_points(space: HospitalSpace, world: WorldState, saved: Dictionary, owners: Array, joining: bool) -> Dictionary:
	if joining: return _tail_points(space,world,saved,owners)
	var result: Dictionary={}
	for id: String in owners: result[id]=saved.positions[id]
	return result

static func _key(floor_id: int, direction: int) -> String:
	return "%d:%d" % [floor_id,direction]

static func head(connection: Dictionary, floor_id: int, direction: int) -> Dictionary:
	var line: Array=connection.get("landing_queues",{}).get(_key(floor_id,direction),[])
	return line.front() if not line.is_empty() else {}

static func _release_owner_ready(world: WorldState, connection: Dictionary, id: String) -> bool:
	var movement: Dictionary=world.facts.moves.get(id,{})
	if movement.is_empty() or movement.has("local_move") or movement.has("detour"): return false
	var actor: Dictionary=world.facts.actors.get(id,{})
	return not actor.is_empty() and actor.location.kind=="floor" and _has_continuation(movement,str(connection.id))

# A matching, already issued entrance handoff finishes its real safe walking
# segment. A stale call or historical queue membership does not lock the car.
static func invitation_active(world: WorldState, connection: Dictionary, entry: Dictionary) -> bool:
	var entries: Dictionary=entry.get("entry_cells",{})
	if entries.is_empty() or int(entry.get("floor_id",-1))!=int(connection.floor_id) or int(entry.get("direction",0))!=int(connection.direction): return false
	for id: String in entry.get("leader_ids",[entry.actor_id]):
		var movement: Dictionary=world.facts.moves.get(id,{})
		var call: Dictionary=movement.get("lift_boarding_call",{})
		if call.get("connector_id","")!=connection.id or call.get("group_leader","")!=entry.actor_id or int(call.get("floor_id",-1))!=int(connection.floor_id) or int(call.get("direction",0))!=int(entry.direction): return false
		if not entries.has(id) or call.get("entry_cell",[])!=entries[id]: return false
		var actor: Dictionary=world.facts.actors.get(id,{})
		if actor.is_empty() or actor.location.kind!="floor" or int(actor.location.floor_id)!=int(connection.floor_id): return false
		if ConvoyTrail.point(actor.location.cell).distance_to(ConvoyTrail.point(entries[id]))>=0.001 and not _approaching(movement,entries[id]): return false
		var trip: Dictionary=HospitalTransit.journey(movement)
		if trip.get("connector_id","")!=connection.id or int(trip.get("from",-1))!=int(connection.floor_id) or int(trip.get("to",-1))!=int(entry.destination): return false
	return _identity_matches(world,entry,entry.request_identity)

static func clear_invitation(world: WorldState, entry: Dictionary) -> bool:
	if not entry.erase("entry_cells"): return false
	for owner: String in entry.leader_ids:
		world.facts.moves.get(owner,{}).erase("lift_boarding_call")
	return true

func withdraw(world: WorldState, connection: Dictionary, direction: int) -> void:
	var walking: Dictionary = connection.get("door_approach",{})
	if walking.get("direction",0)==direction:
		clear_invitation(world,walking)
		connection.erase("door_approach")
		connection.landing_queues[_key(walking.floor_id,direction)].push_front(walking)
		_register(connection,walking)
	clear_invitation(world,head(connection,int(connection.floor_id),direction))

static func release(space: HospitalSpace, world: WorldState, connection: Dictionary, entry: Dictionary) -> bool:
	var owners: Array=entry.get("leader_ids",[entry.actor_id])
	var targets: Dictionary={}
	var approaches: Dictionary={}
	var offset: int=0
	var floor_id: int = int(entry.floor_id)
	for id: String in owners:
		if not _release_owner_ready(world,connection,id): return false
		if not entry.has("entry_cells") and not HospitalTransit.waiting(world,world.facts.moves[id]): return false
	for id: String in owners:
		var movement: Dictionary=world.facts.moves[id]
		var actor: Dictionary=world.facts.actors[id]
		var cell: Vector2=member_entry(space,connection,actor,offset)
		if not movement.has("convoy") and not space.static_reason(world,actor,int(actor.location.floor_id),cell).is_empty():
			movement.waiting_reason="电梯同行组入口站位被墙或家具阻挡"
			return false
		if movement.has("convoy"):
			var approach: Dictionary=convoy_boarding_route(space,world,connection,movement)
			if not approach.ok: movement.waiting_reason=approach.get("reason","护理同行组无法真实对齐入口");return false
			approaches[id]=approach.path
			targets[id]=approach.entry
		else: targets[id]=[cell.x,cell.y]
		offset+=int(movement.convoy.size) if movement.has("convoy") else space.clearance(actor)
	for id: String in owners:
		var movement: Dictionary=world.facts.moves[id]
		var call: Dictionary={"connector_id":connection.id,"floor_id":int(world.facts.actors[id].location.floor_id),"direction":int(entry.direction),"entry_cell":targets[id].duplicate(),"group_leader":entry.actor_id}
		var at_entry: bool = HospitalTransit.waiting(world,movement) and space.at(world,id,int(call.floor_id),targets[id])
		if movement.get("lift_boarding_call",{})==call and (at_entry or _approaching(movement,targets[id])): continue
		movement.lift_boarding_call=call
		movement.erase("queue_area")
		movement.path=_continuation(movement,connection.id)
		movement.cursor=0
		movement.erase("route_waypoint")
		if approaches.has(id):
			movement.path=approaches[id].duplicate(true)+movement.path
			movement.route_pending=false
			space.movement._route_checks.erase(id)
		else: space.movement.queue_waypoint(world,movement,int(call.floor_id),targets[id],true)
	entry.entry_cells=targets
	return true

static func convoy_boarding_route(space: HospitalSpace, world: WorldState, connection: Dictionary, movement: Dictionary) -> Dictionary:
	var plan: Dictionary=ConvoyPortal.plan(space,world,connection,movement.actor_id,movement.members,movement.convoy)
	if not plan.ok: return plan
	var proxy: Dictionary=ConvoyTrail.proxy(world,movement)
	var approach: Dictionary=space.navigation._convoy_portal_approach(world,proxy,int(proxy.location.floor_id),{"cell":ConvoyTrail.point(proxy.location.cell),"convoy":movement.convoy},plan)
	if not approach.ok: return approach
	var shift := Vector2.ONE*float(movement.convoy.shift)
	for segment: Dictionary in approach.path:
		var origin: Vector2 = ConvoyTrail.point(segment.cell)-shift
		segment.cell=[origin.x,origin.y]
	approach.entry=plan.entry
	return approach

static func _continuation(movement: Dictionary, connector_id: String) -> Array:
	var ride: Dictionary = _boarding_ride(movement)
	return [ride.duplicate(true)] if ride.get("connector_id","")==connector_id and not ride.is_empty() else []

static func _boarding_ride(movement: Dictionary) -> Dictionary:
	var waypoint: Dictionary = movement.get("route_waypoint",{})
	if waypoint.has("continuation"): return HospitalTransit.terminal_ride(waypoint.continuation)
	return HospitalTransit.terminal_ride(movement.get("path",[]),int(movement.get("cursor",0)))

static func _identity(world: WorldState, owners: Array) -> Array:
	var requests: Array=[]
	for id: String in owners:
		requests.append(int(world.facts.moves[id].request_sequence))
	return requests

static func _identity_matches(world: WorldState, group: Dictionary, identity: Array) -> bool:
	if identity.size()!=group.leader_ids.size(): return false
	for index: int in identity.size():
		var id: String=group.leader_ids[index]
		if identity[index]!=world.facts.moves[id].get("request_sequence",-1): return false
	return true

static func _normal(connection: Dictionary) -> Vector2i:
	match posmod(int(connection.get("rotation",0)),4):
		1: return Vector2i(-1,0)
		2: return Vector2i(0,-1)
		3: return Vector2i(1,0)
	return Vector2i(0,1)

static func _family_members(world: WorldState) -> Dictionary:
	var family: Dictionary={}
	for stay: Dictionary in world.facts.get("visitors",{}).get("stays",{}).values():
		if stay.get("purpose","")!="companion": continue
		var visit: Dictionary=world.facts.visits.get(stay.get("visit_id",""),{})
		family.get_or_add(str(visit.get("actor_id","")),[]).append(stay)
	return family

static func has_required_companions(members: Array, family: Dictionary) -> bool:
	for member: String in members:
		for stay: Dictionary in family.get(member,[]):
			if stay.get("phase","")!="outside" and not stay.actor_id in members: return false
	return true

static func _queue_points(space: HospitalSpace, world: WorldState, connection: Dictionary, floor_id: int, direction: int, line: Array, extra: Array = []) -> Dictionary:
	var saved: Dictionary = _queue_state(space,world,connection,floor_id,direction,line,_key(floor_id,direction))
	return saved.positions if extra.is_empty() else _tail_points(space,world,saved,extra)

static func _queue_state(space: HospitalSpace, world: WorldState, connection: Dictionary, floor_id: int, direction: int, line: Array, key: String) -> Dictionary:
	var layouts: Dictionary = space.lift_landings._queue_layouts.get_or_add(connection.id,{})
	var saved: Variant = layouts.get(key)
	if saved!=null and saved.geometry==world.geometry_revision and saved.count==line.size():
		if line.is_empty() or (is_same(saved.line,line) and saved.first==line.front().request_identity[0] and saved.last==line.back().request_identity[0]):
			return saved
	var packing: Dictionary=queue_layout(space,connection,floor_id,direction)
	var positions: Dictionary = {}
	for entry: Dictionary in line:
		for id: String in entry.leader_ids:
			var place: Dictionary = PhysicalQueue.snake_append(packing,space.queue_body(world,world.facts.actors[id]))
			positions[id]=place
			PhysicalQueue.snake_accept(packing,place)
	saved={"line":line,"count":line.size(),"geometry":world.geometry_revision,"packing":packing,"positions":positions,"tails":{},"single_tails":{}}
	if not line.is_empty():
		saved.first=line.front().request_identity[0]
		saved.last=line.back().request_identity[0]
	layouts[key]=saved
	return saved

static func _tail_points(space: HospitalSpace, world: WorldState, saved: Dictionary, extra: Array) -> Dictionary:
	# Identical body shapes at the same tail give identical walking targets.
	# Rebuilding the accepted packing also discards its derived tail points.
	if extra.size()==1:
		var id: String = extra[0]
		var body: Dictionary = space.queue_body(world,world.facts.actors[id])
		var place: Variant = saved.single_tails.get(body)
		if place==null:
			place = PhysicalQueue.snake_append(saved.packing,body)
			saved.single_tails[body] = place
		return {id:place}
	var bodies: Array[Dictionary]=[]
	for id: String in extra: bodies.append(space.queue_body(world,world.facts.actors[id]))
	var placements: Array=saved.tails.get(bodies,[])
	if placements.is_empty():
		var packing: Dictionary=saved.packing.duplicate()
		packing.placements=packing.placements.duplicate()
		for index: int in bodies.size():
			var place: Dictionary=PhysicalQueue.snake_append(packing,bodies[index])
			placements.append(place)
			if index+1<bodies.size(): PhysicalQueue.snake_accept(packing,place)
		saved.tails[bodies]=placements
	var positions: Dictionary = {}
	for index: int in extra.size(): positions[extra[index]]=placements[index]
	return positions

static func queue_edge(space: HospitalSpace, connection: Dictionary, direction: int) -> Vector2:
	var outward := Vector2(_normal(connection))
	var side := Vector2(outward.y,-outward.x)
	var span: int = int(space.content.definition("vertical_connectors",connection.definition_id).max_clearance_cells)
	return door_origin(connection,span)+outward*BOARDING_LANE+side*(float(span)*0.5+direction*(float(span)+BOARDING_LANE)*0.5)

static func queue_layout(space: HospitalSpace, connection: Dictionary, floor_id: int, direction: int) -> Dictionary:
	var outward:=Vector2(_normal(connection))
	var side:=Vector2(outward.y,-outward.x)*direction
	var layout: Dictionary=PhysicalQueue.from_edge(queue_edge(space,connection,direction),outward,side,BOARDING_LANE,[])
	layout.floor_id=floor_id
	return layout

# Read the endpoint of this local walking leg. A waypoint already in the
# queue area is allowed to finish before reading a new tail.
static func _approaching(movement: Dictionary, target: Array) -> bool:
	var waypoint: Dictionary = movement.get("route_waypoint",{})
	if waypoint.has("cell"): return ConvoyTrail.point(waypoint.cell)==ConvoyTrail.point(target)
	var cursor: int = int(movement.cursor)
	var index: int = movement.path.size()-1
	if index<1 or index<=cursor or movement.path[index].kind!="connector" or movement.path[index-1].kind!="floor": return false
	return ConvoyTrail.point(movement.path[index-1].cell)==ConvoyTrail.point(target)

static func _walk(id: String, floor_id: int, cell: Array, space: HospitalSpace, world: WorldState) -> void:
	var movement: Dictionary = world.facts.moves[id]
	space.movement.queue_waypoint(world,movement,floor_id,cell)

static func door_origin(connection: Dictionary, apron: int) -> Vector2:
	var inward := -Vector2(_normal(connection))
	var side := Vector2(-inward.y,inward.x)
	return ConvoyTrail.point(connection.anchor)+(inward.max(Vector2.ZERO)-side.min(Vector2.ZERO))*apron

static func entry_point(connection: Dictionary, apron: int, size: float, offset: int) -> Vector2:
	var normal := Vector2(_normal(connection))
	var side := Vector2(normal.y,-normal.x)
	var half: float = size*0.5
	return door_origin(connection,apron)+side*(offset+half)+normal*half-Vector2.ONE*half

static func member_entry(space: HospitalSpace, connection: Dictionary, actor: Dictionary, offset: int) -> Vector2:
	var definition: Dictionary = space.content.definition("vertical_connectors",connection.definition_id)
	return entry_point(connection,int(definition.max_clearance_cells),space.clearance(actor),offset)

# Only the part of a crossing body on the landing participates in floor collisions.
static func outside(connection: Dictionary, rect: Rect2) -> Rect2:
	var shaft: Vector2 = ConvoyTrail.point(connection.cell)
	var far: Vector2 = shaft+ConvoyTrail.point(connection.footprint)
	var low: Vector2 = rect.position
	var high: Vector2 = rect.end
	match int(connection.get("rotation",0)):
		0: low.y=maxf(low.y,far.y)
		1: high.x=minf(high.x,shaft.x)
		2: high.y=minf(high.y,shaft.y)
		3: low.x=maxf(low.x,far.x)
	return Rect2(low,(high-low).max(Vector2.ZERO))

static func door_area(space: HospitalSpace, connection: Dictionary) -> Rect2:
	var definition: Dictionary = space.content.definition("vertical_connectors",connection.definition_id)
	var width: int = int(definition.max_clearance_cells)
	var normal := Vector2(_normal(connection))
	var side := Vector2(normal.y,-normal.x)
	return Rect2(door_origin(connection,width),side*width+normal*BOARDING_LANE).abs()

static func ask_to_clear_door(space: HospitalSpace, world: WorldState, connection: Dictionary, area: Rect2) -> void:
	var floor_id: int = int(connection.floor_id)
	var blockers: Array[String] = space._actor_index.candidates(floor_id,area)
	if blockers.is_empty(): return
	var normal := Vector2(_normal(connection))
	var side := Vector2(normal.y,-normal.x)
	for id: String in blockers:
		_make_room(space,world,id,floor_id,area,[side,-side,normal])

static func _make_room(space: HospitalSpace, world: WorldState, id: String, floor_id: int, area: Rect2, directions: Array[Vector2]) -> void:
	var actor: Dictionary = world.facts.actors[id]
	if actor.location.kind!="floor" or actor.posture!="standing" or actor.has("support_facility_id"): return
	var movement: Dictionary = world.facts.moves.get(id,{})
	if movement.has("local_move") or movement.has("detour"): return
	if movement.get("route_pending",false) and not movement.has("route_failure"): return
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	var body: Rect2 = space._actor_index.rectangle(id)
	var waypoint: Variant = movement.get("route_waypoint",{}).get("cell")
	if waypoint!=null and not area.intersects(Rect2(body.position+ConvoyTrail.point(waypoint)-origin,body.size),false): return
	var choices: Array[Vector2] = []
	for direction: Vector2 in directions:
		var clearance: float = maxf(area.position.dot(direction),area.end.dot(direction))-minf(body.position.dot(direction),body.end.dot(direction))
		choices.append(origin+direction*ceilf(clearance))
	choices.sort_custom(func(left: Vector2,right: Vector2)->bool: return left.distance_squared_to(origin)<right.distance_squared_to(origin))
	for target: Vector2 in choices:
		var cell: Array = [target.x,target.y]
		if movement.has("convoy"):
			if not space.navigation.convoy_local_route(world,movement,floor_id,cell).ok: continue
		elif not space.movement._local_path_clear(world,actor,target):
			continue
		if movement.is_empty(): space.request_floor_move(world,id,floor_id,cell)
		else:
			movement.erase("route_retry_tick")
			space.movement.queue_waypoint(world,movement,floor_id,cell)
		return

# Existence-only release guard: published paths still use _continuation's copy.
static func _has_continuation(movement: Dictionary, connector_id: String) -> bool:
	var ride: Dictionary = _boarding_ride(movement)
	return not ride.is_empty() and ride.connector_id==connector_id
