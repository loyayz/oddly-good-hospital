extends "res://tests/acceptance/public_waiting_cost_field.gd"

# The reference quotes every candidate with an independent unprepared cache.
class WithoutPreparation extends NavigationCache:
	func prepare_structural_fields(_space: HospitalSpace, _world: WorldState, _actors: Array) -> void:
		pass
	func prepare_structural_field_requests(_space: HospitalSpace, _world: WorldState, _requests: Array) -> void:
		pass


class CompleteArrivals extends HospitalPublicAreas:
	func _arrival_point(world: WorldState, actor: Dictionary, area: Dictionary, inside: bool, maximum_travel_ticks: int, prefer_open_edge: bool = false) -> Dictionary:
		if prefer_open_edge: return super._arrival_point(world,actor,area,inside,maximum_travel_ticks,true)
		if actor.location.kind!="floor" or actor.get("posture","standing")=="lying": return {}
		var floor_id: int = int(area.ref.floor_id)
		if inside: return {"floor_id":floor_id,"cell":actor.location.cell.duplicate(),"travel_ticks":0,"inside":true}
		space.begin_route_query(world,{},false)
		var geometry: Dictionary = _entry_geometry_view(world,actor,area)
		var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
		var best: Dictionary = {}
		var best_point: Vector2i
		var best_distance: float = INF
		for point: Vector2i in _arrival_points(world,actor,area,geometry):
			for target: Dictionary in _arrival_targets(world,actor,area,point,geometry.geometry):
				space.query_counts["public_arrival_quotes"] = int(space.query_counts.get("public_arrival_quotes",0))+1
				var route: Dictionary = space.travel_quote(world,actor.id,floor_id,target.cell)
				if not route.ok or not route.has("travel_ticks"): continue
				var ticks: int = HospitalTransit._add(int(route.travel_ticks),int(target.remaining_ticks))
				if ticks<0 or ticks>maximum_travel_ticks: continue
				var distance: float = origin.distance_squared_to(Vector2(point))
				if best.is_empty() or distance<best_distance or distance==best_distance and (point.y<best_point.y or point.y==best_point.y and point.x<best_point.x):
					best_point = point
					best_distance = distance
					best = {"floor_id":floor_id,"cell":target.cell,"travel_ticks":ticks,"inside":false}
					if int(target.remaining_ticks)>0: best.entry_cell = [point.x,point.y]
		space.end_route_query()
		return best

func _selection(x: Dictionary, members: Array = []) -> Dictionary:
	var before: Dictionary=x.world.freeze()
	var a_count: int=int(x.actual.query_counts.get("public_arrival_quotes",0))
	var b_count: int=int(x.original.query_counts.get("public_arrival_quotes",0))
	var actual: Dictionary=x.actual.public_areas.select(x.world,ACTOR,["core:FUR05"],["","core:rest"],"waiting",members)
	var control: Dictionary=x.original.public_areas.select(x.world,ACTOR,["core:FUR05"],["","core:rest"],"waiting",members)
	var actual_quotes: int = int(x.actual.query_counts.get("public_arrival_quotes",0))-a_count
	var reference_quotes: int = int(x.original.query_counts.get("public_arrival_quotes",0))-b_count
	return {"same_complete_result":var_to_bytes(actual)==var_to_bytes(control),"quote_counts":[actual_quotes,reference_quotes],"readonly":x.world.freeze()==before,"closed_scopes":x.actual._route_queries.is_empty() and x.original._route_queries.is_empty(),"actual":actual,"validation":x.world.validate(_content)}

func _input_row(cross: bool, fractional: bool, unreachable: bool, multiple: bool, group: bool = false, wide: bool = false) -> Dictionary:
	var x: Dictionary=_field_fixture(cross,fractional,unreachable,multiple)
	x.original=HospitalSpace.new(_content)
	x.original.public_areas=CompleteArrivals.new(x.original)
	x.original._navigation=WithoutPreparation.new()
	if wide:
		x.world.facts.actors[ACTOR].species_id="core:S03"
		x.world.touch()
	var members: Array=[]
	if group:
		var peer: Dictionary=x.world.facts.actors[ACTOR].duplicate(true)
		peer.id="selection_peer";peer.name="selection_peer"
		peer.location.cell=[35,90]
		x.world.facts.actors[peer.id]=peer;x.world.touch()
		members=[ACTOR,peer.id]
	var first: Dictionary=_selection(x,members)
	var native_builds: int=int(x.actual.query_counts.get("native_field_requests",0))
	var complete: bool=first.same_complete_result and first.quote_counts[0]<=first.quote_counts[1] and first.readonly and first.closed_scopes and first.validation.is_empty()
	if not cross and not fractional and not unreachable and not group and not wide:
		# From (38,90), (36,85) is the nearest entrance of the west diamond.
		# Its seven walking cells take 35 ticks for S49.
		complete=complete and first.actual.get("area",{}).get("facility_id","")=="west_chair" and first.actual.get("cell",[])==[36,85] and first.actual.get("travel_ticks",-1)==35 and first.quote_counts[0]<first.quote_counts[1]
	if unreachable:complete=complete and first.actual.is_empty()
	# A real declared geometry boundary disconnects the actor from the original
	# public destinations. Field readiness must not hide that changed source.
	var saved: Array=x.world.facts.floors.overrides["1"].blocked.duplicate(true)
	for column: int in range(32,64):
		if not [column,86] in x.world.facts.floors.overrides["1"].blocked:x.world.facts.floors.overrides["1"].blocked.append([column,86])
	x.world.touch()
	var changed: Dictionary=_selection(x,members)
	complete=complete and changed.same_complete_result and changed.quote_counts[0]==changed.quote_counts[1] and changed.readonly and changed.closed_scopes and changed.validation.is_empty()
	x.world.facts.floors.overrides["1"].blocked=saved;x.world.touch()
	x.actual._navigation._trim(1);x.original._navigation._trim(1)
	var cold: Dictionary=_selection(x,members)
	complete=complete and cold.same_complete_result and cold.quote_counts[0]==first.quote_counts[0] and cold.readonly and cold.closed_scopes and cold.validation.is_empty()
	complete=complete and var_to_bytes(first.actual)==var_to_bytes(cold.actual) and changed.actual.is_empty()
	complete=complete and native_builds==0
	var report: Dictionary={"ok":complete,"cross":cross,"fractional":fractional,"unreachable":unreachable,"multiple":multiple,"group":group,"wide":wide,"native_fields_before_edit":native_builds,"first":first,"changed":changed,"cold":cold}
	_field_dispose(x)
	return report

func _time_limit() -> Dictionary:
	var x: Dictionary = _field_fixture(false)
	var world: WorldState = x.world
	var area: Dictionary = x.area
	var space: HospitalSpace = x.actual
	# The nearest doorway cell still exists. A small barrier forces an extra
	# turn to reach it, while the next doorway cell still fits the budget.
	for cell: Array in [[36,86],[35,85],[37,85]]: world.facts.floors.overrides["1"].blocked.append(cell)
	world.touch()
	var before: Dictionary = world.freeze()
	var nearest: Dictionary = space.travel_quote(world,ACTOR,1,[36,85])
	var eligible: Dictionary = space.public_areas.arrival_point(world,ACTOR,area,35)
	var too_short: Dictionary = space.public_areas.arrival_point(world,ACTOR,area,34)
	var checks: Dictionary = {
		"legal_input":world.validate(_content).is_empty(),
		"nearest_path_exceeds_budget":nearest.get("ok",false) and int(nearest.travel_ticks)>35,
		"later_point_meets_budget":eligible.get("cell",[])==[37,84] and eligible.get("travel_ticks",-1)==35,
		"one_tick_short_rejects_region":too_short.is_empty(),
		"read_only_complete_query":world.freeze()==before and space._route_queries.is_empty(),
	}
	_field_dispose(x)
	return {"ok":not checks.values().has(false),"checks":checks,"nearest":nearest,"eligible":eligible}

func _area_priority() -> Dictionary:
	var x: Dictionary = _field_fixture(false)
	var world: WorldState = x.world
	var areas: HospitalPublicAreas = x.actual.public_areas
	# The west chair at [36,82] is nearer to [38,90]. This partition forces
	# the walker to go east of column 49 before walking back to that chair.
	for column: int in range(32,50): world.facts.floors.overrides["1"].blocked.append([column,86])
	world.touch()
	var before: Dictionary = world.freeze()
	var west: Dictionary = areas.arrival_point(world,ACTOR,areas.for_facility(world,"west_chair"))
	var east: Dictionary = areas.arrival_point(world,ACTOR,areas.for_facility(world,"east_chair"))
	var preferred: Dictionary = areas.select(world,ACTOR,[],[""],"waiting",[],HospitalTransit.MAX_TICK,{},true)
	var budget: int = int(east.get("travel_ticks",-1))
	var fallback: Dictionary = areas.select(world,ACTOR,[],[""],"waiting",[],budget,{},true)
	var checks: Dictionary = {
		"both_regions_reachable_with_longer_walk_to_near_area":budget>=0 and int(west.get("travel_ticks",-1))>budget,
		"near_region_wins_without_precise_cross_region_comparison":preferred.get("area",{}).get("facility_id","")=="west_chair" and preferred.get("travel_ticks",-1)==west.get("travel_ticks"),
		"near_region_over_budget_uses_other_reachable_area":fallback.get("area",{}).get("facility_id","")=="east_chair" and fallback.get("travel_ticks",-1)==budget,
		"legal_input_and_read_only_selection":world.validate(_content).is_empty() and world.freeze()==before and x.actual._route_queries.is_empty(),
	}
	_field_dispose(x)
	return {"ok":not checks.values().has(false),"checks":checks,"west":west,"east":east,"preferred":preferred,"fallback":fallback}

func run(content: HospitalContent) -> Dictionary:
	_content=content
	var rows: Array=[_input_row(false,false,false,false),_input_row(false,true,false,false),_input_row(false,false,true,false),_input_row(true,false,false,false),_input_row(true,true,false,true),_input_row(false,false,false,false,true),_input_row(false,false,false,false,false,true)]
	var budget: Dictionary = _time_limit()
	var priority: Dictionary = _area_priority()
	return {"checks":{"complete_selection_with_early_success":rows.all(func(row: Dictionary)->bool:return row.ok),"exact_route_time_limit":budget.ok,"nearby_area_priority_and_fallback":priority.ok},"rows":rows,"budget":budget,"priority":priority}
