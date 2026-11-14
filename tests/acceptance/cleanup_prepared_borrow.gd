extends RefCounted

class TraceNavigation extends HospitalNavigation:
	var quotes: Array = []
	func _route_result(world: WorldState, actor_id: String, floor_id: int, target: Array, members: Array, offsets: Dictionary, ignore_people: bool, distance_only: bool, route_filter: Dictionary = {}) -> Dictionary:
		var result: Dictionary = super._route_result(world,actor_id,floor_id,target,members,offsets,ignore_people,distance_only,route_filter)
		if distance_only: quotes.append({"actor":actor_id,"floor":floor_id,"target":target.duplicate(true),"members":members.duplicate(),"offsets":offsets.duplicate(true),"result":result.duplicate(true)})
		return result

class ForwardFailureCache extends NavigationCache:
	var forward_calls: int = 0
	func forward_distance(_space: HospitalSpace, _world: WorldState, _floor_id: int, _actor: Dictionary, _start: Vector2i, _goal: Vector2i, _structural_only: bool = false, _prepared_graph: FloorNavigation = null) -> Dictionary:
		forward_calls += 1
		return {"ready":true,"ok":false,"distance":-1,"reason":"custom_forward"}

var _content: HospitalContent

func _bind(facts: Dictionary, control: bool) -> Dictionary:
	var world: WorldState = WorldState.new(facts.duplicate(true))
	var sim: HospitalSimulation = HospitalSimulation.new(world,_content)
	var cache: NavigationCache = NavigationCache.new()
	var navigation: HospitalNavigation = TraceNavigation.new(sim.space) if control else sim.space.navigation
	sim.space._navigation = cache
	sim.space.navigation = navigation
	return {"world":world,"sim":sim,"space":sim.space,"cache":cache,"navigation":navigation}

func _quote_projection_refresh(input: Dictionary) -> Dictionary:
	var actual: Dictionary = _bind(input.facts,false)
	var control: Dictionary = _bind(input.facts,true)
	var saved: Dictionary = input.facts.duplicate(true)
	var checks: Dictionary = {"legal_input":input.validation.is_empty()}
	var outputs: Array = []
	for bound: Dictionary in [actual,control]:
		var world: WorldState = bound.world
		var actor: Dictionary = world.facts.actors.cleaner_a
		var root: Vector2i = Vector2i(roundi(actor.location.cell[0]),roundi(actor.location.cell[1]))
		bound.space.begin_dynamic_route_query(world)
		bound.cache.prepare_structural_fields(bound.space,world,["cleaner_a"])
		var record: Dictionary = {}
		if bound==actual:
			var view: Dictionary = bound.cache.structural_cost_view(bound.space,world)
			record = view.prepared.get("cleaner_a",{}).get(1,{}).get(root,{})
			checks.explicit_record_present = not record.is_empty()
			var aliases: int = 0
			for entry: Dictionary in bound.cache._entries.values():
				for resident: Dictionary in entry.get("estimates",{}).values():
					if is_same(resident,record): aliases += 1
			checks.borrowed_record_is_original_resident = aliases==1
		var projected: WorldState = WorldState.new(world.freeze())
		projected.facts.floors.overrides["1"].blocked.append([45,81])
		projected.invalidate_geometry()
		checks["valid_projection_"+str(outputs.size())] = projected.validate(_content).is_empty()
		var changed: FloorNavigation = bound.cache.graph(bound.space,projected,1,projected.facts.actors.cleaner_a,[],{})
		if bound==actual and not record.is_empty(): checks.projection_really_replaced_graph_geometry = changed.geometry!=record.query
		var projected_geometry: RouteClearance = changed.geometry
		var quote: Dictionary = bound.navigation.travel_quote(world,"cleaner_a",1,[44,80])
		if bound==actual: checks.normal_fast_branch_keeps_projected_shared_graph = changed.geometry==projected_geometry
		var boundary: Dictionary = bound.navigation.travel_quote(world,"cleaner_a",1,[96,80])
		outputs.append({"quote":quote,"boundary":boundary})
		bound.space.end_route_query()
		checks["facts_readonly_"+str(outputs.size())] = world.freeze()==saved
		# A later real batch cannot inherit a previous query's borrowed field.
		if bound==actual:
			bound.space.begin_dynamic_route_query(world)
			checks.new_scope_has_no_borrowed_records = bound.cache.structural_cost_view(bound.space,world).prepared.is_empty()
			var native_before: int = int(bound.space.query_counts.get("native_field_requests",0))
			bound.cache.prepare_structural_fields(bound.space,world,["cleaner_a"])
			checks.next_scope_can_republish_current_record = not bound.cache.structural_cost_view(bound.space,world).prepared.is_empty()
			checks.projection_does_not_hide_original_source = bound.cache.graph(bound.space,world,1,actor,[],{}).geometry.source.layout.blocked==HospitalSpace.floor_layout(world,1).get("blocked",[])
			# A source refresh may rebuild the field; it may also retain a valid
			# resident one. Neither path may retain the old query's local owner.
			checks.explicit_preparation_count_never_decreases = int(bound.space.query_counts.get("native_field_requests",0))>=native_before
			bound.space.end_route_query()
	checks.full_old_quote_equal_after_projection_refresh = var_to_bytes(outputs[0])==var_to_bytes(outputs[1])
	checks.literal_four_cell_walk = outputs[0].quote.ok and float(outputs[0].quote.walking_distance)==4.0
	checks.literal_96_rejected = not outputs[0].boundary.ok
	checks.input_readonly = input.facts==saved
	checks.scopes_closed = actual.space._route_queries.is_empty() and control.space._route_queries.is_empty()
	actual.sim.dispose()
	control.sim.dispose()
	return {"ok":not checks.values().has(false),"mode":"projection_refresh_and_scope_lifetime","checks":checks,"outputs":outputs}

func _custom_forward_fallback(input: Dictionary) -> Dictionary:
	var bound: Dictionary = _bind(input.facts,false)
	var custom: ForwardFailureCache = ForwardFailureCache.new()
	bound.space._navigation = custom
	var before: Dictionary = bound.world.freeze()
	bound.space.begin_dynamic_route_query(bound.world)
	custom.prepare_structural_fields(bound.space,bound.world,["cleaner_a"])
	var prepared: bool = false
	for entry: Dictionary in custom._entries.values():
		for record: Dictionary in entry.get("estimates",{}).values(): prepared = prepared or record.get("ready",false)
	var quote: Dictionary = bound.space.route_cost(bound.world,"cleaner_a",1,[44,80])
	bound.space.end_route_query()
	var checks: Dictionary = {"legal_input":input.validation.is_empty(),"native_field_really_prepared":prepared,"custom_forward_called":custom.forward_calls>0,"custom_failure_schema_preserved":quote=={"ok":false,"status":"unreachable","reason":"custom_forward"},"no_fact_or_rng_change":bound.world.freeze()==before,"scope_closed":bound.space._route_queries.is_empty()}
	bound.sim.dispose()
	return {"ok":not checks.values().has(false),"mode":"custom_forward_fallback","checks":checks,"quote":quote,"forward_calls":custom.forward_calls}

# Native reverse successors come from the real complete floor/body masks.
# This is a calculation precondition, not a moved/completed actor state.
func _witness_floor_path(input: Dictionary) -> Dictionary:
	var bound: Dictionary = _bind(input.facts,false)
	var world: WorldState = bound.world
	var actor: Dictionary = world.facts.actors.cleaner_a
	var before: Dictionary = world.freeze()
	var start: Vector2i = Vector2i(40,80)
	var goal: Vector2i = Vector2i(42,80)
	var floor_id: int = 2
	var graph: FloorNavigation = bound.cache.graph(bound.space,world,floor_id,actor,[],{})
	var query: RouteClearance = bound.cache.clearance(bound.space,world,floor_id,actor)
	var field: Dictionary = graph.distance_field(query,goal,true)
	var checks: Dictionary = {"legal_input":input.validation.is_empty(),"actual_actor_stays_on_first_floor":actor.location.kind=="floor" and int(actor.location.floor_id)==1,"native_reverse_field_complete":field.get("ready",false) and field.get("distances",PackedInt32Array()).size()==FloorNavigation.LIMIT and field.get("successors",PackedInt32Array()).size()==FloorNavigation.LIMIT}
	var result: Dictionary = {}
	var zero: Dictionary = {}
	if checks.native_reverse_field_complete:
		# Install this exact current-permission field, then consume the
		# original public witness API rather than calling the new helper.
		bound.cache._travel_distance(bound.space,world,floor_id,actor,start,goal,false,false,false,null,field)
		result = bound.cache.travel_distance(bound.space,world,floor_id,actor,start,goal,true)
		zero = bound.cache.travel_distance(bound.space,world,floor_id,actor,goal,goal,true)
	checks.literal_second_floor_two_cell_witness = result=={"ready":true,"ok":true,"distance":2,"reason":"","path":[{"kind":"floor","floor_id":2,"cell":[41,80]},{"kind":"floor","floor_id":2,"cell":[42,80]}]}
	checks.literal_zero_leg_has_empty_path = zero=={"ready":true,"ok":true,"distance":0,"reason":"","path":[]}
	checks.facts_and_rng_readonly = world.freeze()==before
	checks.valid_final_world = world.validate(_content).is_empty()
	bound.sim.dispose()
	return {"ok":not checks.values().has(false),"mode":"witness_floor_path","checks":checks,"witness":result,"zero":zero}

func run(content: HospitalContent, selected: Array = []) -> Dictionary:
	_content = content
	var allowed: Array = ["projection_refresh_and_scope_lifetime","custom_forward_fallback","witness_floor_path"]
	for id: String in selected:
		if not id in allowed: return {"checks":{"known_case_id":false},"rows":[],"reason":"Unknown calculation case: "+id}
	var builder: RefCounted = load("res://tests/acceptance/operations.gd").new()
	builder._content = content
	var fixture: RefCounted = load("res://tests/acceptance/cleanup_structural_fields.gd").new()
	fixture._content = content
	var rows: Array = []
	if selected.is_empty() or "projection_refresh_and_scope_lifetime" in selected:
		rows.append(_quote_projection_refresh(fixture._input(builder,"priority")))
	if selected.is_empty() or "custom_forward_fallback" in selected:
		rows.append(_custom_forward_fallback(fixture._input(builder,"priority")))
	if selected.is_empty() or "witness_floor_path" in selected:
		rows.append(_witness_floor_path(fixture._input(builder,"single_lift")))
	for sim: HospitalSimulation in builder._live: sim.dispose()
	return {"checks":{"prepared_field_borrow_preserves_navigation_contract":not rows.is_empty() and rows.all(func(row: Dictionary)->bool:return row.ok)},"rows":rows}
