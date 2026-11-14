extends RefCounted

const FIRST: String = "sole_route_first"
const SECOND: String = "sole_route_second"

class FloorQueries extends HospitalNavigation:
	var remote: Array = []
	func _floor_route(world: WorldState, actor: Dictionary, floor_id: int, start: Vector2i, goal: Vector2i, members: Array = [], offsets: Dictionary = {}, ignore_people: bool = false, navigation: Dictionary = {}, structural_only: bool = false, cost_only: bool = false) -> Dictionary:
		if actor.id==FIRST and floor_id!=int(world.facts.actors[FIRST].location.get("floor_id",0)):
			remote.append(floor_id)
		return super._floor_route(world,actor,floor_id,start,goal,members,offsets,ignore_people,navigation,structural_only,cost_only)

func run_segmented(suite: RefCounted) -> Dictionary:
	var crossing: Dictionary = _direct_then_transfer(suite)
	var alternate: Dictionary = _other_landing(suite)
	var random_pick: Dictionary = _random_available(suite)
	return {"ok":crossing.ok and alternate.ok and random_pick.ok,"direct_and_transfer":crossing,"alternate_landing":alternate,"random_pick":random_pick}

func _random_available(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture()
	var first: String = suite._connection(sim)
	suite._history_height(sim,3)
	var made: CommandResult = suite._command(sim,"connector_build",{"definition_id":"core:VC03","floor_id":1,"cell":[52,69]})
	if not made.accepted: return suite._done(sim,false,{"build":made.to_record()})
	var second: String = str(made.changed_ids[0])
	for floor_id: int in [2,3]:
		var stop: CommandResult = suite._command(sim,"connector_extend",{"connection_id":second,"floor_id":floor_id})
		if not stop.accepted: return suite._done(sim,false,{"stop":stop.to_record()})
	suite._add_actor(sim,FIRST,"core:S49",[53,83])
	var seeded: bool = _seed_first_and_third_draw(sim.world)
	var probe := FloorQueries.new(sim.space)
	sim.space.navigation = probe
	var request: String = sim.space.request_move(sim.world,FIRST,3,[49,82])
	var found: Dictionary = {}
	for i: int in 10:
		suite._movement_tick(sim)
		found = HospitalTransit.journey(sim.world.facts.moves.get(FIRST,{}))
		if not found.is_empty(): break
	var validation: String = sim.world.validate(suite.content)
	return suite._done(sim,seeded and request.is_empty() and found.get("connector_id","")==first and found.get("to",0)==2 and probe.remote.is_empty() and validation.is_empty(),
		{"picked":found,"short_lift":first,"direct_lift":second,"remote_walk_queries":probe.remote,"validation":validation})

# The reference uses the complete Boost search when a connection is needed.
class FullSolver extends HospitalNavigation:
	func _init(geometry: HospitalSpace) -> void:
		super(geometry)
	func _point_route(world: WorldState, actor: Dictionary, source_floor: int, start: Vector2i, target_floor: int, goal: Vector2i, members: Array, offsets: Dictionary, initial_ticks: int, distance_only: bool, route_filter: Dictionary = {}) -> Dictionary:
		var direct: Dictionary = {"ok":false,"status":"unreachable","reason":"没有合法通路"}
		if source_floor==target_floor:
			direct = _floor_route(world,actor,source_floor,start,goal,members,offsets,true,{},true,distance_only)
			if direct.ok:
				direct.travel_ticks = HospitalTransit._add(initial_ticks,HospitalTransit.walking_ticks(space,actor,members,float(direct.walking_distance)))
				if int(direct.travel_ticks)<0: return {"ok":false,"status":"time_overflow","reason":"基准通行时间超出整数范围"}
				if not world.facts.connectors.is_empty() and int(direct.walking_distance)!=absi(goal.x-start.x)+absi(goal.y-start.y): direct.walking_distance = float(direct.walking_distance)
				direct.quoted_tick = world.sim_tick
				if distance_only: direct.erase("path")
				return direct
		space.query_counts.transport_searches += 1
		var nodes: Dictionary = {"start":{"floor_id":source_floor,"cell":start},"goal":{"floor_id":target_floor,"cell":goal}}
		var topology: Dictionary = _topology(world)
		var node_ids: Array = topology.node_ids
		var extra_stops: Dictionary = {}
		for floor_id: int in {source_floor:true,target_floor:true}:
			if topology.candidates.has(floor_id): continue
			var extra: Dictionary = _topology_floor_nodes(world,topology,floor_id)
			if extra.ids.is_empty(): continue
			if is_same(node_ids,topology.node_ids): node_ids = node_ids.duplicate()
			node_ids.append_array(extra.ids)
			nodes.merge(extra.nodes)
			for id: String in extra.connectors:
				if not extra_stops.has(id): extra_stops[id] = []
				extra_stops[id].append(floor_id)
		var context: Dictionary = {"nodes":nodes,"stops":topology.stops,"extra_stops":extra_stops,"query_stops":{},"topology":topology,"connections":{},"compatible":{},"edges":{},"source_floor":source_floor,"target_floor":target_floor,"goal":goal,"members":members,"offsets":offsets,"distance_only":distance_only}
		var solved: Dictionary = PlatformArrivalMath.route_search({"nodes":node_ids,"start":"start","goal":"goal","initial_ticks":initial_ticks,"expand":_point_edges.bind(world,actor,context)})
		if solved.has("error"):
			return {"ok":false,"status":"navigation_failed","reason":str(solved.get("bottleneck",solved.error))}
		if solved.get("ok",false):
			var chain: Array = solved.nodes
			var chunks: Array = []
			var distance: float = 0.0
			for index: int in range(chain.size()-1,0,-1):
				var edge: Dictionary = context.edges[chain[index-1]][chain[index]]
				distance += float(edge.walking_distance)
				if not distance_only: chunks.push_front(edge.path)
			var result: Dictionary = {"ok":true,"status":"complete","reason":"","walking_distance":distance,"travel_ticks":int(solved.travel_ticks),"quoted_tick":world.sim_tick}
			if not distance_only:
				var path: Array = []
				for chunk: Array in chunks: path.append_array(chunk)
				result.path = path
			return result
		return direct if source_floor==target_floor else {"ok":false,"status":"unreachable","reason":"没有身体、停层和运行方向均合法的竖向通路"}

func run_case(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture()
	suite._add_actor(sim,FIRST,"core:S49",[44,80])
	suite._add_actor(sim,SECOND,"core:S49",[42,80])
	# A literal one-cell wall makes the six-cell straight journey an eight-cell
	# detour. The existing connector is elsewhere and cannot bypass this wall.
	sim.world.facts.floors.overrides["1"].blocked.append([47,80])
	sim.world.touch()
	var validation: String = sim.world.validate(suite.content)
	var reference: HospitalSpace = HospitalSpace.new(suite.content)
	reference.navigation = FullSolver.new(reference)
	var observations: Array = []
	observations.append(_compare(sim,reference,1,[50,80],true,8))
	observations.append(_compare(sim,reference,1,[50,80],true,8,[FIRST,SECOND],{}))
	observations.append(_compare(sim,reference,2,[50,80],true))
	observations.append(_compare(sim,reference,1,[47,80],false))
	var before: Dictionary = sim.world.freeze()
	var actor: Dictionary = sim.world.facts.actors[FIRST]
	var overflow: Dictionary = sim.space.navigation._point_route(sim.world,actor,1,Vector2i(44,80),1,Vector2i(50,80),[],{},HospitalTransit.MAX_TICK-1,false)
	var expected_overflow: Dictionary = reference.navigation._point_route(sim.world,actor,1,Vector2i(44,80),1,Vector2i(50,80),[],{},HospitalTransit.MAX_TICK-1,false)
	var checks: Dictionary = {"valid_input":validation.is_empty(),"overflow_matches_full_solver":overflow==expected_overflow and not overflow.ok and overflow.status=="time_overflow","overflow_world_and_rng_unchanged":before==sim.world.freeze()}
	var cost: Dictionary = sim.space.route_cost(sim.world,FIRST,1,[50,80],[],{},true)
	var expected_cost: Dictionary = reference.route_cost(sim.world,FIRST,1,[50,80],[],{},true)
	checks.cost_only_matches_full_solver = cost==expected_cost and cost.ok and cost.walking_distance==8 and not cost.has("path")
	var dual: Dictionary = _dual_connector(suite)
	var crossing: Dictionary = _direct_then_transfer(suite)
	var ok: bool = dual.ok and crossing.ok
	for accepted: bool in checks.values(): ok = ok and accepted
	for observation: Dictionary in observations: ok = ok and observation.ok
	var result: Dictionary = {"ok":ok,"validation":validation,"checks":checks,"observations":observations,"multiple_connectors":dual,"direct_then_transfer":crossing,"scope":"Current unit-cost floor geometry, fixed transit times and actual single-ride preference and transfer fallback."}
	sim.dispose()
	return result

func _compare(sim: HospitalSimulation, reference: HospitalSpace, floor_id: int, goal: Array, expected_ok: bool, expected_distance: int = -1, members: Array = [], offsets: Dictionary = {}) -> Dictionary:
	var before: Dictionary = sim.world.freeze()
	var actual: Dictionary = sim.space.route(sim.world,FIRST,floor_id,goal,members,offsets,true)
	# Frozen individual transit endpoints are not a convoy oracle. A fresh
	# current Space independently proves the queue trail and portal geometry.
	var oracle: HospitalSpace = reference if members.is_empty() else HospitalSpace.new(sim.content)
	var expected: Dictionary = oracle.route(sim.world,FIRST,floor_id,goal,members,offsets,true)
	var distance_ok: bool = expected_distance<0 or actual.get("walking_distance",-1)==expected_distance
	return {"ok":actual==expected and actual.ok==expected_ok and distance_ok and before==sim.world.freeze(),"floor_id":floor_id,"goal":goal,"members":members,"full_path_distance_ticks_and_status_equal":actual==expected,"literal_expected_distance":expected_distance,"actual_distance":actual.get("walking_distance",-1),"actual_available":actual.ok,"world_and_rng_unchanged":before==sim.world.freeze(),"actual":actual if actual!=expected else {},"expected":expected if actual!=expected else {}}

func _dual_connector(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture()
	var built: CommandResult = suite._command(sim,"connector_build",{"definition_id":"core:VC03","floor_id":1,"cell":[52,69]})
	if not built.accepted:
		sim.dispose()
		return {"ok":false,"build":built.to_record()}
	var connector_id: String = str(built.changed_ids[0])
	var extended: CommandResult = suite._command(sim,"connector_extend",{"connection_id":connector_id,"floor_id":2})
	if not extended.accepted:
		sim.dispose()
		return {"ok":false,"extend":extended.to_record()}
	suite._add_actor(sim,FIRST,"core:S49",[42,76])
	# The wall reaches the north plot edge and ends at y92. Walking on this
	# floor requires 42 cells; the two lifts provide a real shorter fixed-time
	# journey via 2F with 6+16+2 walking cells and two complete lift rides.
	for y: int in range(64,93): sim.world.facts.floors.overrides["1"].blocked.append([46,y])
	sim.world.touch()
	var validation: String = sim.world.validate(suite.content)
	var reference: HospitalSpace = HospitalSpace.new(suite.content)
	reference.navigation = FullSolver.new(reference)
	var before: Dictionary = sim.world.freeze()
	var searches: int = int(sim.space.query_counts.get("transport_searches",0))
	var actual: Dictionary = sim.space.route(sim.world,FIRST,1,[50,76],[],{},true)
	var expected: Dictionary = reference.route(sim.world,FIRST,1,[50,76],[],{},true)
	var rides: Array = []
	for segment: Dictionary in actual.get("path",[]):
		if segment.kind=="connector": rides.append(segment.connector_id)
	var local: bool = actual.get("walking_distance",-1)==42 and int(actual.get("travel_ticks",-1))==210 and rides.is_empty()
	var no_search: bool = int(sim.space.query_counts.get("transport_searches",0))==searches
	var result: Dictionary = {"ok":validation.is_empty() and actual==expected and local and no_search and before==sim.world.freeze(),"validation":validation,"full_solver_equal":actual==expected,"same_floor_42_cell_walk":local,"no_transport_search":no_search,"walking_distance":actual.get("walking_distance",-1),"travel_ticks":actual.get("travel_ticks",-1),"rides":rides,"world_and_rng_unchanged":before==sim.world.freeze(),"actual":actual if not local or actual!=expected else {}}
	sim.dispose()
	return result

func _direct_then_transfer(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture()
	suite._history_height(sim,3)
	var lift_id: String = suite._connection(sim)
	var extended: CommandResult = suite._command(sim,"connector_extend",{"connection_id":lift_id,"floor_id":3})
	var lower: CommandResult = suite._command(sim,"connector_build",{"definition_id":"core:VC01","floor_id":1,"cell":[52,72]})
	var upper: CommandResult = suite._command(sim,"connector_build",{"definition_id":"core:VC01","floor_id":2,"cell":[57,72]})
	if not (extended.accepted and lower.accepted and upper.accepted):
		sim.dispose()
		return {"ok":false,"setup":[extended.to_record(),lower.to_record(),upper.to_record()]}
	for floor_id: int in [2,3]: HospitalSpace.materialize_layout(sim.world,floor_id)
	var target: Array = [57,82]
	suite._add_actor(sim,FIRST,"core:S49",[53,82])
	var facts: Dictionary = sim.world.freeze()
	var reference: HospitalSpace = HospitalSpace.new(suite.content)
	reference.navigation = FullSolver.new(reference)
	var fastest: Dictionary = reference.route(sim.world,FIRST,3,target)
	var direct: Dictionary = sim.space.route(sim.world,FIRST,3,target)
	var cost: Dictionary = sim.space.travel_quote(sim.world,FIRST,3,target)
	var steps: Array = [str(lower.changed_ids[0]),str(upper.changed_ids[0])]
	var valid: bool = sim.world.validate(suite.content).is_empty() and facts==sim.world.freeze()
	var direct_preferred: bool = direct.ok and fastest.ok and _rides(direct)==[lift_id] and _rides(fastest)==steps and int(fastest.travel_ticks)<int(direct.travel_ticks)
	var quote_matches: bool = cost.ok and cost.travel_ticks==direct.get("travel_ticks") and cost.walking_distance==direct.get("walking_distance")
	var direct_walk: Dictionary = _walk(sim,target,[lift_id])
	sim.dispose()
	var fallback: HospitalSimulation = HospitalSimulation.new(WorldState.new(facts),suite.content)
	fallback.world.facts.connectors[lift_id].failed = true
	fallback.world.touch(false)
	var alternate: Dictionary = fallback.space.route(fallback.world,FIRST,3,target)
	var fallback_plan: bool = fallback.world.validate(suite.content).is_empty() and alternate.ok and _rides(alternate)==steps
	var fallback_walk: Dictionary = _walk(fallback,target,steps)
	fallback.dispose()
	return {"ok":valid and direct_preferred and quote_matches and direct_walk.ok and fallback_plan and fallback_walk.ok,"legal_inputs":valid,"direct_over_faster_transfer":direct_preferred,"quote_matches_planned_route":quote_matches,"failed_ascent_requires_transfer":fallback_plan,"direct_ticks":direct.get("travel_ticks",-1),"transfer_ticks":fastest.get("travel_ticks",-1),"direct_walk":direct_walk,"fallback_walk":fallback_walk}

func _rides(route: Dictionary) -> Array:
	var result: Array = []
	for segment: Dictionary in route.get("path",[]):
		if segment.kind=="connector": result.append(str(segment.connector_id))
	return result

func _other_landing(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture()
	var near: String = suite._connection(sim)
	var built: CommandResult = suite._command(sim,"connector_build",{"definition_id":"core:VC03","floor_id":1,"cell":[52,69]})
	if not built.accepted: return suite._done(sim,false,{"build":built.to_record()})
	var far: String = str(built.changed_ids[0])
	var extended: CommandResult = suite._command(sim,"connector_extend",{"connection_id":far,"floor_id":2})
	if not extended.accepted: return suite._done(sim,false,{"extend":extended.to_record()})
	HospitalSpace.materialize_layout(sim.world,2)
	suite._add_actor(sim,FIRST,"core:S49",[39,81])
	for y: int in range(64,96): sim.world.facts.floors.overrides["2"].blocked.append([46,y])
	sim.world.touch()
	var input_error: String = sim.world.validate(suite.content)
	var target: Array = [56,84]
	var expected := _seed_first_and_third_draw(sim.world)
	var walk: Dictionary = _walk(sim,target,[near,near,far],2,true)
	sim.dispose()
	return {"ok":expected and input_error.is_empty() and walk.ok,"input_error":input_error,"walk":walk}

func _seed_first_and_third_draw(world: WorldState) -> bool:
	# Pick the nearer landing first and the farther landing on the last leg.
	# The blocked actual floor between them is encountered by walking.
	var generator := RandomNumberGenerator.new()
	for seed_value: int in 64:
		generator.seed = seed_value
		var state: int = generator.state
		var first: int = generator.randi_range(0,1)
		generator.randi_range(0,1)
		var third: int = generator.randi_range(0,1)
		if first!=0 or third!=1: continue
		world.facts.rng.lift.seed_decimal = str(seed_value)
		world.facts.rng.lift.state_decimal = str(state)
		return true
	return false

func _walk(sim: HospitalSimulation, target: Array, expected_rides: Array, target_floor: int = 3, recover_after_block: bool = false) -> Dictionary:
	var navigation := FloorQueries.new(sim.space)
	sim.space.navigation = navigation
	var requested: String = sim.space.request_move(sim.world,FIRST,target_floor,target)
	var sequence: int = int(sim.world.facts.moves.get(FIRST,{}).get("request_sequence",-1))
	var rides: Array = []
	var one_leg: bool = true
	var same_request: bool = true
	var was_riding: bool = false
	var restored: HospitalSimulation
	var restore_equal: bool = true
	for step: int in 1200:
		sim.step()
		var location: Dictionary = sim.world.facts.actors[FIRST].location
		if location.kind=="transit" and not was_riding: rides.append(location.connector_id)
		was_riding = location.kind=="transit"
		var movement: Dictionary = sim.world.facts.moves.get(FIRST,{})
		if not movement.is_empty():
			var connectors: Array = _rides(movement)
			one_leg = one_leg and (connectors.is_empty() or connectors.size()==1 and movement.path[-1].kind=="connector")
			same_request = same_request and movement.request_sequence==sequence
		if restored!=null:
			restored.step()
			restore_equal = restore_equal and restored.world.freeze()==sim.world.freeze()
		elif recover_after_block and rides.size()==1 and location.kind=="floor" and int(location.floor_id)==target_floor:
			restored = HospitalSimulation.new(WorldState.new(sim.world.freeze()),sim.content)
			restore_equal = restored.world.validate(sim.content).is_empty()
		if movement.is_empty(): break
	var validation: String = sim.world.validate(sim.content)
	var arrived: bool = sim.space.at(sim.world,FIRST,target_floor,target) and not sim.world.facts.moves.has(FIRST)
	var recovery: bool = not recover_after_block or restored!=null and restore_equal
	if restored!=null: restored.dispose()
	return {"ok":requested.is_empty() and validation.is_empty() and arrived and rides==expected_rides and one_leg and same_request and navigation.remote.is_empty() and recovery,"request":requested,"arrived":arrived,"rides":rides,"expected_rides":expected_rides,"validation":validation,"one_leg":one_leg,"same_request":same_request,"remote_walk_queries":navigation.remote,"recovery":recovery}
