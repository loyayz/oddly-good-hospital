class_name HospitalNavigation
extends RefCounted

const PhysicalQueue = preload("res://game/building/physical_queue.gd")

var _space: WeakRef
var _topologies: Dictionary = {}
var _observed_floors: Dictionary = {}
var _bed_approach: Dictionary = {}
var space: HospitalSpace:
	get: return _space.get_ref()

func _init(geometry: HospitalSpace) -> void:
	_space = weakref(geometry)

func _normalized_route_filter(value: Dictionary) -> Dictionary:
	if not value.get("next_leg",false): return {}
	var filter: Dictionary = {"next_leg":true}
	if value.has("ride"): filter.ride = value.ride
	if value.get("live_ride",false): filter.live_ride = true
	return filter

func _route_filter_key(value: Dictionary) -> String:
	return "" if value.is_empty() else "|capability:"+JSON.stringify(value,"",true,true)

# A route proves a structural journey. Queues and movable people are handled
# by movement when encountered; their release time is not a path prerequisite.
func _route_result(world: WorldState, actor_id: String, floor_id: int, target: Array, members: Array, offsets: Dictionary, _ignore_people: bool, distance_only: bool, route_filter: Dictionary = {}) -> Dictionary:
	route_filter = _normalized_route_filter(route_filter)
	if not members.is_empty(): return _convoy_route_result(world,actor_id,floor_id,target,members,offsets,distance_only,route_filter)
	space.query_counts.routes += 1
	var actor: Dictionary = world.facts.actors[actor_id]
	if actor.location.kind!="floor": return {"ok":false,"status":"unavailable","reason":"角色正在竖向通行或院外"}
	_observe_floor(world,actor_id,int(actor.location.floor_id))
	if actor.get("posture","standing")=="lying": return _supported_route_result(world,actor,floor_id,target,distance_only,route_filter)
	var subject: Dictionary
	var journeys: Dictionary
	var key: String
	var single: bool = members.is_empty() and offsets.is_empty()
	var shared: bool = not space._route_queries.is_empty() and space._route_queries.back().world==world
	if shared:
		var owner: Dictionary = space.read_view(world,"point_journeys",func()->Dictionary:return {})
		if single:
			# Within this read-only scope, different goals share the same departure.
			var subjects: Dictionary = owner.get_or_add("subjects",{})
			if not subjects.has(actor_id): subjects[actor_id] = _prepare_route_subject(world,actor,[],{})
			subject = subjects[actor_id]
			journeys = subject.get_or_add("journeys",{})
		else:
			subject = _prepare_route_subject(world,actor,members,offsets)
			journeys = owner.get_or_add("groups",{})
	else:
		subject = _prepare_route_subject(world,actor,members,offsets)
	if not str(subject.reason).is_empty(): return {"ok":false,"status":"unreachable","reason":subject.reason}
	if shared:
		key = JSON.stringify([floor_id,target,distance_only],"",true,true) if single else JSON.stringify([actor.id,actor.location.floor_id,actor.location.cell,floor_id,target,_route_envelope(world,actor,members,offsets),distance_only],"",true,true)
		key += _route_filter_key(route_filter)
		if journeys.has(key):
			space.query_counts.journey_hits += 1
			return journeys[key].duplicate(true)
	var start: Vector2i = subject.start
	var stub: float = float(subject.stub)
	var destination: Vector2 = Vector2(float(target[0]),float(target[1]))
	var goal: Vector2i = Vector2i(int(target[0]),int(target[1]))
	var final_leg: Dictionary = {"points":[],"distance":0.0,"ticks":0}
	if Vector2(goal)!=destination and (not route_filter.get("next_leg",false) or int(subject.floor_id)==floor_id):
		# The graph endpoint is only an anchor, not the requested destination.
		# Orthogonal legs keep actual facing inside the proved body envelope.
		final_leg = _grid_stub(world,actor,floor_id,Vector2(goal),destination)
		if not final_leg.ok: return {"ok":false,"status":"unreachable","reason":final_leg.reason}
	var result: Dictionary = _point_route(world,actor,int(subject.floor_id),start,floor_id,goal,members,offsets,int(subject.initial_ticks),distance_only,route_filter)
	if result.ok and stub>0.0:
		if not distance_only: result.path.push_front({"kind":"floor","floor_id":int(actor.location.floor_id),"cell":[start.x,start.y]})
		result.walking_distance += stub
	if result.ok and not final_leg.points.is_empty() and not (route_filter.get("next_leg",false) and _ends_with_ride(result)):
		var ticks: int = HospitalTransit._add(int(result.travel_ticks),int(final_leg.ticks))
		if ticks<0: return {"ok":false,"status":"time_overflow","reason":"基准通行时间超出整数范围"}
		if not distance_only:
			for point: Array in final_leg.points: result.path.append({"kind":"floor","floor_id":floor_id,"cell":point.duplicate()})
		result.walking_distance += float(final_leg.distance)
		result.travel_ticks = ticks
	if result.ok and not distance_only and single and route_filter.get("next_leg",false):
		_record_floor_proof(world,actor,int(subject.floor_id),floor_id,target,result)
	if shared: journeys[key] = result.duplicate(true)
	return result

func _prepare_route_subject(world: WorldState, actor: Dictionary, members: Array, offsets: Dictionary) -> Dictionary:
	var start: Vector2i = Vector2i(roundi(actor.location.cell[0]),roundi(actor.location.cell[1]))
	var actual: Vector2 = Vector2(float(actor.location.cell[0]),float(actor.location.cell[1]))
	var stub: float = actual.distance_to(Vector2(start))
	var reason: String = ""
	if stub>0.0:
		var query: RouteClearance = structural_clearance(world,actor,int(actor.location.floor_id),members,offsets)
		reason = query.sweep_reason(actual,Vector2(start))
	return {"floor_id":int(actor.location.floor_id),"start":start,"stub":stub,"reason":reason,"initial_ticks":HospitalTransit.walking_ticks(space,actor,members,stub) if reason.is_empty() else 0}

func travel_quote(world: WorldState, actor_id: String, floor_id: int, target: Array) -> Dictionary:
	var actor: Dictionary = world.facts.actors[actor_id]
	if actor.location.kind=="floor" and actor.location.floor_id==floor_id and actor.get("posture","standing")!="lying" and not actor.has("_convoy_size") and not space.in_dynamic_route_query(world):
		var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
		var destination: Vector2 = ConvoyTrail.point(target)
		var goal := Vector2i(int(target[0]),int(target[1]))
		if origin==origin.round() and destination==Vector2(goal):
			var start := Vector2i(origin)
			var direct: Dictionary = space._navigation.known_floor_walk(space,world,actor,floor_id,start,goal)
			if not direct.is_empty():
				space.query_counts.routes+=1
				_observe_floor(world,actor_id,floor_id)
				return _finish_direct_walk(world,actor,[],start,goal,0,true,direct)
	return _route_result(world,actor_id,floor_id,target,[],{},true,true)

# A moving patient can still reach the same bed by walking to a point
# from which a complete cross-floor journey was already proved.
func patient_reaches_bed(world: WorldState, actor_id: String, floor_id: int, target: Array) -> bool:
	var actor: Dictionary = world.facts.actors[actor_id]
	if actor.location.kind!="floor" or actor.location.floor_id==floor_id or actor.get("posture","standing")!="standing" or actor.has("_convoy_size") or space.nominal_query(world) or space.in_dynamic_route_query(world):
		return space.travel_quote(world,actor_id,floor_id,target).ok
	if space.get_script().resource_path!="res://game/building/hospital_space.gd" or get_script().resource_path!="res://game/building/hospital_navigation.gd" or space._navigation.get_script().resource_path!="res://game/building/navigation_cache.gd":
		return space.travel_quote(world,actor_id,floor_id,target).ok
	var origin_floor: int = actor.location.floor_id
	var topology: Array = connection_basis(world)
	var cache: NavigationCache = space._navigation
	var geometry: Array = [world.geometry_revision,cache.get_instance_id(),cache.invalidation_revision]
	var body: Array = [route_body_basis(actor),actor.facing,space.walking_speed(actor)]
	var proof: Dictionary = _bed_approach
	if (not proof.is_empty() and proof.world.get_ref()==world and proof.actor==actor_id
			and proof.origin_floor==origin_floor and proof.floor==floor_id and proof.target==target
			and is_same(proof.topology,topology) and proof.geometry==geometry and proof.body==body):
		var subject: Dictionary = _prepare_route_subject(world,actor,[],{})
		if subject.reason.is_empty():
			var leg: Dictionary = _floor_route(world,actor,origin_floor,subject.start,proof.anchor,[],{},true,{},true,true)
			if leg.ok:
				var ticks: int = HospitalTransit.walking_ticks(space,actor,[],float(leg.walking_distance))
				if HospitalTransit._add(int(subject.initial_ticks),HospitalTransit._add(ticks,proof.ticks))>=0:
					for observed: int in proof.floors: _observe_floor(world,actor_id,observed)
					return true
	var quote: Dictionary = space.travel_quote(world,actor_id,floor_id,target)
	if quote.ok:
		var cell: Array = actor.location.cell
		_bed_approach = {"world":weakref(world),"actor":actor_id,"origin_floor":origin_floor,
			"floor":floor_id,"target":target.duplicate(),"topology":topology,"geometry":geometry,"body":body,
			"anchor":Vector2i(roundi(cell[0]),roundi(cell[1])),"ticks":int(quote.travel_ticks),
			"floors":observed_floors(world,[actor_id])}
	return quote.ok

func _supported_route_result(world: WorldState, actor: Dictionary, floor_id: int, target: Array, distance_only: bool, route_filter: Dictionary = {}) -> Dictionary:
	var support: Dictionary=space.facility_layout(world,str(actor.support_facility_id))
	var start: Vector2=Vector2(float(actor.location.cell[0]),float(actor.location.cell[1]))
	var exit: Vector2=Vector2(float(support.patient_cell[0]),float(support.patient_cell[1]))
	var departure: RouteClearance=structural_clearance(world,actor,int(support.floor_id))
	var reason: String=departure.support_exit_reason(space,world,actor,int(support.floor_id),start,exit)
	if not reason.is_empty(): return {"ok":false,"status":"unreachable","reason":reason}
	var facts: Dictionary=world.facts.duplicate()
	facts.actors=world.facts.actors.duplicate()
	var standing: Dictionary=actor.duplicate(true)
	standing.posture="standing"
	standing.erase("support_facility_id")
	standing.location={"kind":"floor","floor_id":int(support.floor_id),"cell":support.patient_cell.duplicate(),"height_m":0.0}
	facts.actors[actor.id]=standing
	var projected: WorldState=WorldState.new(facts)
	space.prepare_projection(world,projected)
	space.begin_route_query(projected)
	var quote: Dictionary=_route_result(projected,actor.id,floor_id,target,[],{},true,distance_only,route_filter)
	space.end_route_query()
	for observed: int in observed_floors(projected,[actor.id]): _observe_floor(world,actor.id,observed)
	if quote.ok:
		var ticks: int=HospitalTransit._add(int(quote.travel_ticks),HospitalTransit.walking_ticks(space,actor,[],start.distance_to(exit)))
		if ticks<0: return {"ok":false,"status":"time_overflow","reason":"基准通行时间超出整数范围"}
		quote.travel_ticks=ticks
		quote.walking_distance+=start.distance_to(exit)
		if not distance_only: quote.path.push_front({"kind":"support_exit","floor_id":int(support.floor_id),"cell":support.patient_cell.duplicate()})
	return quote

# Structural choices read these original declarations and failure directions.
# Queue tickets, current cabin trips and remaining times do not deny a route.
func connection_basis(world: WorldState) -> Array:
	return _declarations(world).basis

func _connection_basis(world: WorldState) -> Array:
	var result: Array = []
	for id: String in world.ids("connectors"):
		var connection: Dictionary = world.facts.connectors[id]
		var cell: Array = connection.cell.duplicate()
		var footprint: Array = connection.footprint.duplicate()
		var anchor: Array = connection.anchor.duplicate()
		cell.make_read_only(); footprint.make_read_only(); anchor.make_read_only()
		var row: Array = [id,connection.definition_id,connection.first_floor,connection.last_floor,cell,footprint,anchor,HospitalTransit._lowering(connection)]
		row.make_read_only()
		result.append(row)
	result.make_read_only()
	return result

func _observe_floor(world: WorldState, actor_id: String, floor_id: int) -> void:
	var key: int = world.get_instance_id()
	if not _observed_floors.has(key) or _observed_floors[key].world.get_ref()!=world:
		for old: int in _observed_floors.keys():
			if _observed_floors[old].world.get_ref()==null: _observed_floors.erase(old)
		_observed_floors[key] = {"world":weakref(world),"tick":world.sim_tick,"actors":{}}
	elif int(_observed_floors[key].tick)!=world.sim_tick:
		_observed_floors[key].tick = world.sim_tick
		_observed_floors[key].actors.clear()
	_observed_floors[key].actors.get_or_add(actor_id,{})[floor_id] = true

func observed_floors(world: WorldState, actor_ids: Array) -> Array:
	var result: Dictionary = {}
	var record: Dictionary = _observed_floors.get(world.get_instance_id(),{})
	if not record.is_empty() and record.world.get_ref()==world and int(record.tick)==world.sim_tick:
		for id: String in actor_ids: result.merge(record.actors.get(id,{}))
	var floors: Array = result.keys()
	floors.sort()
	return floors

func routing_floor_basis(world: WorldState) -> Array:
	return _declarations(world).routing_floors

func destination_reason(world: WorldState, actor: Dictionary, floor_id: int, target: Vector2, members: Array = [], offsets: Dictionary = {}) -> String:
	if not members.is_empty():
		if not offsets.is_empty(): return "同行组只支持前后队列"
		var m: Dictionary = _convoy_query_movement(world,actor.id,members)
		var proxy: Dictionary = ConvoyTrail.proxy(world,m)
		var origin: Vector2=Vector2(target)+Vector2.ONE*float(m.convoy.shift)
		return structural_clearance(world,proxy,floor_id).position_reason(origin)
	var query: RouteClearance = structural_clearance(world,actor,floor_id,members,offsets)
	# Integer admission retains the existing graph predicate. A fractional
	# body can overlap a wall or fixture absent from its rounded neighbor.
	return query.reason(Vector2i(target)) if target==target.floor() else query.sweep_reason(target,target)

func structural_clearance(world: WorldState, actor: Dictionary, floor_id: int, members: Array = [], offsets: Dictionary = {}) -> RouteClearance:
	var allow_body_cache: bool=members.is_empty() and offsets.is_empty()
	if actor.has("_convoy_size") or members.size()==1 and members[0]==actor.id: members = []
	var query: RouteClearance = space._navigation.cached_static_geometry(space,world,floor_id,actor,allow_body_cache) if members.is_empty() else null
	if query==null:
		query=RouteClearance.new(space,world,actor,floor_id,members,offsets,false,space._navigation.floor_source(space,world,floor_id))
	return query

# This synchronous projection retains the original floor and connector owners.
# Only actors and adaptations differ. Share structural declarations and their
# floor lookups, while body compatibility and routes remain query-local.
func inherit_projection(world: WorldState, projected: WorldState) -> void:
	if world==projected or world.facts.connectors.is_empty(): return
	var original: Dictionary = _topology(world)
	_prune_topologies()
	var inherited: Dictionary = original.duplicate()
	inherited.world = weakref(projected)
	inherited.revision = projected.geometry_revision
	inherited.connectors = projected.facts.connectors
	inherited.connector_count = projected.facts.connectors.size()
	inherited.connector_revision = projected.fact_revision("connectors")
	inherited.availability_revision = projected.fact_revision("facility_availability")
	inherited.floor_source = projected.facts.floors.overrides
	_topologies[projected.get_instance_id()] = inherited
	space.query_counts["connector_topology_inherits"] = int(space.query_counts.get("connector_topology_inherits",0))+1

func _prune_topologies() -> void:
	for old: int in _topologies.keys():
		if _topologies[old].world.get_ref()==null: _topologies.erase(old)

func _declarations(world: WorldState) -> Dictionary:
	var key: int = world.get_instance_id()
	var cached: Dictionary = _topologies.get(key,{})
	var same_owner: bool = not cached.is_empty() and cached.world.get_ref()==world and is_same(cached.connectors,world.facts.connectors) and int(cached.connector_count)==world.facts.connectors.size() and is_same(cached.floor_source,world.facts.floors.overrides)
	var same_geometry: bool = same_owner and int(cached.revision)==world.geometry_revision
	var connector_revision: int = world.fact_revision("connectors")
	var availability_revision: int = world.fact_revision("facility_availability")
	if same_geometry and int(cached.connector_revision)==connector_revision and int(cached.availability_revision)==availability_revision: return cached
	var basis: Array = _connection_basis(world)
	if same_geometry and cached.basis==basis:
		# Unrelated equipment changes do not replace connector declarations.
		cached.connector_revision = connector_revision
		cached.availability_revision = availability_revision
		return cached
	_prune_topologies()
	var routing_floors: Array = world.facts.floors.overrides.keys()
	routing_floors.sort()
	routing_floors.make_read_only()
	cached = {"world":weakref(world),"revision":world.geometry_revision,"connectors":world.facts.connectors,"connector_count":world.facts.connectors.size(),"connector_revision":connector_revision,"availability_revision":availability_revision,"floor_source":world.facts.floors.overrides,"basis":basis,"routing_floors":routing_floors}
	_topologies[key] = cached
	return cached

func _topology(world: WorldState) -> Dictionary:
	var cached: Dictionary = _declarations(world)
	if cached.has("nodes"): return cached
	cached.merge({"ranges":{},"floors":{},"candidates":{},"nodes":{},"node_ids":["start","goal"],"stops":{},"extra_floors":{}})
	for floor_key: String in world.facts.floors.overrides: cached.candidates[int(floor_key)] = true
	var connector_ids: Array = world.ids("connectors")
	for id: String in connector_ids:
		var connection: Dictionary = world.facts.connectors[id]
		for floor_id: int in HospitalTransit.endpoints(connection): cached.candidates[floor_id] = true
		cached.ranges[id] = HospitalTransit.endpoints(connection)
	# Stable structural declarations are shared by every point query until a
	# topology revision. Only the queried source/target can add other floors.
	for id: String in connector_ids:
		var connection: Dictionary = world.facts.connectors[id]
		cached.stops[id] = HospitalTransit.routing_stops(connection,world,0,0,cached.candidates)
		var anchor: Vector2i = Vector2i(int(connection.anchor[0]),int(connection.anchor[1]))
		for floor_id: int in cached.stops[id]:
			var node_id: String = id+":"+str(floor_id)
			cached.nodes[node_id] = {"floor_id":floor_id,"cell":anchor}
			cached.node_ids.append(node_id)
	space.query_counts.connector_topology_builds += 1
	space.query_counts["connector_node_declarations"] = int(space.query_counts.get("connector_node_declarations",0))+cached.nodes.size()
	return cached

func _floor_connections(topology: Dictionary, floor_id: int) -> Array:
	if not topology.floors.has(floor_id):
		var ids: Array = []
		for id: String in topology.ranges:
			var interval: Array = topology.ranges[id]
			if floor_id>=int(interval[0]) and floor_id<=int(interval[1]): ids.append(id)
		ids.sort()
		topology.floors[floor_id] = ids
	return topology.floors[floor_id]

func _topology_floor_nodes(world: WorldState, topology: Dictionary, floor_id: int) -> Dictionary:
	if not topology.extra_floors.has(floor_id):
		var entry: Dictionary = {"nodes":{},"ids":[],"connectors":_floor_connections(topology,floor_id)}
		for id: String in entry.connectors:
			var connection: Dictionary = world.facts.connectors[id]
			var node_id: String = id+":"+str(floor_id)
			entry.nodes[node_id] = {"floor_id":floor_id,"cell":Vector2i(int(connection.anchor[0]),int(connection.anchor[1]))}
			entry.ids.append(node_id)
		topology.extra_floors[floor_id] = entry
		space.query_counts["connector_node_extensions"] = int(space.query_counts.get("connector_node_extensions",0))+entry.nodes.size()
	return topology.extra_floors[floor_id]

func _point_route(world: WorldState, actor: Dictionary, source_floor: int, start: Vector2i, target_floor: int, goal: Vector2i, members: Array, offsets: Dictionary, initial_ticks: int, distance_only: bool, route_filter: Dictionary = {}) -> Dictionary:
	var failure: Dictionary = {"ok":false,"status":"unreachable","reason":"没有身体、停层和运行方向均合法的竖向通路"}
	if source_floor==target_floor and not route_filter.has("ride"):
		var navigation: Dictionary = {}
		if route_filter.has("parked"):
			navigation = space._navigation.query_graphs(space,world,source_floor,actor,[],{}).duplicate()
			navigation.parked = route_filter.parked
		var direct: Dictionary = _floor_route(world,actor,source_floor,start,goal,members,offsets,true,navigation,true,distance_only)
		# A complete route on this floor takes priority over a lift shortcut.
		if direct.ok: return _finish_direct_walk(world,actor,members,start,goal,initial_ticks,distance_only,direct)
		failure = direct
		# A contractor whose work floor is reached waits there for access.
		if route_filter.get("live_ride",false) and actor.get("service_role","")=="mechanic" and world.facts.moves.get(actor.id,{}).has("owner_job_id"):
			return failure
	if route_filter.get("floor_only",false): return failure
	if route_filter.get("next_leg",false):
		return _next_transport_leg(world,actor,source_floor,start,target_floor,members,offsets,route_filter,failure)
	space.query_counts["transport_requests"] = int(space.query_counts.get("transport_requests",0))+1
	var nodes: Dictionary = {"start":{"floor_id":source_floor,"cell":start},"goal":{"floor_id":target_floor,"cell":goal}}
	var topology: Dictionary = _topology(world)
	var node_ids: Array = topology.node_ids
	if actor.has("_convoy_size"):
		for id: String in topology.nodes:
			var node: Dictionary = topology.nodes[id].duplicate()
			var cid: String = id.get_slice(":",0)
			var p: Dictionary = ConvoyPortal.plan(space,world,world.facts.connectors[cid],actor.id,members,world.facts.moves[actor.id].convoy)
			if p.get("ok",false):
				node.cell = Vector2i(ConvoyTrail.point(p.exit)+Vector2.ONE*float(world.facts.moves[actor.id].convoy.shift))
				node.convoy = ConvoyPortal.predict(world.facts.moves[actor.id].convoy,p,int(node.floor_id))
			nodes[id] = node
	var extra_stops: Dictionary = {}
	for floor_id: int in {source_floor:true,target_floor:true}:
		if topology.candidates.has(floor_id): continue
		var extra: Dictionary = _topology_floor_nodes(world,topology,floor_id)
		if extra.ids.is_empty(): continue
		if is_same(node_ids,topology.node_ids): node_ids = node_ids.duplicate()
		node_ids.append_array(extra.ids)
		for id: String in extra.nodes:
			var node: Dictionary = extra.nodes[id].duplicate()
			if actor.has("_convoy_size"):
				var cid: String = id.get_slice(":",0)
				var p: Dictionary = ConvoyPortal.plan(space,world,world.facts.connectors[cid],actor.id,members,world.facts.moves[actor.id].convoy)
				if p.get("ok",false):
					node.cell = Vector2i(ConvoyTrail.point(p.exit)+Vector2.ONE*float(world.facts.moves[actor.id].convoy.shift))
					node.convoy = ConvoyPortal.predict(world.facts.moves[actor.id].convoy,p,int(node.floor_id))
			nodes[id] = node
		for id: String in extra.connectors:
			if not extra_stops.has(id): extra_stops[id] = []
			extra_stops[id].append(floor_id)
	# Native vertex declarations reuse the topology; floor A* still runs only
	# when Boost settles a node and requests its business-defined outgoing edges.
	# Compatibility is independent of the destination. The existing sealed
	# read-only scope owns reuse for this exact actor and ordered member list.
	var compatible: Dictionary = space.read_view(world,"point_connector_fits:"+JSON.stringify([actor.id,members])+_route_filter_key(route_filter),func()->Dictionary:return {})
	var prepared: Dictionary = _connector_preparation(world,actor,members,offsets,distance_only,topology,extra_stops,route_filter)
	var context: Dictionary = {"route_filter":route_filter,"nodes":nodes,"stops":topology.stops,"extra_stops":extra_stops,"query_stops":{},"topology":topology,"connections":{},"compatible":compatible,"connector_prepared":prepared,"edges":{},"source_floor":source_floor,"target_floor":target_floor,"goal":goal,"members":members,"offsets":offsets,"distance_only":distance_only,"failure":failure}
	if distance_only and members.is_empty() and offsets.is_empty() and world.facts.connectors.size()==1:
		var connection: Dictionary = world.facts.connectors.values()[0]
		context.direct_lift_stops = space.content.definition("vertical_connectors",connection.definition_id).kind=="lift"
	# A complete single-ride trip is preferred for an ordinary walker. If
	# none reaches the goal, the full search still considers every transfer.
	var compare_direct: bool = world.facts.connectors.size()>1 or (context.get("direct_lift_stops",false) and not space.in_dynamic_route_query(world))
	if compare_direct and source_floor!=target_floor and not actor.has("_convoy_size"):
		var direct_crossing: Dictionary = _direct_crossing(world,actor,context,initial_ticks)
		if not direct_crossing.is_empty(): return direct_crossing
	var shared: Dictionary = _source_quote(world,actor,context,node_ids,initial_ticks)
	if not shared.is_empty(): return shared
	space.query_counts.transport_searches += 1
	var solved: Dictionary = PlatformArrivalMath.route_search({"nodes":node_ids,"start":"start","goal":"goal","initial_ticks":initial_ticks,"expand":_point_edges.bind(world,actor,context)})
	if solved.has("error"):
		return {"ok":false,"status":"navigation_failed","reason":str(solved.get("bottleneck",solved.error))}
	if solved.get("ok",false):
		var chain: Array = solved.nodes
		var chunks: Array = []
		var distance: float = 0.0
		# Retain the original reverse accumulation order for floating distances.
		for index: int in range(chain.size()-1,0,-1):
			var edge: Dictionary = context.edges[chain[index-1]][chain[index]]
			distance += float(edge.walking_distance)
			if not distance_only: chunks.push_front(edge.path)
		var result: Dictionary = {"ok":true,"status":"complete","reason":"","walking_distance":distance,"travel_ticks":int(solved.travel_ticks),"quoted_tick":world.sim_tick}
		if not distance_only:
			var path: Array = []
			# Returned executable segments belong to this journey. Connector
			# preparation remains immutable when a caller edits its own path.
			for chunk: Array in chunks: path.append_array(chunk.duplicate(true))
			result.path = path
		return result
	return failure

func _ends_with_ride(route: Dictionary) -> bool:
	var path: Array = route.get("path",[])
	return not path.is_empty() and path[-1].kind=="connector"

# Pick a car before calculating the walk to its landing.
func _next_transport_leg(world: WorldState, actor: Dictionary, floor_id: int, start: Vector2i, target: int, members: Array, offsets: Dictionary, filter: Dictionary, failure: Dictionary) -> Dictionary:
	var required: Dictionary = filter.get("ride",{})
	if not required.is_empty():
		var connection: Dictionary = world.facts.connectors.get(required.connector_id,{})
		if connection.is_empty() or required.from!=floor_id or not _can_ride(connection,floor_id,int(required.to)): return failure
		return _walk_to_ride(world,actor,start,members,offsets,required,connection,failure)

	var lifts: Array[String] = []
	var stairs: Array[String] = []
	var other_stairs: Array[String] = []
	for id: String in world.ids("connectors"):
		var connection: Dictionary = world.facts.connectors[id]
		if not HospitalTransit.has_stop(connection,floor_id) or connection.first_floor==connection.last_floor: continue
		if connection.has("passenger_groups"):
			if LiftController._service_blocked(connection) or bool(connection.get("pending_failure",false)): continue
			if bool(connection.get("failed",false)) and (floor_id==connection.first_floor or target>floor_id): continue
			lifts.append(id)
		elif floor_id!=target and HospitalTransit.has_stop(connection,floor_id+signi(target-floor_id)):
			stairs.append(id)
		else:
			other_stairs.append(id)

	if lifts.size()>1 and filter.get("live_ride",false):
		var movement: Dictionary = world.facts.moves[actor.id]
		if not movement.has("lift_pick"):
			movement.lift_pick = world.draw("lift",lifts.size())
		var first: int = int(movement.lift_pick)%lifts.size()
		lifts = lifts.slice(first)+lifts.slice(0,first)
	for id: String in lifts+stairs+other_stairs:
		var connection: Dictionary = world.facts.connectors[id]
		var stop: int = clampi(target,int(connection.first_floor),int(connection.last_floor))
		if stop==floor_id:
			stop = int(connection.first_floor) if floor_id>int(connection.first_floor) else int(connection.last_floor)
		if bool(connection.get("failed",false)): stop=mini(stop,floor_id-1)
		if not _can_ride(connection,floor_id,stop) or not HospitalTransit.fits(space,world,connection,actor.id,members).ok: continue
		var ride := {"kind":"connector","connector_id":id,"from":floor_id,"to":stop}
		var result: Dictionary = _walk_to_ride(world,actor,start,members,offsets,ride,connection,failure)
		if result.ok: return result
	return failure

func _walk_to_ride(world: WorldState, actor: Dictionary, start: Vector2i, members: Array, offsets: Dictionary, ride: Dictionary, connection: Dictionary, failure: Dictionary) -> Dictionary:
	var floor_id: int = int(ride.from)
	var anchor := Vector2i(int(connection.anchor[0]),int(connection.anchor[1]))
	var result: Dictionary = failure
	if connection.has("passenger_groups"):
		var direction: int = signi(int(ride.to)-floor_id)
		var layout: Dictionary=LiftLandingQueue.queue_layout(space,connection,floor_id,direction)
		for goal: Vector2i in PhysicalQueue.approach_cells(layout,Vector2(start),space.clearance(actor)):
			result = _floor_route(world,actor,floor_id,start,goal,members,offsets,true,{},true)
			if not result.ok and actor.has("_convoy_size"):
				result = _convoy_vacated_goal_route(world,actor.id,floor_id,start,goal,0)
			if result.ok:
				result.queue_approach=PhysicalQueue.area_destination(layout)
				break
	else:
		result = _floor_route(world,actor,floor_id,start,anchor,members,offsets,true,{},true)
	if not result.ok: return failure
	result.path.append(ride)
	result.travel_ticks = HospitalTransit.walking_ticks(space,actor,members,float(result.walking_distance))
	return result

func _finish_direct_walk(world: WorldState, actor: Dictionary, members: Array, start: Vector2i, goal: Vector2i, initial_ticks: int, distance_only: bool, direct: Dictionary) -> Dictionary:
	direct.travel_ticks = HospitalTransit._add(initial_ticks,HospitalTransit.walking_ticks(space,actor,members,float(direct.walking_distance)))
	if int(direct.travel_ticks)<0: return {"ok":false,"status":"time_overflow","reason":"基准通行时间超出整数范围"}
	if not world.facts.connectors.is_empty() and int(direct.walking_distance)!=absi(goal.x-start.x)+absi(goal.y-start.y): direct.walking_distance = float(direct.walking_distance)
	direct.quoted_tick = world.sim_tick
	if distance_only: direct.erase("path")
	return direct

func _can_ride(connection: Dictionary, from: int, to: int) -> bool:
	# Stairs have two adjacent stops by construction.
	return from!=to and mini(from,to)>=int(connection.first_floor) and maxi(from,to)<=int(connection.last_floor) and (to<from or not HospitalTransit._lowering(connection))

func _waiting_cost_basis(world: WorldState, actor_id: String, floor_id: int, bounds: Dictionary, prepare_source: bool = false) -> Dictionary:
	if not space.in_dynamic_route_query(world) or world.facts.connectors.size()>1: return {}
	var bases: Dictionary = space.read_view(world,"waiting_cost_bases",func()->Dictionary:return {})
	var floors: Dictionary = bases.get_or_add(actor_id,{})
	var retained: Dictionary = floors.get(floor_id,{})
	if prepare_source and not retained.is_empty() and retained.bounds==bounds: return retained.basis
	var owner: Dictionary = space.read_view(world,"point_journeys",func()->Dictionary:return {})
	var subjects: Dictionary = owner.get_or_add("subjects",{})
	if prepare_source and not subjects.has(actor_id): subjects[actor_id] = _prepare_route_subject(world,world.facts.actors[actor_id],[],{})
	var subject: Dictionary = subjects.get(actor_id,{})
	if subject.is_empty() or not str(subject.reason).is_empty(): return {}
	var actor: Dictionary = world.facts.actors[actor_id]
	var root: Vector2i = subject.start
	var prefix: int = int(subject.initial_ticks)
	if int(subject.floor_id)!=floor_id:
		if world.facts.connectors.size()!=1 or bounds.get("unknown",false) or bounds.get("landings",[]).size()!=1: return {}
		var connection: Dictionary = world.facts.connectors.values()[0]
		if space.content.definition("vertical_connectors",connection.definition_id).kind!="lift": return {}
		var landing: Dictionary = bounds.landings[0]
		root = Vector2i(int(connection.anchor[0]),int(connection.anchor[1]))
		if Vector2(landing.cell)!=Vector2(root): return {}
		# _entry_landings already issued this complete structural quote in the
		# same owner. It proves actual stop, direction, body and fractional stub.
		var quote_key: String = JSON.stringify([floor_id,connection.anchor,true],"",true,true)
		var quote: Dictionary = subject.get("journeys",{}).get(quote_key,{})
		if not quote.get("ok",false) or not quote.has("travel_ticks") or int(quote.travel_ticks)!=int(landing.ticks): return {}
		prefix = int(quote.travel_ticks)
	var basis: Dictionary = {"root":root,"prefix_ticks":prefix,"speed":float(space.content.balance.movement_speeds[str(space.clearance(actor))])}
	if prepare_source: floors[floor_id] = {"bounds":bounds.duplicate(true),"basis":basis}
	return basis

# A single connector cannot improve a same-floor walk by returning to its
# own anchor. A sole lift's complete landing quote already proves the entire
# cross-floor prefix. Only the final floor leg varies between waiting cells.
func waiting_travel_ticks(world: WorldState, actor_id: String, floor_id: int, point: Vector2i, bounds: Dictionary) -> Dictionary:
	var basis: Dictionary = _waiting_cost_basis(world,actor_id,floor_id,bounds,true)
	if basis.is_empty(): return {}
	var actor: Dictionary = world.facts.actors[actor_id]
	var leg: Dictionary = _floor_route(world,actor,floor_id,basis.root,point,[],{},true,{},true,true)
	space.query_counts["public_entry_leg_quotes"] = int(space.query_counts.get("public_entry_leg_quotes",0))+1
	if not leg.ok: return {"ready":true,"travel_ticks":-1}
	# The sealed single-actor basis already resolved this same walking speed.
	return {"ready":true,"travel_ticks":HospitalTransit._add(int(basis.prefix_ticks),ceili(float(leg.walking_distance)/float(basis.speed)/WorldState.TICK_SECONDS))}

func ready_waiting_cost_field(world: WorldState, actor_id: String, floor_id: int, bounds: Dictionary) -> Dictionary:
	var basis: Dictionary = _waiting_cost_basis(world,actor_id,floor_id,bounds)
	if basis.is_empty(): return {}
	var actor: Dictionary = world.facts.actors[actor_id]
	var field: Dictionary = space._navigation.ready_structural_field(space,world,floor_id,actor,basis.root)
	if not field.get("ready",false): return {}
	_observe_floor(world,actor_id,floor_id)
	space.query_counts["public_entry_field_preparations"] = int(space.query_counts.get("public_entry_field_preparations",0))+1
	return {"ready":true,"distances":field.distances,"prefix_ticks":basis.prefix_ticks,"speed":basis.speed}

# Use the existing boarding edges and finish legs. Equal complete costs keep
# the existing source connector order, without expanding intermediate stops.
func _direct_crossing(world: WorldState, actor: Dictionary, context: Dictionary, initial_ticks: int) -> Dictionary:
	var chosen: Dictionary = {}
	var distance_only: bool = context.distance_only
	var floor_id: int = context.target_floor
	var members: Array = context.members
	for edge: Dictionary in _point_edges("start",world,actor,context):
		var node: Dictionary = context.nodes.get(edge.to,context.topology.nodes.get(edge.to,{}))
		if int(node.floor_id)!=floor_id: continue
		var finish: Dictionary = _floor_route(world,actor,floor_id,node.cell,context.goal,members,context.offsets,true,{},true,distance_only)
		if not finish.ok: continue
		var walk: int = HospitalTransit.walking_ticks(space,actor,members,float(finish.walking_distance))
		var ticks: int = HospitalTransit._add(HospitalTransit._add(initial_ticks,int(edge.ticks)),walk)
		if ticks<0 or not chosen.is_empty() and ticks>=int(chosen.travel_ticks): continue
		var before: Dictionary = context.edges.start[edge.to]
		chosen = {"ok":true,"status":"complete","reason":"","walking_distance":float(before.walking_distance)+float(finish.walking_distance),"travel_ticks":ticks,"quoted_tick":world.sim_tick}
		if not distance_only:
			chosen.path = before.path.duplicate(true)
			chosen.path.append_array(finish.path.duplicate(true))
	return chosen

func _source_quote(world: WorldState, actor: Dictionary, context: Dictionary, node_ids: Array, initial_ticks: int) -> Dictionary:
	if not context.distance_only or not context.members.is_empty() or not context.offsets.is_empty() or not space.in_dynamic_route_query(world): return {}
	var owner: Dictionary = space.dynamic_transport_view(world,actor.id,[],{})
	var retained: Dictionary = owner.get("point_source_queries",{})
	if retained.is_empty() or not is_same(retained.topology,context.topology):
		retained = {"topology":context.topology,"variants":{}}
		owner.point_source_queries = retained
	var start: Vector2i = context.nodes.start.cell
	var key: String = JSON.stringify([context.source_floor,start.x,start.y,initial_ticks,context.extra_stops],"",true,true)+_route_filter_key(context.get("route_filter",{}))
	var source: Dictionary = retained.variants.get(key,{})
	if source.is_empty():
		# Preserve lazy single-goal work. Only a second distinct goal establishes
		# demand for a complete source tree inside this sealed candidate batch.
		retained.variants[key] = {"seen":true}
		return {}
	if not source.has("tree"):
		var common: Dictionary = context.duplicate()
		common.single_source = true
		common.direct_lift_stops = false
		if world.facts.connectors.size()==1:
			var connection: Dictionary = world.facts.connectors.values()[0]
			common.direct_lift_stops = space.content.definition("vertical_connectors",connection.definition_id).kind=="lift"
		common.edges = {}
		common.connections = {}
		common.query_stops = {}
		space.query_counts.transport_searches += 1
		space.query_counts["point_source_builds"] = int(space.query_counts.get("point_source_builds",0))+1
		source.tree = PlatformArrivalMath.route_search({"nodes":node_ids,"start":"start","goal":"goal","initial_ticks":initial_ticks,"single_source":true,"expand":_point_edges.bind(world,actor,common)})
		source.context = common
	else:
		space.query_counts["point_source_hits"] = int(space.query_counts.get("point_source_hits",0))+1
	var tree: Dictionary = source.tree
	if tree.has("error"): return {"ok":false,"status":"navigation_failed","reason":str(tree.get("bottleneck",tree.error))}
	var best: Dictionary = {}
	# The library's real settlement order includes zero-edge discoveries. A
	# globally sorted label list could pick a different equally short journey.
	for label: Dictionary in tree.settled:
		if not best.is_empty() and int(label.travel_ticks)>=int(best.ticks): break
		var id: String = str(label.id)
		if id=="start": continue
		var node: Dictionary = source.context.nodes.get(id,source.context.topology.nodes.get(id,{}))
		if int(node.floor_id)!=int(context.target_floor): continue
		var finish: Dictionary = _floor_route(world,actor,int(node.floor_id),node.cell,context.goal,[],{},true,{},true,true)
		space.query_counts["point_source_goal_legs"] = int(space.query_counts.get("point_source_goal_legs",0))+1
		if not finish.ok: continue
		var ticks: int = HospitalTransit._add(int(label.travel_ticks),HospitalTransit.walking_ticks(space,actor,[],float(finish.walking_distance)))
		if ticks>=0 and (best.is_empty() or ticks<int(best.ticks)): best = {"node":id,"ticks":ticks,"distance":float(finish.walking_distance)}
	if not best.is_empty():
		var distance: float = 0.0
		distance += float(best.distance)
		var current: String = str(best.node)
		while current!="start":
			var previous: String = str(tree.previous[current])
			distance += float(source.context.edges[previous][current].walking_distance)
			current = previous
		return {"ok":true,"status":"complete","reason":"","walking_distance":distance,"travel_ticks":int(best.ticks),"quoted_tick":world.sim_tick}
	return context.failure

func _connector_preparation(world: WorldState, actor: Dictionary, members: Array, offsets: Dictionary, distance_only: bool, topology: Dictionary, extra_stops: Dictionary, route_filter: Dictionary = {}) -> Dictionary:
	# This existing owner lasts only for one real, synchronous candidate batch;
	# ordinary queries outside a dynamic scope receive a fresh disposable view.
	var owner: Dictionary = space.dynamic_transport_view(world,actor.id,members,offsets)
	var retained: Dictionary = owner.get("point_connector_edges",{})
	if retained.is_empty() or not is_same(retained.topology,topology):
		retained = {"topology":topology,"variants":{}}
		owner.point_connector_edges = retained
	# A query can introduce source/target floors absent from the topology.
	# Its complete stop declaration and output mode define one expansion view.
	var variant: String = JSON.stringify([distance_only,extra_stops],"",true,true)+_route_filter_key(route_filter)
	return retained.variants.get_or_add(variant,{})

func _point_edges(id: String, world: WorldState, actor: Dictionary, context: Dictionary) -> Array:
	var node: Dictionary = context.nodes.get(id,context.topology.nodes.get(id,{}))
	var floor_id: int = int(node.floor_id)
	var target_floor: int = int(context.target_floor)
	var members: Array = context.members
	var offsets: Dictionary = context.offsets
	var distance_only: bool = bool(context.distance_only)
	var outgoing: Array = []
	var facts: Dictionary = {}
	if not context.get("single_source",false) and id!="start" and floor_id==target_floor:
		var finish: Dictionary = _floor_route(world,actor,target_floor,node.cell,context.goal,members,offsets,true,{},true,distance_only)
		if finish.ok:
			var ticks: int = HospitalTransit.walking_ticks(space,actor,members,float(finish.walking_distance))
			if ticks>=0:
				outgoing.append({"to":"goal","ticks":ticks})
				facts.goal = {"path":[] if distance_only else finish.path,"walking_distance":float(finish.walking_distance)}
	# The sole lift's start already offered every legal stop. Linear integer
	# travel and nonnegative boarding/alighting make another ride unhelpful.
	# A lazy goal query still consumes its complete target-floor finish above;
	# the common source tree has no target edge and retains only start edges.
	if context.get("direct_lift_stops",false) and id!="start":
		if not context.get("single_source",false): space.query_counts["point_cost_lift_arrival_prunes"] = int(space.query_counts.get("point_cost_lift_arrival_prunes",0))+1
		context.edges[id] = facts
		return outgoing
	var prepared: Dictionary = context.get("connector_prepared",{}).get_or_add(floor_id,{})
	var connectors: Dictionary = prepared.get(node.cell,{})
	if connectors.is_empty():
		connectors = _connector_edges(world,actor,context,node)
		prepared[node.cell] = connectors
		space.query_counts["connector_edge_builds"] = int(space.query_counts.get("connector_edge_builds",0))+1
	else:
		space.query_counts["connector_edge_hits"] = int(space.query_counts.get("connector_edge_hits",0))+1
	# Goal is target-dependent and remains first. The cached arrays contain no
	# goal edge and are only read while composing this query's private result.
	outgoing.append_array(connectors.outgoing)
	facts.merge(connectors.facts)
	context.edges[id] = facts
	return outgoing

func _connector_edges(world: WorldState, actor: Dictionary, context: Dictionary, node: Dictionary) -> Dictionary:
	var floor_id: int = int(node.floor_id)
	var members: Array = context.members
	var offsets: Dictionary = context.offsets
	var distance_only: bool = bool(context.distance_only)
	var outgoing: Array = []
	var facts: Dictionary = {}
	if not context.connections.has(floor_id):
		context.connections[floor_id] = []
		for connector_id: String in _floor_connections(context.topology,floor_id):
			space.query_counts.candidate_connections += 1
			var connection: Dictionary = world.facts.connectors[connector_id]
			if not HospitalTransit.has_stop(connection,floor_id): continue
			if not context.compatible.has(connector_id): context.compatible[connector_id] = HospitalTransit.fits(space,world,connection,actor.id,members).ok
			if context.compatible[connector_id]: context.connections[floor_id].append(connector_id)
	for connector_id: String in context.connections[floor_id]:
		var connection: Dictionary = world.facts.connectors[connector_id]
		var anchor: Vector2i = Vector2i(int(connection.anchor[0]),int(connection.anchor[1]))
		var portal: Dictionary = {}
		if actor.has("_convoy_size") and space.content.definition("vertical_connectors",connection.definition_id).kind!="stairs":
			portal = ConvoyPortal.plan(space,world,connection,actor.id,members,world.facts.moves[actor.id].convoy)
			if not portal.get("ok",false): continue
			anchor = Vector2i(ConvoyTrail.point(portal.entry)+Vector2.ONE*float(world.facts.moves[actor.id].convoy.shift))
		var before: Dictionary = _convoy_portal_approach(world,actor,floor_id,node,portal) if not portal.is_empty() else _floor_route(world,actor,floor_id,node.cell,anchor,members,offsets,true,{},true,distance_only)
		if not before.ok: continue
		var definition: Dictionary = space.content.definition("vertical_connectors",connection.definition_id)
		var walking: int = HospitalTransit.walking_ticks(space,actor,members,float(before.walking_distance))
		var boarding: int = HospitalTransit._boarding(definition)
		var alighting: int = HospitalTransit._alighting(definition)
		var destinations: Array = context.stops[connector_id]
		if context.extra_stops.has(connector_id):
			if not context.query_stops.has(connector_id):
				context.query_stops[connector_id] = destinations.duplicate()
				context.query_stops[connector_id].append_array(context.extra_stops[connector_id])
				context.query_stops[connector_id].sort()
			destinations = context.query_stops[connector_id]
		for destination: int in destinations:
			if destination==floor_id or definition.kind=="stairs" and absi(destination-floor_id)!=1: continue
			if HospitalTransit._lowering(connection) and destination>=floor_id: continue
			var travel: int = HospitalTransit._travel_ticks(space,connection,floor_id,destination)
			var ticks: int = HospitalTransit._add(walking,HospitalTransit._add(boarding,HospitalTransit._add(travel,alighting)))
			if ticks<0: continue
			var next: String = connector_id+":"+str(destination)
			var path: Array = [] if distance_only else before.path.duplicate()
			if not distance_only: path.append({"kind":"connector","connector_id":connector_id,"from":floor_id,"to":destination})
			outgoing.append({"to":next,"ticks":ticks})
			facts[next] = {"path":path,"walking_distance":float(before.walking_distance)}
	return {"outgoing":outgoing,"facts":facts}

func _floor_route(world: WorldState, actor: Dictionary, floor_id: int, start: Vector2i, goal: Vector2i, members: Array = [], offsets: Dictionary = {}, ignore_people: bool = false, navigation: Dictionary = {}, structural_only: bool = false, cost_only: bool = false) -> Dictionary:
	if actor.has("_convoy_size"):
		members = []
		offsets = {}
	_observe_floor(world,str(actor.id),floor_id)
	var routes: Dictionary = {}
	var key: Variant = ""
	var prepared_fields: Dictionary = {}
	var cacheable: bool = false
	if navigation.is_empty() and structural_only and ignore_people and cost_only and members.is_empty() and offsets.is_empty() and space.in_dynamic_route_query(world):
		# Body and mode are fixed by this sealed real-candidate batch. Keep the
		# complete endpoint result without serializing that same body per goal.
		var owner: Dictionary = space._navigation.structural_cost_view(space,world)
		if get_script()==load("res://game/building/hospital_navigation.gd") and space.get_script()==load("res://game/building/hospital_space.gd") and space._navigation.get_script()==load("res://game/building/navigation_cache.gd") and actor.get("posture","standing")=="standing" and not actor.has("_convoy_size") and is_same(actor,world.facts.actors.get(actor.id,{})):
			prepared_fields = owner.prepared.get(str(actor.id),{}).get(floor_id,{})
		var floors: Dictionary = owner.actors.get_or_add(str(actor.id),{})
		routes = floors.get_or_add(floor_id,{})
		key = Vector4i(start.x,start.y,goal.x,goal.y)
		cacheable = true
	elif navigation.is_empty() and not space._route_queries.is_empty() and space._route_queries.back().world==world and (ignore_people or space._route_queries.back().get("dynamic",false)):
		routes = space._route_queries.back().routes
		var identity: Variant = actor.id
		if not space._route_queries.back().reference.is_empty() and members.is_empty() and offsets.is_empty():
			identity = [] if structural_only else RouteClearance.reservation_exemptions(world,actor.id,floor_id,space)
		key = JSON.stringify([identity,floor_id,start.x,start.y,goal.x,goal.y,members,offsets,ignore_people,structural_only,cost_only,_route_envelope(world,actor,members,offsets)])
		cacheable = true
	if cacheable and routes.has(key):
		space.query_counts.floor_route_hits += 1
		return routes[key].duplicate(true)
	space.query_counts.floor_route_builds += 1
	var borrowed_field: Dictionary = prepared_fields.get(start,{})
	if not borrowed_field.is_empty():
		# Explicit preparation already acquired this source/body/root inside
		# the same sealed batch. Keep the installed immutable record itself;
		# unrelated projection queries cannot replace this borrowed value.
		var field_result: Dictionary = space._navigation.field_distance_result(borrowed_field,floor_id,start,goal,false,true)
		if borrowed_field.get("native_batch",false): space.query_counts["native_field_hits"] = int(space.query_counts.get("native_field_hits",0))+1
		space.query_counts["distance_field_hits"] = int(space.query_counts.get("distance_field_hits",0))+1
		var borrowed_result: Dictionary = {"ok":bool(field_result.ok),"status":"complete" if field_result.ok else "unreachable","reason":field_result.get("reason","")}
		if field_result.ok: borrowed_result["walking_distance"] = int(field_result.distance)
		routes[key] = borrowed_result.duplicate(true)
		return borrowed_result
	var fresh_structural_graph: bool = structural_only and navigation.is_empty()
	if navigation.is_empty():
		navigation = space._navigation.query_graphs(space,world,floor_id,actor,members,offsets)
	var graph: FloorNavigation = navigation.graph
	var query: RouteClearance
	if structural_only: query = graph.geometry
	elif navigation.has("query"): query = navigation.query
	elif navigation.has("member_geometries"):
		query = RouteClearance.new(space,world,actor,floor_id,members,offsets,true,graph.geometry.source,graph.geometry,navigation.member_geometries)
	else: query = space._navigation.clearance(space,world,floor_id,actor) if members.is_empty() else RouteClearance.new(space,world,actor,floor_id,members,offsets,true,graph.geometry.source)
	var people: Callable = Callable()
	var convoy_start: bool = actor.has("_convoy_size") and actor.location.kind=="floor" and int(actor.location.floor_id)==floor_id and start==Vector2i(ConvoyTrail.point(actor.location.cell).round())
	if convoy_start:
		# One search uses a fixed departure trail. Each candidate edge
		# checks its own sweep against the same retained tail.
		var unit: Dictionary = world.facts.moves.get(actor.id,{})
		var forward: Vector2 = Vector2.ZERO
		var envelope: Vector2 = Vector2.ZERO
		var tail: Array[Rect2] = []
		if unit.has("convoy") and unit.members.size()>1:
			var convoy: Dictionary = unit.convoy
			var prefix: Array = convoy.points.duplicate()
			if prefix.size()>1: forward = ConvoyTrail.point(prefix[-1])-ConvoyTrail.point(prefix[-2])
			prefix.reverse()
			prefix = ConvoyTrail.drop(prefix,float(convoy.spacing))
			prefix.reverse()
			tail = ConvoyTrail.regions(convoy,prefix)
			envelope = Vector2.ONE*int(convoy.size)
		people = func(from_cell: Vector2i,to_cell: Vector2i) -> bool:
			if to_cell==goal and actor.has("_convoy_goal_direction") and Vector2(to_cell-from_cell).dot(actor._convoy_goal_direction)<0.99999: return false
			if from_cell==start and Vector2(to_cell-from_cell).dot(forward)<-0.00001: return false
			if not tail.is_empty():
				var swept: Rect2 = Rect2(Vector2(from_cell),envelope).merge(Rect2(Vector2(to_cell),envelope))
				for region: Rect2 in tail:
					if swept.intersects(region,false): return false
			return true
	if navigation.has("parked"):
		var tail_clear := people
		var size := Vector2.ONE*int(actor._convoy_size)
		people = func(from_cell: Vector2i,to_cell: Vector2i) -> bool:
			if tail_clear.is_valid() and not tail_clear.call(from_cell,to_cell): return false
			var swept := Rect2(Vector2(from_cell),size).merge(Rect2(Vector2(to_cell),size))
			for body: Rect2 in navigation.parked:
				if swept.intersects(body,false): return false
			return true
	var result: Dictionary
	var repeated: Dictionary = {}
	if not convoy_start and cost_only and ignore_people and members.is_empty() and offsets.is_empty() and not navigation.has("query") and not navigation.get("overlay",false) and navigation.bases.is_empty() and navigation.shifts.is_empty():
		# The structural graph was acquired above in this same invocation. No
		# intervening query can refresh it; dynamic clearance keeps its own path.
		repeated = space._navigation.forward_distance(space,world,floor_id,actor,start,goal,structural_only,graph if fresh_structural_graph else null)
		if structural_only and not repeated.get("ready",false):
			space.query_counts["structural_reverse_field_lookups"] = int(space.query_counts.get("structural_reverse_field_lookups",0))+1
			var reverse: Dictionary = space._navigation.reverse_structural_distance(space,world,floor_id,actor,start,goal,graph if fresh_structural_graph else null)
			# Failed fields retain the original cached/A* result and failure schema.
			if reverse.get("ready",false) and reverse.get("ok",false):
				repeated = reverse
				space.query_counts["structural_reverse_field_hits"] = int(space.query_counts.get("structural_reverse_field_hits",0))+1
	if repeated.get("ready",false):
		space.query_counts["distance_field_hits"] = int(space.query_counts.get("distance_field_hits",0))+1
		result = {"ok":bool(repeated.ok),"status":"complete" if repeated.ok else "unreachable","reason":repeated.get("reason","")}
		# Cost fields and complete searches expose the same failure shape.
		if repeated.ok: result["walking_distance"] = int(repeated.distance)
	elif not convoy_start and not structural_only and members.is_empty() and offsets.is_empty() and not navigation.has("query") and not navigation.get("overlay",false) and navigation.bases.is_empty() and navigation.shifts.is_empty() and not query.has_reservations():
		# A live single-body query with no unauthorized facility regions has
		# exactly the graph's static clearance. Reuse its loading-time path;
		# the ordinary people/door-reservation validation below remains live.
		# Queries with reservations retain their original search and tie order.
		result = space._navigation.cached_floor_path(space,world,floor_id,actor,graph,graph.geometry,start,goal,cost_only)
	elif not convoy_start and (structural_only or not space._route_queries.is_empty() and space._route_queries.back().world==world) and members.is_empty() and offsets.is_empty() and not navigation.has("query") and not navigation.get("overlay",false) and navigation.bases.is_empty() and navigation.shifts.is_empty():
		# Actual dispatch has no read-only query scope. Its pure static floor
		# leg can still reuse the resident body/floor/endpoint cache, including
		# lift landings to guidance desks. Live reservations and collisions
		# remain owned by movement; local dynamic replans keep their old scope.
		result = space._navigation.cached_floor_path(space,world,floor_id,actor,graph,query,start,goal,cost_only)
	else:
		result = graph.find_path(start,goal,query,people,navigation.bases,navigation.shifts,bool(navigation.get("overlay",false)),cost_only)
	if result.ok and not cost_only:
		space.query_counts.materialized_floor_cells += result.cells.size()
		var path: Array = []
		for cell: Array in result.cells:
			path.append({"kind":"floor","floor_id":floor_id,"cell":cell})
		result.path = path
		result.erase("cells")
	if cacheable:
		routes[key] = result.duplicate(true)
	return result

func boarding_floor_route(world: WorldState, actor: Dictionary, floor_id: int, cell: Array, car: Dictionary) -> Dictionary:
	var origin := ConvoyTrail.point(actor.location.cell)
	var target := ConvoyTrail.point(cell)
	# Step out of the waiting row toward the door before walking along its face.
	# Passing people is still resolved by the movement sweep at every step.
	var normal := LiftLandingQueue._normal(car)
	var walk := _grid_stub(world,actor,floor_id,origin,target,false,normal.y!=0)
	var detour: Array = []
	if not walk.ok:
		# A wall across both direct turns requires the floor graph. Attach to a
		# reachable corner of the starting cell, preferring the doorward side.
		var corners: Array[Vector2] = []
		for x: float in [floorf(origin.x),ceilf(origin.x)]:
			for y: float in [floorf(origin.y),ceilf(origin.y)]:
				var corner := Vector2(x,y)
				if not corner in corners: corners.append(corner)
		corners.sort_custom(func(a:Vector2,b:Vector2)->bool: return a.distance_squared_to(target)<b.distance_squared_to(target))
		for corner: Vector2 in corners:
			var prefix := _grid_stub(world,actor,floor_id,origin,corner,true,normal.y!=0)
			if not prefix.ok: continue
			var route := _floor_route(world,actor,floor_id,Vector2i(corner),Vector2i(target))
			if not route.ok: continue
			walk=prefix
			walk.distance+=route.walking_distance
			walk.ticks+=HospitalTransit.walking_ticks(space,actor,[],float(route.walking_distance))
			detour=route.path
			break
		if not walk.ok: return walk
	var path: Array = []
	for point: Array in walk.points: path.append({"kind":"floor","floor_id":floor_id,"cell":point})
	path.append_array(detour)
	return {"ok":true,"path":path,"walking_distance":walk.distance,"travel_ticks":walk.ticks}

func exact_floor_route(world: WorldState, actor: Dictionary, floor_id: int, cell: Array, members: Array = [], offsets: Dictionary = {}, structural_only: bool = false) -> Dictionary:
	var start: Vector2i = Vector2i(roundi(actor.location.cell[0]),roundi(actor.location.cell[1]))
	var goal: Vector2i = Vector2i(roundi(cell[0]),roundi(cell[1]))
	var actual: Vector2 = Vector2(float(actor.location.cell[0]),float(actor.location.cell[1]))
	var target: Vector2 = Vector2(float(cell[0]),float(cell[1]))
	# A nearby fractional goal can already have a clear direct connection.
	# Snapping both ends to grid nodes can send the walker through the next
	# occupied place in a physical queue.
	if actor.get("posture","standing")=="standing" and (members.is_empty() or members==[actor.id]) and offsets.is_empty() and (actual!=Vector2(start) or target!=Vector2(goal)) and actual.distance_squared_to(target)<=64.0:
		var direct: Dictionary = _grid_stub(world,actor,floor_id,actual,target,true)
		if direct.ok:
			var path: Array = []
			for point: Array in direct.points: path.append({"kind":"floor","floor_id":floor_id,"cell":point})
			var local: Dictionary = {"ok":true,"path":path,"walking_distance":direct.distance,"travel_ticks":direct.ticks}
			_observe_floor(world,str(actor.id),floor_id)
			_record_floor_proof(world,actor,floor_id,floor_id,cell,local)
			return local
	# Ordinary destinations use the same structural contract as cross-floor
	# journeys. Local waypoints retain current reservation filtering.
	var quote: Dictionary = _floor_route(world,actor,floor_id,start,goal,members,offsets,true,{},true) if structural_only else space._floor_route(world,actor,floor_id,start,goal,members,offsets)
	if not quote.ok: return quote
	var query: RouteClearance = structural_clearance(world,actor,floor_id,members,offsets)
	var reason: String = query.sweep_reason(actual,Vector2(start))
	if reason.is_empty(): reason = query.sweep_reason(Vector2(goal),target)
	if not reason.is_empty(): return {"ok":false,"reason":reason}
	if actual!=Vector2(start): quote.path.push_front({"kind":"floor","floor_id":floor_id,"cell":[start.x,start.y]})
	if target!=Vector2(goal): quote.path.append({"kind":"floor","floor_id":floor_id,"cell":cell.duplicate()})
	if (members.is_empty() or members==[actor.id]) and offsets.is_empty():
		_record_floor_proof(world,actor,floor_id,floor_id,cell,quote)
	return quote

func _record_floor_proof(world: WorldState, actor: Dictionary, floor_id: int, target_floor: int, target: Array, quote: Dictionary) -> void:
	# A substituted planner may return a path without the standard graph proof.
	if str(get_script().resource_path)!="res://game/building/hospital_navigation.gd" or str(space.get_script().resource_path)!="res://game/building/hospital_space.gd" or actor.has("_convoy_size"): return
	var connector_id: String = ""
	var connection_basis: Variant = null
	if _ends_with_ride(quote):
		connector_id = quote.path[-1].connector_id
		connection_basis = HospitalTransit.route_basis(world.facts.connectors[connector_id])
	quote.static_proof = {"world":weakref(world),"floor":floor_id,"version":space._navigation.floor_static_version(space,world,floor_id),"body":route_body_basis(actor),"origin":ConvoyTrail.point(actor.location.cell),"target_floor":target_floor,"target":target.duplicate(),"path":quote.path.duplicate(true),"connector_id":connector_id,"connection_basis":connection_basis}

func route_body_basis(actor: Dictionary) -> Array:
	var body: Dictionary = space.body(actor)
	var posture: String = actor.get("posture","standing")
	if posture=="lying": return [float(body.width_m),float(body.height_m),actor.get("support_facility_id","")]
	return [float(body.width_m),float(body.depth_m)]

func route_body_matches(actor: Dictionary, basis: Array) -> bool:
	var body: Dictionary = space.body(actor)
	if actor.get("posture","standing")=="lying":
		return basis.size()==3 and basis[0]==float(body.width_m) and basis[1]==float(body.height_m) and basis[2]==actor.get("support_facility_id","")
	return basis.size()==2 and basis[0]==float(body.width_m) and basis[1]==float(body.depth_m)

func _route_envelope(world: WorldState, actor: Dictionary, members: Array, offsets: Dictionary) -> Array:
	var result: Array = [[route_body_basis(actor),float(actor.get("facing",0.0)),[0,0]]]
	for member_id: String in members:
		if member_id==actor.id: continue
		var member: Dictionary = world.facts.actors[member_id]
		result.append([route_body_basis(member),float(member.get("facing",0.0)),offsets[member_id]])
	return result


# Group queries have a single traversal envelope. A read-only projection gives
# transit access to the same queue definition before actual gathering completes.
func _convoy_query_movement(world: WorldState, primary: String, members: Array) -> Dictionary:
	var existing: Dictionary = world.facts.moves.get(primary,{})
	if existing.has("convoy") and existing.members==members: return existing
	# A legal, physically assembled queue already owns its real direction and
	# spacing even before a move is requested. Do not invent an eastbound tail
	# for its read-only quote. Unassembled planning retains a pure projection.
	var assembled: Dictionary = ConvoyTrail.create(space,world,primary,members)
	if assembled.ok: return {"actor_id":primary,"members":members.duplicate(),"convoy":assembled.convoy}
	var form: Dictionary = ConvoyTrail.formation(space,world,primary,members)
	var head: Vector2 = ConvoyTrail.point(world.facts.actors[primary].location.cell)
	var tail: Vector2 = head-Vector2.RIGHT*float(form.spacing)*(members.size()-1)
	return {"actor_id":primary,"members":members.duplicate(),"convoy":{"version":1,"points":[[tail.x,tail.y],[head.x,head.y]] if members.size()>1 else [[head.x,head.y]],"spacing":form.spacing,"size":form.size,"centers":form.centers,"floor_id":int(world.facts.actors[primary].location.floor_id),"shift":form.shift}}

func _convoy_route_result(world: WorldState, primary: String, floor_id: int, target: Array, members: Array, offsets: Dictionary, cost_only: bool, route_filter: Dictionary = {}) -> Dictionary:
	if not offsets.is_empty(): return {"ok":false,"status":"unreachable","reason":"同行组只支持前后队列"}
	if members.is_empty() or members[0]!=primary: return {"ok":false,"status":"unreachable","reason":"队列首位必须是队长"}
	var seen: Dictionary = {}
	for id: String in members:
		if not world.facts.actors.has(id) or seen.has(id): return {"ok":false,"status":"unreachable","reason":"队列成员无效"}
		seen[id] = true
	if world.facts.actors[primary].location.kind!="floor": return {"ok":false,"status":"unavailable","reason":"等待队长真实落地"}
	var m: Dictionary = _convoy_query_movement(world,primary,members)
	var projected: WorldState = world
	# An already published convoy needs no second world. Its proxy must
	# still stay separate from a query scope for the ordinary leader body.
	var scoped: bool = not space._route_queries.is_empty() and space._route_queries.back().world==world
	if scoped or not is_same(world.facts.moves.get(primary),m):
		var facts: Dictionary = world.facts.duplicate()
		facts.moves = world.facts.moves.duplicate()
		facts.moves[primary] = m
		projected = WorldState.new(facts)
		space.prepare_projection(world,projected)
	var proxy: Dictionary = ConvoyTrail.proxy(projected,m)
	var shift: Vector2 = Vector2.ONE*float(m.convoy.shift)
	var actual: Vector2 = ConvoyTrail.point(proxy.location.cell)
	var goal_actual: Vector2 = ConvoyTrail.point(target)+shift
	var start: Vector2i = Vector2i(actual.round())
	if m.convoy.points.size()>1:
		var forward: Vector2 = ConvoyTrail.point(m.convoy.points[-1])-ConvoyTrail.point(m.convoy.points[-2])
		if forward.x>0: start.x=ceili(actual.x)
		elif forward.x<0: start.x=floori(actual.x)
		if forward.y>0: start.y=ceili(actual.y)
		elif forward.y<0: start.y=floori(actual.y)
	var goal: Vector2i = Vector2i(floori(goal_actual.x) if goal_actual.x>=actual.x else ceili(goal_actual.x),floori(goal_actual.y) if goal_actual.y>=actual.y else ceili(goal_actual.y))
	var entry: Dictionary = _convoy_grid_departure(projected,proxy,m,actual,start,shift)
	if not entry.ok: return {"ok":false,"status":"unreachable","reason":entry.reason}
	start=entry.cell
	var exit: Dictionary = {"ok":true,"points":[],"ticks":0,"distance":0.0}
	if not route_filter.get("next_leg",false) or int(proxy.location.floor_id)==floor_id:
		exit = _convoy_grid_stub(projected,proxy,floor_id,Vector2(goal),goal_actual)
	if not exit.ok: return {"ok":false,"status":"unreachable","reason":exit.reason}
	if not entry.points.is_empty():
		# The route graph begins after the real fractional prefix. Portal
		# alignment and own-tail proofs must start from that predicted trail,
		# not from the unadvanced fractional head in the caller's world.
		var trial: Dictionary = m.convoy.duplicate()
		trial.points = entry.trail
		projected = _convoy_route_projection(projected,m,trial,int(proxy.location.floor_id),Vector2(start)-shift)
		space.prepare_projection(world,projected)
		proxy = ConvoyTrail.proxy(projected,projected.facts.moves[primary])
	var result: Dictionary = _point_route(projected,proxy,int(proxy.location.floor_id),start,floor_id,goal,members,{},int(entry.ticks),cost_only,route_filter)
	if not result.get("ok",false) and not route_filter.has("parked") and int(proxy.location.floor_id)==floor_id:
		var detour: Dictionary = _convoy_vacated_goal_route(projected,m.actor_id,floor_id,start,goal,int(entry.ticks))
		if detour.get("ok",false): result = detour
	if result.get("ok",false):
		if route_filter.get("next_leg",false) and _ends_with_ride(result): exit = {"points":[],"ticks":0,"distance":0.0}
		if not cost_only:
			var prefix: Array = []
			for point: Array in entry.points: prefix.append({"kind":"floor","floor_id":int(proxy.location.floor_id),"cell":point})
			prefix.append_array(result.path)
			for point: Array in exit.points: prefix.append({"kind":"floor","floor_id":floor_id,"cell":point})
			result.path = prefix
			for segment: Dictionary in result.path:
				if segment.kind=="floor": segment.cell = [float(segment.cell[0])-shift.x,float(segment.cell[1])-shift.y]
		result.walking_distance += float(entry.distance)+float(exit.distance)
		result.travel_ticks = HospitalTransit._add(int(result.travel_ticks),int(exit.ticks))
		if cost_only: result.erase("path")
	return result

func _convoy_grid_departure(world: WorldState, proxy: Dictionary, movement: Dictionary, actual: Vector2, start: Vector2i, shift: Vector2) -> Dictionary:
	var floor_id: int = int(proxy.location.floor_id)
	var convoy: Dictionary = movement.convoy
	var entry: Dictionary = _convoy_grid_stub(world,proxy,floor_id,actual,Vector2(start))
	if entry.ok:
		entry.cell=start
		if entry.points.is_empty(): return entry
		var path: Array = []
		for point: Array in entry.points: path.append({"kind":"floor","floor_id":floor_id,"cell":point})
		var prediction: Dictionary = _convoy_predict_floor_path(convoy,path,shift)
		if prediction.ok:
			entry.trail=prediction.points
			return entry
		entry=prediction
	# At a bend, the nominal grid entry can point into the party's own
	# trail. Join from a neighboring node through real, safe floor segments.
	var reach: int = int(convoy.size)+1
	var geometry: RouteClearance = structural_clearance(world,proxy,floor_id)
	for offset: Vector2i in [Vector2i.ZERO,Vector2i.RIGHT,Vector2i.LEFT,Vector2i.DOWN,Vector2i.UP]:
		var node: Vector2i = start+offset*reach
		var approach: Dictionary = _convoy_portal_stub(geometry,convoy,floor_id,actual,Vector2(node),shift)
		if not approach.ok: continue
		var points: Array = []
		var ticks: int = 0
		var origin: Vector2 = actual
		for step: Dictionary in approach.path:
			var point: Vector2 = ConvoyTrail.point(step.cell)
			points.append(step.cell)
			ticks=HospitalTransit._add(ticks,HospitalTransit.walking_ticks(space,proxy,[],origin.distance_to(point)))
			origin=point
		return {"ok":true,"cell":node,"points":points,"trail":approach.points,"distance":approach.distance,"ticks":ticks}
	return entry

func convoy_local_route(world: WorldState, movement: Dictionary, floor_id: int, target: Array, parked: Array[Rect2] = []) -> Dictionary:
	var filter := {"floor_only":true}
	if not parked.is_empty(): filter.parked = parked
	return _convoy_route_result(world,movement.actor_id,floor_id,target,movement.members,{},false,filter)

# Fractional endpoints join the integer route through real orthogonal legs.
# Each short floor leg consumes its actual number of fixed movement steps.
func _convoy_grid_stub(world: WorldState, actor: Dictionary, floor_id: int, start: Vector2, end: Vector2) -> Dictionary:
	var result: Dictionary = _grid_stub(world,actor,floor_id,start,end)
	if not result.ok: result.reason = "队列分数坐标没有安全的正交接入段"
	return result

func _grid_stub(world: WorldState, actor: Dictionary, floor_id: int, start: Vector2, end: Vector2, avoid_people: bool = false, vertical_first: bool = false) -> Dictionary:
	if start==end: return {"ok":true,"points":[],"distance":0.0,"ticks":0}
	var query: RouteClearance = structural_clearance(world,actor,floor_id)
	var corners: Array[Vector2] = [Vector2(end.x,start.y),Vector2(start.x,end.y)]
	if vertical_first: corners.reverse()
	for corner: Vector2 in corners:
		var current: Vector2 = start
		var points: Array = []
		var distance: float = 0.0
		var ticks: int = 0
		var reason: String = ""
		for next: Vector2 in [corner,end]:
			if current==next: continue
			reason = query.sweep_reason(current,next)
			if not reason.is_empty(): break
			if avoid_people:
				var direction: Vector2 = next-current
				var facing: float = atan2(direction.x,direction.y)
				var sweep: Rect2 = space._actor_rect(actor,current,facing).merge(space._actor_rect(actor,next,facing))
				if not space._dynamic_clear(world,actor.id,floor_id,sweep):
					reason = "当前通路有人占用"
					break
			var length: float = current.distance_to(next)
			distance += length
			ticks += HospitalTransit.walking_ticks(space,actor,[],length)
			points.append([next.x,next.y])
			current = next
		if reason.is_empty(): return {"ok":true,"points":points,"distance":distance,"ticks":ticks}
	return {"ok":false,"reason":"分数坐标没有安全的正交接入段"}

# Admission requires the entire tail to be aligned, not just the head at a
# coordinate. Walk from the outer approach point through one real straight
# tail-length prefix. Pure trail prediction rejects a folded approach before
# it becomes an accepted journey; the two side alternatives are ordinary
# geometric detours with no queue priority or teleportation rule.
func _convoy_portal_approach(world: WorldState, actor: Dictionary, floor_id: int, node: Dictionary, portal: Dictionary) -> Dictionary:
	# Only structural geometry and immutable trail geometry enter this quote.
	# Dynamic people remain checked by each actual movement sweep.
	var movement: Dictionary=world.facts.moves[actor.id]
	var key: String=JSON.stringify([space._navigation.floor_static_version(space,world,floor_id),floor_id,actor.id,node.get("convoy",movement.convoy),node.cell,portal.entry,portal.egress,portal.inward],"",true,true)
	var cache: Dictionary=space.get_meta("convoy_portal_approach_cache",{})
	if cache.has(key): return cache[key].duplicate(true)
	var result: Dictionary=_convoy_portal_approach_uncached(world,actor,floor_id,node,portal)
	cache[key]=result.duplicate(true);space.set_meta("convoy_portal_approach_cache",cache)
	return result

func _convoy_portal_approach_uncached(world: WorldState, actor: Dictionary, floor_id: int, node: Dictionary, portal: Dictionary) -> Dictionary:
	var original: Dictionary = world.facts.moves[actor.id]
	var seed: Dictionary = node.get("convoy",original.convoy).duplicate(true)
	var shift: Vector2 = Vector2.ONE*float(seed.shift)
	var start: Vector2 = Vector2(node.cell)
	var entry: Vector2 = ConvoyTrail.point(portal.entry)+shift
	var approach: Vector2 = ConvoyTrail.point(portal.egress)+shift
	var inward: Vector2 = ConvoyTrail.point(portal.inward)
	if start.distance_to(entry)<0.001 and HospitalTransit._convoy_entry_aligned(seed,portal):
		return {"ok":true,"path":[],"walking_distance":0.0}
	var geometry: RouteClearance = structural_clearance(world,actor,floor_id)
	var side: Vector2 = Vector2(-inward.y,inward.x)
	var radius: float = maxf(float(seed.spacing),float(seed.size)*2.0)
	var alternatives: Array = [null,approach+side*radius,approach-side*radius]
	for staging: Variant in alternatives:
		var trial: Dictionary = seed.duplicate(true)
		var path: Array = []
		var distance: float = 0.0
		var current: Vector2 = start
		var goals: Array = [approach] if staging==null else [staging,approach]
		var valid: bool = true
		for goal: Vector2 in goals:
			# Staging/entry can be fractional. Join the integer graph through
			# actual axis-aligned, swept and trail-predicted body motions.
			var start_stub: Dictionary=_convoy_portal_stub(geometry,trial,floor_id,current,current.round(),shift)
			if not start_stub.ok: valid=false;break
			trial.points=start_stub.points;path.append_array(start_stub.path)
			distance+=float(start_stub.distance);current=current.round()
			var projected: WorldState = _convoy_route_projection(world,original,trial,floor_id,current-shift)
			var proxy: Dictionary = ConvoyTrail.proxy(projected,projected.facts.moves[actor.id])
			if goal==approach: proxy._convoy_goal_direction = inward
			var graph_goal: Vector2i=Vector2i(goal)
			if goal==approach:
				if inward.y<0: graph_goal.y=int(ceil(goal.y))
				elif inward.y>0: graph_goal.y=int(floor(goal.y))
				elif inward.x<0: graph_goal.x=int(ceil(goal.x))
				else: graph_goal.x=int(floor(goal.x))
			var leg: Dictionary = _floor_route(projected,proxy,floor_id,Vector2i(current),graph_goal,[],{},true,{},true,false)
			var prediction: Dictionary = _convoy_predict_floor_path(trial,leg.path,shift) if leg.get("ok",false) else {"ok":false}
			if not prediction.ok:
				leg = _convoy_vacated_goal_route(projected,actor.id,floor_id,Vector2i(current),graph_goal,0,inward if goal==approach else Vector2.ZERO)
				if leg.get("ok",false): prediction = _convoy_predict_floor_path(trial,leg.path,shift)
			if not leg.get("ok",false) or not prediction.ok: valid = false;break
			trial.points = prediction.points
			path.append_array(leg.path)
			distance += float(leg.walking_distance)
			current = ConvoyTrail.point(trial.points[-1])+shift
			var finish_stub: Dictionary=_convoy_portal_stub(geometry,trial,floor_id,current,goal,shift)
			if not finish_stub.ok: valid=false;break
			trial.points=finish_stub.points;path.append_array(finish_stub.path)
			distance+=float(finish_stub.distance)
			current=ConvoyTrail.point(trial.points[-1])+shift
		if not valid: continue
		if not geometry.sweep_reason(approach,entry).is_empty(): continue
		var straight: Array = []
		while current.distance_to(entry)>0.00001:
			var next: Vector2 = current.move_toward(entry,1.0)
			straight.append({"kind":"floor","floor_id":floor_id,"cell":[next.x,next.y]})
			distance += current.distance_to(next)
			current = next
		var prediction: Dictionary = _convoy_predict_floor_path(trial,straight,shift)
		if not prediction.ok: continue
		trial.points = prediction.points
		if not HospitalTransit._convoy_entry_aligned(trial,portal): continue
		path.append_array(straight)
		return {"ok":true,"path":path,"walking_distance":distance}
	var turning: Dictionary = _convoy_portal_long_turn(geometry,seed,floor_id,start,entry,inward,shift)
	if turning.ok: return turning
	return {"ok":false,"status":"unreachable","reason":"入口没有可真实对齐完整队列的接近通路"}

# A shortest point route can make a one-cell U-turn that is impossible for
# a long physical tail. Try a bounded set of explicit wider doglegs instead;
# every segment retains the original swept proxy and trail separation proof.
func _convoy_portal_long_turn(geometry: RouteClearance, seed: Dictionary, floor_id: int, start: Vector2, entry: Vector2, inward: Vector2, shift: Vector2) -> Dictionary:
	if seed.points.size()<2: return {"ok":false}
	var forward: Vector2=(ConvoyTrail.point(seed.points[-1])-ConvoyTrail.point(seed.points[-2])).normalized()
	var initial_side: Vector2=Vector2(-forward.y,forward.x)
	var side: Vector2=Vector2(-inward.y,inward.x)
	var radius: float=ceilf(float(seed.spacing)*(seed.centers.size()-1)+float(seed.size)+1.0)
	for lead_distance: float in [0.0,radius*0.25,radius*0.5]:
		for scale: float in [1.0,1.5,2.0]:
			var span: float=radius*scale
			var lead: Vector2=start+forward*lead_distance
			var gate: Vector2=entry-inward*span
			for first_sign: float in [1.0,-1.0]:
				var outer: Vector2=lead+initial_side*span*first_sign
				for final_sign: float in [1.0,-1.0]:
					var turn: Vector2=gate+side*span*final_sign
					for corner: Vector2 in [Vector2(turn.x,outer.y),Vector2(outer.x,turn.y)]:
						var trial: Dictionary=seed.duplicate(true)
						var current: Vector2=start;var path: Array=[];var distance: float=0.0;var valid: bool=true
						for goal: Vector2 in [lead,outer,corner,turn,gate,entry]:
							if current.distance_to(goal)<0.00001: continue
							var leg: Dictionary=_convoy_portal_stub(geometry,trial,floor_id,current,goal,shift)
							if not leg.ok: valid=false;break
							trial.points=leg.points;path.append_array(leg.path);distance+=float(leg.distance);current=goal
						if valid and HospitalTransit._convoy_entry_aligned(trial,{"entry":[entry.x-shift.x,entry.y-shift.y],"inward":[inward.x,inward.y]}):
							return {"ok":true,"path":path,"walking_distance":distance}
	return {"ok":false}

# Pure short connector between a fractional proxy point and an integer
# graph point. Both corner orders retain original convoy spacing and sweep.
func _convoy_portal_stub(geometry: RouteClearance, seed: Dictionary, floor_id: int, start: Vector2, goal: Vector2, shift: Vector2) -> Dictionary:
	for corner: Vector2 in [Vector2(goal.x,start.y),Vector2(start.x,goal.y)]:
		var trial: Dictionary=seed.duplicate(true)
		var current: Vector2=start;var path: Array=[];var distance: float=0.0;var valid: bool=true
		for next: Vector2 in [corner,goal]:
			if current.distance_to(next)<0.000001: continue
			if not geometry.sweep_reason(current,next).is_empty(): valid=false;break
			var piece: Array=[{"kind":"floor","floor_id":floor_id,"cell":[next.x,next.y]}]
			var prediction: Dictionary=_convoy_predict_floor_path(trial,piece,shift)
			if not prediction.ok: valid=false;break
			trial.points=prediction.points;path.append_array(piece);distance+=current.distance_to(next);current=next
		if valid: return {"ok":true,"points":trial.points,"path":path,"distance":distance}
	return {"ok":false,"reason":"门户分数坐标没有保持真实尾迹的正交接入段"}

func _convoy_route_projection(world: WorldState, movement: Dictionary, convoy: Dictionary, floor_id: int, head: Vector2) -> WorldState:
	var facts: Dictionary = world.facts.duplicate()
	facts.moves = world.facts.moves.duplicate()
	var m: Dictionary = movement.duplicate()
	m.convoy = convoy.duplicate(true)
	m.convoy.floor_id = floor_id
	facts.moves[m.actor_id] = m
	facts.actors = world.facts.actors.duplicate()
	var leader: Dictionary = world.facts.actors[m.actor_id].duplicate(true)
	leader.location = {"kind":"floor","floor_id":floor_id,"cell":[head.x,head.y],"height_m":0.0}
	facts.actors[m.actor_id] = leader
	return WorldState.new(facts)

func _convoy_predict_floor_path(convoy: Dictionary, path: Array, shift: Vector2) -> Dictionary:
	var trial: Dictionary = convoy.duplicate(true)
	for segment: Dictionary in path:
		var target: Vector2 = ConvoyTrail.point(segment.cell)-shift
		var current: Vector2 = ConvoyTrail.point(trial.points[-1])
		while current.distance_to(target)>0.00001:
			var next: Vector2 = current.move_toward(target,float(trial.size)*0.5)
			var proposal: Dictionary = ConvoyTrail.propose(trial,next,false)
			if not proposal.ok: return {"ok":false,"reason":proposal.reason}
			trial.points = proposal.points
			current = next
	return {"ok":true,"points":trial.points}

# The present tail is temporary, so it cannot make a valid future goal
# permanently unreachable. A bounded ordinary detour vacates that old region,
# then replans with the predicted trail, without relaxing any collision proof.
func _convoy_vacated_goal_route(world: WorldState, primary: String, floor_id: int, start: Vector2i, goal: Vector2i, initial_ticks: int, final_direction: Vector2 = Vector2.ZERO) -> Dictionary:
	var movement: Dictionary = world.facts.moves[primary]
	var seed: Dictionary = movement.convoy
	if movement.members.size()<2: return {"ok":false}
	var shift: Vector2 = Vector2.ONE*float(seed.shift)
	var forward: Vector2 = (ConvoyTrail.point(seed.points[-1])-ConvoyTrail.point(seed.points[-2])).normalized()
	var side: Vector2 = Vector2(-forward.y,forward.x)
	var distance: float = ceilf(ConvoyTrail.length(seed.points)+float(seed.size))
	for direction: Vector2 in [forward,side,-side]:
		var staging: Vector2i = start+Vector2i(direction*distance)
		var proxy: Dictionary = ConvoyTrail.proxy(world,movement)
		var first: Dictionary = _floor_route(world,proxy,floor_id,start,staging,[],{},true,{},true,false)
		if not first.get("ok",false): continue
		var prediction: Dictionary = _convoy_predict_floor_path(seed,first.path,shift)
		if not prediction.ok: continue
		var trial: Dictionary = seed.duplicate()
		trial.points = prediction.points
		var projected: WorldState = _convoy_route_projection(world,movement,trial,floor_id,Vector2(staging)-shift)
		proxy = ConvoyTrail.proxy(projected,projected.facts.moves[primary])
		if final_direction!=Vector2.ZERO: proxy._convoy_goal_direction = final_direction
		var second: Dictionary = _floor_route(projected,proxy,floor_id,staging,goal,[],{},true,{},true,false)
		if not second.get("ok",false): continue
		if not _convoy_predict_floor_path(trial,second.path,shift).ok: continue
		var path: Array = first.path.duplicate()
		path.append_array(second.path)
		var walked: float = float(first.walking_distance)+float(second.walking_distance)
		return {"ok":true,"status":"complete","reason":"","path":path,"walking_distance":walked,"travel_ticks":HospitalTransit._add(initial_ticks,HospitalTransit.walking_ticks(space,proxy,[],walked)),"quoted_tick":world.sim_tick}
	return {"ok":false}
