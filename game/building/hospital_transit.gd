class_name HospitalTransit
extends RefCounted

const Lift = preload("res://game/building/lift_controller.gd")

const MAX_TICK: int = 9223372036854775807

static func walking_ticks(space: HospitalSpace, actor: Dictionary, members: Array, distance: float) -> int:
	# A queue shares its leader's real speed; the enlarged routing proxy is
	# only a clearance envelope and must not change walking time.
	return ceili(distance/space.walking_speed(actor)/WorldState.TICK_SECONDS)

static func has_stop(connection: Dictionary, floor_id: int) -> bool:
	return floor_id>=int(connection.first_floor) and floor_id<=int(connection.last_floor)

static func endpoints(connection: Dictionary) -> Array:
	return [int(connection.first_floor),int(connection.last_floor)]

static func route_basis(connection: Dictionary) -> Array:
	return [connection.definition_id,endpoints(connection).duplicate(),connection.anchor.duplicate(),connection.get("failed",false),connection.get("pending_failure",false)]

static func _routing_candidates(world: WorldState, source: int, target: int) -> Dictionary:
	var candidates: Dictionary = {source:true,target:true}
	for key: String in world.facts.floors.overrides: candidates[int(key)] = true
	for other: Dictionary in world.facts.connectors.values():
		for floor_id: int in endpoints(other): candidates[floor_id] = true
	return candidates

static func routing_stops(connection: Dictionary, world: WorldState, source: int, target: int, candidates: Dictionary = {}) -> Array:
	if candidates.is_empty(): candidates = _routing_candidates(world,source,target)
	candidates[int(connection.first_floor)] = true
	candidates[int(connection.last_floor)] = true
	var result: Array = []
	for floor_id: int in candidates:
		if has_stop(connection,floor_id): result.append(floor_id)
	result.sort()
	return result

static func fits(space: HospitalSpace, world: WorldState, connection: Dictionary, primary_id: String, members: Array) -> Dictionary:
	var definition: Dictionary = space.content.definition("vertical_connectors",connection.definition_id)
	var count: int = maxi(1,members.size())
	if definition.kind=="lift":
		if count>int(definition.max_passengers): return {"ok":false,"reason":"同行组超过电梯人数上限"}
		return {"ok":true,"reason":""}
	if count!=1: return {"ok":false,"reason":"楼梯一次只通行一人"}
	var width: float = space.passage_width(world.facts.actors[primary_id])+float(space.content.balance.door_safety_margin_m)
	if width-float(definition.clear_width_m)>1e-12: return {"ok":false,"reason":"楼梯净宽不足"}
	return {"ok":true,"reason":""}

static func begin(space: HospitalSpace, world: WorldState, actor: Dictionary, movement: Dictionary, segment: Dictionary) -> void:
	var connection: Dictionary = world.facts.connectors.get(segment.connector_id,{})
	var source: int = int(segment.from)
	if connection.is_empty() or actor.location.kind!="floor" or int(actor.location.floor_id)!=source or not space.navigation._can_ride(connection,source,int(segment.to)):
		space.movement._replan_goal(world,movement)
		return
	var definition: Dictionary = space.content.definition("vertical_connectors",connection.definition_id)
	if definition.kind=="lift":
		# The landing queue owns waiting. Boarding starts only on its invitation.
		if movement.has("lift_boarding_call"): Lift.begin(space,world,connection,actor,segment)
		else: space.lift_landings.advance(space,world,connection,movement,segment)
		return
	if movement.has("convoy"):
		if definition.kind=="stairs" and movement.members.size()==1:
			var saved: Dictionary = movement.convoy
			movement.erase("convoy")
			begin(space,world,actor,movement,segment)
			movement.convoy = saved
			space._sync_convoy(world,movement)
			return
		movement.waiting_reason="楼梯一次只通行一人"
		return
	var members: Array = movement.get("members",[actor.id])
	if not fits(space,world,connection,actor.id,members).ok:
		space.movement._queue_route(world,movement)
		return
	var at_entry: bool=_at_landing(space,world,connection,movement,segment)
	# Ground recovery waits for boarding/arrival at this landing, not for
	# unrelated work to leave a globally idle car. Actual return still owns
	# collision checks and physical arrival.
	if not at_entry and not _landing_in_use(connection,int(segment.from)):
		space.movement._queue_route(world,movement,true)
		return
	if connection.phase!="idle":
		if int(connection.to)==int(segment.from) and connection.phase=="alighting":
			_stand_aside(space,world,connection,actor,movement,members)
		return
	var waiting: Array = _waiting(space,world,connection.id)
	var selected: String = str(waiting[0]) if not waiting.is_empty() else ""
	if selected!=actor.id:
		return
	if not at_entry:
		space.movement.queue_waypoint(world,movement,int(segment.from),connection.anchor,true)
		return
	var travel: int = _travel_ticks(space,connection,int(segment.from),int(segment.to))
	if travel<0:
		movement.waiting_reason = "交通工作量超出可表示的模拟时间"
		return
	connection.phase = "boarding"
	connection.riders = members.duplicate()
	connection.primary_actor_id = actor.id
	connection.from = segment.from
	connection.to = segment.to
	connection.remaining_ticks = _boarding(definition)
	connection.trip_travel_ticks = travel
	connection.trip_receipt = "ride:%s:%s:%s" % [actor.id,movement.get("request_sequence",0),world.sim_tick]
	if int(connection.remaining_ticks)==0:
		connection.phase = "riding"
		connection.remaining_ticks = connection.trip_travel_ticks
	for id: String in members:
		world.facts.actors[id].location = {"kind":"transit","connector_id":connection.id,"from":segment.from,"to":segment.to}
		space._sync_actor(world,id)
	movement.cursor += 1

# An empty car has no boarding/alighting body. Boarding keeps its source
# entrance, and a loaded arrival keeps its destination until safe release.
static func _landing_in_use(connection: Dictionary, floor_id: int) -> bool:
	return connection.phase=="boarding" and int(connection.from)==floor_id or connection.phase in ["boarding","riding","alighting"] and int(connection.to)==floor_id

# The route is the only journey intention. No ticket, reservation or queue token.
static func journey(movement: Dictionary) -> Dictionary:
	var waypoint: Dictionary=movement.get("route_waypoint",{})
	if waypoint.has("continuation"):
		return terminal_ride(waypoint.continuation)
	if movement.has("detour"): return movement.detour.ride
	return terminal_ride(movement.get("path",[]),int(movement.get("cursor",0)))

static func terminal_ride(path: Array, cursor: int = 0) -> Dictionary:
	# An executable leg has at most one ride, at its end.
	if path.is_empty() or cursor>=path.size() or path[-1].kind!="connector": return {}
	return path[-1]

static func waiting(world: WorldState, movement: Dictionary) -> bool:
	var actor: Dictionary = world.facts.actors.get(movement.get("actor_id",""),{})
	var location: Dictionary = actor.get("location",{})
	return location.get("kind")=="floor" and waiting_on_floor(movement,int(location.floor_id))

static func waiting_on_floor(movement: Dictionary, floor_id: int) -> bool:
	if movement.get("route_pending",false) or movement.has("local_move") or movement.has("detour"): return false
	var cursor: int = int(movement.get("cursor",-1))
	var path: Array = movement.get("path",[])
	return cursor>=0 and cursor<path.size() and path[cursor].kind=="connector" and int(path[cursor].from)==floor_id

static func _at_landing(space: HospitalSpace, world: WorldState, connection: Dictionary, movement: Dictionary, trip: Dictionary) -> bool:
	if _lowering(connection) and int(trip.to)>=int(trip.from): return false
	var members: Array=movement.get("members",[movement.actor_id])
	if not fits(space,world,connection,movement.actor_id,members).ok: return false
	for id: String in members:
		if not space.at(world,id,int(trip.from),connection.anchor): return false
	return true

static func advance(space: HospitalSpace, world: WorldState) -> void:
	for id: String in world.ids("connectors"):
		var connection: Dictionary = world.facts.connectors[id]
		if space.content.definition("vertical_connectors",connection.definition_id).kind=="lift":
			Lift.advance(space,world,connection)
			continue
		if connection.phase=="idle":
			_finish_failure(world,connection)
			continue
		connection.remaining_ticks = maxi(0,int(connection.remaining_ticks)-1)
		if int(connection.remaining_ticks)>0:
			continue
		var definition: Dictionary = space.content.definition("vertical_connectors",connection.definition_id)
		match connection.phase:
			"boarding":
				connection.phase = "riding"
				connection.remaining_ticks = int(connection.get("trip_travel_ticks",_travel_ticks(space,connection,int(connection.from),int(connection.to),true)))
				connection.erase("trip_travel_ticks")
			"riding":
				connection.phase = "alighting"
				connection.remaining_ticks = _alighting(definition)
		if connection.phase=="alighting" and int(connection.remaining_ticks)==0:
			_alight(space,world,connection)

static func egress_clear(space: HospitalSpace, world: WorldState, connection: Dictionary, actor_id: String, floor_id: int, members: Array, offsets: Dictionary) -> bool:
	var actor: Dictionary = world.facts.actors[actor_id]
	var anchor: Vector2i = Vector2i(int(connection.anchor[0]),int(connection.anchor[1]))
	if not space.static_reason(world,actor,floor_id,anchor,members,offsets).is_empty():
		return false
	if space.nominal_query(world): return true
	var ignored: Array = members if not members.is_empty() else [actor_id]
	for id: String in ignored:
		var offset: Array = offsets.get(id,[0,0])
		var rect: Rect2 = space._actor_rect(world.facts.actors[id],Vector2(anchor)+Vector2(float(offset[0]),float(offset[1])))
		if not space._dynamic_clear(world,actor_id,floor_id,rect,ignored,false,true):
			return false
	return true

static func _alight(space: HospitalSpace, world: WorldState, connection: Dictionary) -> void:
	var primary: String = connection.get("primary_actor_id",connection.riders[0])
	var movement: Dictionary = world.facts.moves[primary]
	if not egress_clear(space,world,connection,primary,int(connection.to),connection.riders,{}):
		connection.remaining_ticks = 1
		return
	for actor_id: String in connection.riders:
		world.facts.actors[actor_id].location = {"kind":"floor","floor_id":connection.to,"cell":[float(connection.anchor[0]),float(connection.anchor[1])]}
		space._sync_actor(world,actor_id)
	if movement.has("convoy"):
		movement.convoy.floor_id = int(connection.to)
		movement.convoy.points = [world.facts.actors[primary].location.cell.duplicate()]
		space._sync_convoy(world,movement)
	connection.floor_id = connection.to
	connection.used = true
	movement.travelled.append(space.movement._checkpoint(world.facts.actors[primary]))
	connection.phase = "idle"
	connection.riders = []
	connection.erase("trip_travel_ticks")
	connection.erase("primary_actor_id")
	connection.erase("trip_receipt")
	_finish_failure(world,connection)

static func _stand_aside(space: HospitalSpace, world: WorldState, connection: Dictionary, actor: Dictionary, movement: Dictionary, members: Array) -> void:
	var floor_id: int=int(actor.location.floor_id)
	if not space.at(world,actor.id,floor_id,connection.anchor):
		return
	var anchor: Vector2i = Vector2i(int(connection.anchor[0]),int(connection.anchor[1]))
	var exit: Rect2
	var incoming_id: String = connection.get("primary_actor_id",connection.riders[0])
	exit=space._actor_rect(world.facts.actors[incoming_id],Vector2(anchor))
	# A stair entrant yields to the arriving body with one local step.
	var clearance: RouteClearance = space.static_clearance(world,actor,floor_id,members)
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	for direction: Vector2i in [Vector2i.UP,Vector2i.LEFT,Vector2i.RIGHT,Vector2i.DOWN]:
		var cell: Vector2i = anchor+direction
		var target: Vector2 = Vector2(cell)
		var rect: Rect2 = space._actor_rect(actor,target).merge(space._actor_rect(actor,target,atan2(direction.x,direction.y)))
		if rect.intersects(exit,false) or space.room_use.room_bounds_intersect(world,floor_id,rect): continue
		if not clearance.sweep_reason(origin,target).is_empty(): continue
		if not space._unit_step_dynamic_clear(world,actor,floor_id,anchor,cell,members,{}): continue
		if not space._dynamic_clear(world,actor.id,floor_id,rect,members,false,true): continue
		space.movement.queue_waypoint(world,movement,floor_id,[cell.x,cell.y],true)
		return

# Only a structural routing failure ends this optional local approach.
# Dynamic contact and a temporarily unavailable side step never call this.
static func _waiting(space: HospitalSpace, world: WorldState, connector_id: String) -> Array:
	var result: Array = []
	var connection: Dictionary = world.facts.connectors[connector_id]
	for id: String in world.ids("moves"):
		var movement: Dictionary = world.facts.moves[id]
		if not waiting(world,movement): continue
		var trip: Dictionary = journey(movement)
		if trip.get("connector_id","")==connector_id and _at_landing(space,world,connection,movement,trip): result.append(id)
	_sort_waiting(world,result,int(connection.floor_id))
	return result

static func _sort_waiting(world: WorldState, units: Array, floor_id: int) -> void:
	units.sort_custom(func(a: String,b: String) -> bool:
		var left: Dictionary = world.facts.moves[a]
		var right: Dictionary = world.facts.moves[b]
		var here_a: bool = int(journey(left).from)==floor_id
		var here_b: bool = int(journey(right).from)==floor_id
		if here_a!=here_b: return here_a
		var order_a: int = int(left.get("request_sequence",MAX_TICK))
		var order_b: int = int(right.get("request_sequence",MAX_TICK))
		return order_a<order_b if order_a!=order_b else a<b)

static func _travel_ticks(space: HospitalSpace, connection: Dictionary, from: int, to: int, committed: bool = false) -> int:
	var definition: Dictionary = space.content.definition("vertical_connectors",connection.definition_id)
	var seconds: float = float(definition.travel_seconds_per_floor)
	if _lowering(connection) and not committed:
		seconds = float(space.content.balance.floors.emergency_travel_seconds_per_floor)
	var per_floor: int = ceili(seconds/WorldState.TICK_SECONDS)
	var distance: int = absi(to-from)
	return -1 if distance>MAX_TICK/per_floor else distance*per_floor

static func _lowering(connection: Dictionary) -> bool:
	return connection.get("failed",false) or connection.get("pending_failure",false)

static func _finish_failure(world: WorldState, connection: Dictionary) -> void:
	if connection.get("pending_failure",false):
		connection.failed = true
		connection.pending_failure = false
		world.fact_record_changed("facility_availability",str(connection.id))

static func _boarding(definition: Dictionary) -> int:
	return ceili(float(definition.boarding_seconds)/WorldState.TICK_SECONDS)

static func _alighting(definition: Dictionary) -> int:
	return ceili(float(definition.alighting_seconds)/WorldState.TICK_SECONDS)

static func _add(a: int, b: int) -> int:
	return -1 if a<0 or b<0 or a>MAX_TICK-b else a+b

# Admission requires the actual published trail, not a synthetic replacement,
# to reach the doorway in order.
static func _convoy_entry_aligned(convoy: Dictionary, plan: Dictionary) -> bool:
	var entry: Vector2=ConvoyTrail.point(plan.entry)
	var inward: Vector2=ConvoyTrail.point(plan.inward)
	var span: float=float(convoy.spacing)*(convoy.centers.size()-1)
	if ConvoyTrail.point(convoy.points[-1]).distance_to(entry)>0.001: return false
	if ConvoyTrail.point(convoy.points[0]).distance_to(entry-inward*span)>0.001: return false
	var previous: float=-span-0.001
	for raw: Array in convoy.points:
		var delta: Vector2=ConvoyTrail.point(raw)-entry
		var along: float=delta.dot(inward)
		if absf(delta.cross(inward))>0.001 or along<previous-0.00001 or along>0.001: return false
		previous=along
	return true
