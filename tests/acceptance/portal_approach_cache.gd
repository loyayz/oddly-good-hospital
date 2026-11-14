extends RefCounted

const LEADER: String = "approach_leader"
const FOLLOWER: String = "approach_follower"
const MEMBERS: Array = [LEADER,FOLLOWER]
const CACHE_NAME: String = "convoy_portal_approach_cache"

class CountingNavigation extends HospitalNavigation:
	var uncached_calls: int = 0
	func _init(geometry: HospitalSpace) -> void:
		super(geometry)
	func _convoy_portal_approach_uncached(world: WorldState, actor: Dictionary, floor_id: int, node: Dictionary, portal: Dictionary) -> Dictionary:
		uncached_calls += 1
		return super._convoy_portal_approach_uncached(world,actor,floor_id,node,portal)

func run(content: HospitalContent) -> Dictionary:
	var suite: RefCounted = load("res://tests/acceptance/space.gd").new()
	suite.content = content
	return run_case(suite)

func run_case(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture()
	var connection_id: String = suite._connection(sim)
	var base: Dictionary = sim.world.freeze()
	# A real accepted request supplies the current authored portal and spacing.
	# No route, boarding, trip or arrival is marked complete by this calculation.
	suite._add_actor(sim,LEADER,"core:S49",[40,80])
	suite._add_actor(sim,FOLLOWER,"core:S49",[40,82])
	var admitted: String = sim.space.request_group_move(sim.world,LEADER,MEMBERS,2,[46,84])
	if not admitted.is_empty() or not sim.world.facts.moves.has(LEADER):
		return suite._done(sim,false,{"prototype_request_error":admitted,"validation":sim.world.validate(suite.content)})
	var original: Dictionary = sim.world.facts.moves[LEADER]
	var plan: Dictionary = ConvoyPortal.plan(sim.space,sim.world,sim.world.facts.connectors[connection_id],LEADER,MEMBERS,original.convoy)
	if not plan.get("ok",false): return suite._done(sim,false,{"prototype_portal":plan})
	var inward: Vector2 = ConvoyTrail.point(plan.inward)
	var entry: Vector2 = ConvoyTrail.point(plan.entry)
	var spacing: float = float(original.convoy.spacing)
	var navigation: CountingNavigation = CountingNavigation.new(sim.space)
	sim.space.navigation = navigation
	var complete: HospitalNavigation = HospitalNavigation.new(sim.space)
	if sim.space.has_meta(CACHE_NAME): sim.space.remove_meta(CACHE_NAME)
	var rows: Array = []
	var first: Dictionary = {}
	var first_key: String = ""
	var first_value: Dictionary = {}
	var all_valid: bool = true
	var all_readonly: bool = true
	var all_complete: bool = true
	var caller_isolated: bool = true
	for index: int in 65:
		# Each row is an independent legal pre-query boundary. Binary fractions
		# between four and eight cells outside the entrance are all distinct;
		# the real group request proves the complete formation for that input.
		var distance: float = 4.015625+float(index)/32.0
		var head: Vector2 = entry-inward*distance
		var tail: Vector2 = head-inward*spacing
		var world: WorldState = WorldState.new(base.duplicate(true))
		world.facts.actors[LEADER] = suite._actor(LEADER,"core:S49",[head.x,head.y],1)
		world.facts.actors[FOLLOWER] = suite._actor(FOLLOWER,"core:S49",[tail.x,tail.y],1)
		world.touch()
		var request: String = sim.space.request_group_move(world,LEADER,MEMBERS,2,[46,84])
		var validation: String = world.validate(suite.content)
		if not request.is_empty() or not validation.is_empty() or not world.facts.moves.has(LEADER):
			return suite._done(sim,false,{"index":index,"request_error":request,"input_validation":validation,"rows":rows})
		var movement: Dictionary = world.facts.moves[LEADER]
		var actor: Dictionary = ConvoyTrail.proxy(world,movement)
		var portal: Dictionary = ConvoyPortal.plan(sim.space,world,world.facts.connectors[connection_id],LEADER,MEMBERS,movement.convoy)
		if not portal.get("ok",false): return suite._done(sim,false,{"index":index,"portal":portal,"rows":rows})
		var node: Dictionary = {"floor_id":1,"cell":head+Vector2.ONE*float(movement.convoy.shift),"convoy":movement.convoy}
		var before: Dictionary = world.freeze()
		var actual: Dictionary = navigation._convoy_portal_approach(world,actor,1,node,portal)
		var expected: Dictionary = complete._convoy_portal_approach_uncached(world,actor,1,node,portal)
		var readonly: bool = world.freeze()==before
		var equal: bool = var_to_bytes(actual)==var_to_bytes(expected)
		# Fractional starts join the integer graph through a real stub. When
		# rounding points away from the door that stub can add distance; the
		# quote must cover every returned orthogonal leg, including that stub.
		var point: Vector2 = node.cell
		var path_distance: float = 0.0
		var orthogonal: bool = true
		for leg: Dictionary in actual.get("path",[]):
			var next: Vector2 = ConvoyTrail.point(leg.cell)
			orthogonal = orthogonal and leg.kind=="floor" and int(leg.floor_id)==1 and (point.x==next.x or point.y==next.y)
			path_distance += point.distance_to(next)
			point = next
		var complete_cost: bool = actual.get("ok",false) and not actual.get("path",[]).is_empty() and orthogonal and point==entry and path_distance>=distance and float(actual.get("walking_distance",-1))==path_distance
		var cache: Dictionary = sim.space.get_meta(CACHE_NAME,{})
		if index==0:
			if cache.size()!=1: return suite._done(sim,false,{"first_cache_size":cache.size(),"actual":actual,"expected":expected})
			first = {"world":world,"actor":actor,"node":node,"portal":portal,"facts":before}
			first_key = str(cache.keys()[0])
			first_value = expected.duplicate(true)
			# The miss result and nested executable path belong to the caller.
			actual.walking_distance = -1.0
			actual.caller_marker = true
			if not actual.get("path",[]).is_empty(): actual.path[0].cell[0] = -999.0
			caller_isolated = cache.get(first_key,{})==first_value
		all_valid = all_valid and world.validate(suite.content).is_empty()
		all_readonly = all_readonly and readonly and world.freeze()==before
		all_complete = all_complete and equal and complete_cost
		rows.append({"index":index,"fractional_origin":[head.x,head.y],"input_validation":validation,"complete_uncached_equal":equal,"complete_path_walking_distance":complete_cost,"walking_distance":actual.get("walking_distance",-1),"query_readonly":readonly,"cache_size":cache.size()})
	var retained: Dictionary = sim.space.get_meta(CACHE_NAME,{})
	var count_before: int = navigation.uncached_calls
	var again: Dictionary = navigation._convoy_portal_approach(first.world,first.actor,1,first.node,first.portal)
	var hit: bool = navigation.uncached_calls==count_before
	var first_equal: bool = var_to_bytes(again)==var_to_bytes(first_value)
	again.walking_distance = -2.0
	again.caller_marker = true
	if not again.get("path",[]).is_empty(): again.path[0].cell[0] = -998.0
	var hit_isolated: bool = retained.get(first_key,{})==first_value
	var third: Dictionary = navigation._convoy_portal_approach(first.world,first.actor,1,first.node,first.portal)
	var checks: Dictionary = {
		"all_65_real_group_inputs_legal":all_valid,
		"all_65_complete_results_and_path_cost":all_complete,
		"all_world_facts_rng_requests_and_poses_readonly":all_readonly and first.world.freeze()==first.facts,
		"all_65_distinct_approaches_retained":retained.size()==65 and retained.has(first_key),
		"one_uncached_calculation_per_distinct_input":count_before==65,
		"first_after_65_is_real_cache_hit":hit and first_equal,
		"miss_and_hit_return_deep_caller_copies":caller_isolated and hit_isolated and var_to_bytes(third)==var_to_bytes(first_value) and navigation.uncached_calls==count_before,
		"prototype_input_remains_valid":sim.world.validate(suite.content).is_empty()
	}
	return suite._done(sim,not checks.values().has(false),{"checks":checks,"rows":rows,"retained_entries":retained.size(),"uncached_calls":navigation.uncached_calls,"scope":"65 independent legal, already formed S49 queues outside the authored lift entrance; complete structural approach calculations only. No simulation time, movement, boarding, trip or arrival is skipped or declared complete."})
