extends RefCounted

# The input is immediately before an ordinary same-floor request. Placement
# and reservation use production APIs; no completed journey is fabricated.
func run(content: HospitalContent) -> Dictionary:
	var suite: RefCounted=load("res://tests/acceptance/operations.gd").new()
	suite._content=content
	var f: Dictionary=suite._new("同层结构路线与实时预约隔离")
	suite._staff(f,"owner","cleaner",[36,92])
	f.w.facts.actors.owner.species_id="core:S53";f.w.touch()
	f.s.space.sync_actor(f.w,"owner")
	var placed: bool=suite._place(f,"chair","core:FUR05",[44,80])
	f.w.facts.actors["walker"]={"id":"walker","name":"walker","species_id":"core:S49","location":{"kind":"floor","floor_id":1,"cell":[40,82],"height_m":0.0},"facing":0.0,"posture":"standing"}
	f.w.touch()
	var reserved: String=f.s.space.reserve_facility(f.w,"chair","owner","owner")
	var requested: String=f.s.space.request_floor_move(f.w,"walker",1,[44,82])
	var checks: Dictionary={"legal_boundary":placed and reserved.is_empty() and requested.is_empty() and f.w.validate(content).is_empty()}
	var before: Dictionary=f.w.freeze()
	var movement: Dictionary=f.w.facts.moves.walker
	var ordinary: Dictionary=f.s.space.movement._requested_route_quote(f.w,movement)
	var local: Dictionary=f.s.space.navigation.exact_floor_route(f.w,f.w.facts.actors.walker,1,[44,82])
	checks.ordinary_path_ignores_temporary_reservation=ordinary.get("ok",false)
	checks.local_query_keeps_reservation_filter=not local.get("ok",true)
	checks.queries_leave_world_unchanged=f.w.freeze()==before
	var clearance: RouteClearance=RouteClearance.new(f.s.space,f.w,f.w.facts.actors.walker,1)
	checks.actual_destination_permission_still_rejects_foreign_use=not clearance.reservation_reason(Vector2i(44,82)).is_empty()
	var dispatches: int=int(f.s.space.query_counts.get("route_dispatches",0))
	f.s.space.movement._dispatch_routes(f.w,f.w.present_actor_count())
	checks.actual_dispatch_counts_request_and_issues_complete_path=int(f.s.space.query_counts.route_dispatches)==dispatches+1 and not movement.route_pending and not movement.path.is_empty() and f.s.space.movement_failure(f.w,"walker").is_empty()
	var same_floor: bool=true
	for segment: Dictionary in movement.path:
		if segment.kind!="floor" or int(segment.floor_id)!=1:same_floor=false
	checks.no_cross_floor_shortcut=same_floor
	var original_blocks: Array=f.w.facts.floors.overrides["1"].blocked.duplicate(true)
	f.w.facts.floors.overrides["1"].blocked.append([44,82]);f.w.touch()
	var blocked: Dictionary=f.s.space.navigation.exact_floor_route(f.w,f.w.facts.actors.walker,1,[44,82],[],{},true)
	checks.structural_obstacle_remains_unreachable=not blocked.get("ok",true)
	f.w.facts.floors.overrides["1"].blocked=original_blocks;f.w.touch()
	# No participant occupies the reservation in this boundary input. Its real
	# release API removes it, then the issued route executes through real steps.
	f.s.space.release_adaptations(f.w)
	checks.real_release=not f.w.facts.adaptations.has("chair")
	var changes: int=0;var steps: int=0
	for i: int in 100:
		var previous: Array=f.w.facts.actors.walker.location.cell.duplicate()
		f.s.step();steps+=1
		if previous!=f.w.facts.actors.walker.location.cell:changes+=1
		if not f.w.facts.moves.has("walker"):break
	checks.actual_arrival_after_release=changes>0 and ConvoyTrail.point(f.w.facts.actors.walker.location.cell)==Vector2(44,82) and not f.w.facts.moves.has("walker")
	checks.final_valid=f.w.validate(content).is_empty()
	var report: Dictionary={"checks":checks,"steps":steps,"position_changes":changes,"final_location":f.w.facts.actors.walker.location.duplicate(true),"ordinary":ordinary,"local":local,"scope":"Ordinary planning ignores temporary reservations; local queries and actual permission retain them. Real arrival is checked only after actual reservation release."}
	f.s.dispose()
	var retry: Dictionary=_retry_boundary(content)
	checks.merge(retry.checks)
	report.retry=retry
	var lifts: Dictionary=_same_floor_with_lifts(content)
	checks.merge(lifts.checks)
	report.lifts=lifts
	return report

func _same_floor_with_lifts(content: HospitalContent) -> Dictionary:
	var suite: RefCounted = load("res://tests/acceptance/space.gd").new()
	suite.content = content
	var sim: HospitalSimulation = suite._transit_fixture()
	var world: WorldState = sim.world
	var first: String = suite._connection(sim)
	var added: CommandResult = suite._command(sim,"connector_build",{"definition_id":"core:VC03","floor_id":1,"cell":[52,69]})
	if not added.accepted:
		sim.dispose()
		return {"checks":{"two_lift_setup":false},"reason":added.reason}
	var second: String = str(added.changed_ids[0])
	var extended: CommandResult = suite._command(sim,"connector_extend",{"connection_id":second,"floor_id":2})
	suite._add_actor(sim,"local_walker","core:S49",[41,82])
	var target: Array = [50,82]
	var blocked: Array = world.facts.floors.overrides["1"].blocked
	blocked.append([46,82])
	world.touch()
	var valid: bool = extended.accepted and world.validate(content).is_empty()
	var before: Dictionary = world.freeze()
	var searches: int = int(sim.space.query_counts.get("transport_searches",0))
	var plan: Dictionary = sim.space.route(world,"local_walker",1,target)
	var quote: Dictionary = sim.space.travel_quote(world,"local_walker",1,target)
	var checks: Dictionary = {
		"two_lift_setup":valid,
		"local_detour_distance_and_time":plan.get("ok",false) and quote.get("ok",false) and float(plan.walking_distance)==11.0 and float(quote.walking_distance)==11.0 and plan.travel_ticks==55 and quote.travel_ticks==55,
		"local_detour_has_no_transport_search":int(sim.space.query_counts.get("transport_searches",0))==searches and plan.get("path",[]).all(func(segment: Dictionary)->bool:return segment.kind=="floor" and int(segment.floor_id)==1),
		"local_detour_quotes_read_only":before==world.freeze(),
	}
	# Complete the partition on 1F. Both ends remain reachable from 2F.
	for y: int in range(64,96):
		if y!=82: blocked.append([46,y])
	world.touch()
	var fallback: Dictionary = sim.space.route(world,"local_walker",1,target)
	var connections: Array = []
	for segment: Dictionary in fallback.get("path",[]):
		if segment.kind=="connector": connections.append([segment.connector_id,int(segment.from),int(segment.to)])
	checks.disconnected_floor_keeps_both_lift_legs = world.validate(content).is_empty() and fallback.get("ok",false) and connections==[[first,1,2],[second,2,1]]
	var requested: String = sim.space.request_move(world,"local_walker",1,target)
	var upper_floor: bool = false
	for step: int in 900:
		sim.step()
		var where: Dictionary = world.facts.actors.local_walker.location
		if where.kind=="floor" and int(where.floor_id)==2: upper_floor = true
		if not world.facts.moves.has("local_walker"): break
	checks.actual_lift_detour_arrives = requested.is_empty() and upper_floor and sim.space.at(world,"local_walker",1,target) and not world.facts.moves.has("local_walker") and world.validate(content).is_empty()
	sim.dispose()
	return {"checks":checks,"detour":plan,"connection_legs":connections,"upper_floor_reached":upper_floor,"request":requested}

func _retry_boundary(content: HospitalContent) -> Dictionary:
	var world: WorldState=HospitalFactory.create(HospitalSnapshots.uuid(),"同层失败重试保留意图",false,content)
	var sim: HospitalSimulation=HospitalSimulation.new(world,content)
	world.facts.actors["walker"]={"id":"walker","name":"walker","species_id":"core:S49","location":{"kind":"floor","floor_id":1,"cell":[44,80],"height_m":0.0},"facing":0.0,"posture":"standing"}
	for cell: Array in [[39,80],[41,80],[40,79],[40,81]]:world.facts.floors.overrides["1"].blocked.append(cell)
	world.touch()
	sim.space.request_floor_move(world,"walker",1,[40,80])
	sim.space.movement._dispatch_routes(world,1)
	var failure: Dictionary=sim.space.movement_failure(world,"walker")
	var before: Dictionary=world.facts.moves.walker.duplicate(true)
	var dispatches: int=int(sim.space.query_counts.route_dispatches)
	var waiting: String=sim.space.request_floor_move(world,"walker",1,[40.0,80.0])
	var retained: Dictionary=world.facts.moves.walker
	var checks: Dictionary={"retry_legal_unreachable_input":world.validate(content).is_empty() and failure.get("status","")=="unreachable","identical_failed_retry_keeps_floor_constraint":not waiting.is_empty() and retained.get("floor_only",false),"retry_preserves_sequence_target_and_dispatch_budget":retained.request_sequence==before.request_sequence and retained.target_floor==before.target_floor and retained.target_cell==before.target_cell and int(sim.space.query_counts.route_dispatches)==dispatches,"retry_preserves_actual_failure_feedback":sim.space.movement_failure(world,"walker")==failure}
	var atomic: Dictionary=world.freeze()
	var rejected: String=sim.space.request_floor_move(world,"walker",1,[39,80])
	checks.failed_new_target_is_atomic=not rejected.is_empty() and world.freeze()==atomic
	sim.space.request_move(world,"walker",1,[40.0,80.0])
	checks.ordinary_owner_can_release_floor_constraint=not world.facts.moves.walker.get("floor_only",false) and sim.space.movement_failure(world,"walker").is_empty()
	var result: Dictionary={"checks":checks,"last_waiting_reason":waiting,"initial_sequence":before.request_sequence,"final_sequence":world.facts.moves.walker.request_sequence}
	sim.dispose();return result
