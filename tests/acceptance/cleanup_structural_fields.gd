extends RefCounted

var _content: HospitalContent

func _floors(world: WorldState) -> void:
	var plots: Array = HospitalSpace.floor_plots(world,1).duplicate(true)
	world.facts.floors.completed_top_floor = {}
	for plot: Array in plots: world.facts.floors.completed_top_floor[HospitalSpace.plot_key(plot)] = 2

	world.facts.floors.overrides["2"] = {"plots":plots,"blocked":[],"doors":[],"paths":[]}
	world.facts.connectors["cleanup_lift"] = {"id":"cleanup_lift","definition_id":"core:VC03","first_floor":1,"last_floor":2,"cell":[54,81],"footprint":[7,7],"rotation":0,"anchor":[54,88],"repair_cell":[61,88],"floor_id":1,"phase":"idle","riders":[],"remaining_ticks":0,"condition":100.0,"failed":false,"pending_failure":false,"use_receipts":{},"paid_cost":3200,"used":false}
	LiftController.initialize(world.facts.connectors.cleanup_lift)

func _input(builder: RefCounted, mode: String) -> Dictionary:
	var f: Dictionary = builder._new("清洁派工："+mode)
	f.w.facts.sim_tick = 1000
	var origin: Array = [40.25,80] if mode=="fractional" else [40,80]
	if mode=="blocked_stub": origin = [44.75,80]
	var setup_error: String = ""
	if mode=="equal_work_distance":
		origin = [44,84]
		var wall: CommandResult = builder._command(f,"build_wall",{"floor_id":1,"edges":[{"axis":"y","line":44,"low":84,"high":85}]})
		if not wall.accepted: setup_error = wall.reason
	builder._staff(f,"cleaner_a","cleaner",origin)
	if mode=="priority": builder._staff(f,"cleaner_b","cleaner",[40,82])
	if mode=="wide": f.w.facts.actors.cleaner_a.species_id = "core:S53"
	if mode in ["single_lift","single_lift_cross_floor","multiple_lifts","assigned_floor"]: _floors(f.w)
	if mode in ["single_lift_cross_floor","multiple_lifts"]: f.w.facts.staff.cleaner_a.cleaning_floor = 2
	if mode=="multiple_lifts":
		f.w.touch()
		var second: CommandResult = builder._command(f,"connector_build",{"definition_id":"core:VC03","floor_id":1,"cell":[42,72]})
		if second.accepted:
			var extension: CommandResult = builder._command(f,"connector_extend",{"connection_id":second.changed_ids[0],"floor_id":2})
			if not extension.accepted: setup_error = extension.reason
		else: setup_error = second.reason
	var targets: Array = [[1,[47,80]],[1,[44,82]],[1,[42,80]]]
	if mode=="equal_grid_distance": targets = [[1,[42,80]],[1,[40,82]]]
	if mode=="equal_work_distance": targets = [[1,[42,84]]]
	if mode=="wide": targets = [[1,[43,80]],[1,[42,82]]]
	if mode=="blocked_stub": targets = [[1,[38,82]],[1,[42,82]]]
	if mode in ["single_lift","multiple_lifts"]: targets = [[2,[42,80]],[2,[46,82]],[1,[42,82]]]
	if mode=="single_lift_cross_floor": targets = [[2,[42,80]],[2,[46,82]]]
	if mode=="assigned_floor": targets = [[1,[48,82]],[2,[40,80]],[2,[41,80]]]
	if mode=="unavailable": f.w.facts.staff.cleaner_a.on_shift = false
	var dirt_ids: Array = []
	if mode=="priority_unreachable": targets = [[1,[50,80]],[1,[42,82]],[1,[38,82]]]
	for index: int in targets.size():
		var id: String = f.s.services.environment.spawn_dirt(f.w,"core:CL01","field_source_"+str(index),"field_spill_"+str(index),int(targets[index][0]),targets[index][1])
		dirt_ids.append(id)
	if not dirt_ids.has(""):
		if mode in ["priority","wide","priority_unreachable"]: f.w.facts.environment.dirt[dirt_ids[0]].generated_tick = 0
		if mode=="older_first": f.w.facts.environment.dirt[dirt_ids[0]].generated_tick = f.w.sim_tick-1
		if mode in ["priority","priority_unreachable"]: f.w.facts.environment.pinned_dirt_id = dirt_ids[1]
		if mode=="assigned_floor":
			f.w.facts.environment.dirt[dirt_ids[1]].generated_tick = 0
			f.w.facts.environment.pinned_dirt_id = dirt_ids[1]
	if mode=="blocked_stub": f.w.facts.floors.overrides["1"].blocked.append([44,80])
	if mode=="multiple_lifts":
		for y: int in range(81,84):
			for x: int in range(41,44): f.w.facts.floors.overrides["1"].blocked.append([x,y])
	if mode in ["wide","priority_unreachable"]:
		for y: int in range(64,96): f.w.facts.floors.overrides["1"].blocked.append([44,y])
	f.w.touch()
	# Complete owner initialization after declaring the additional built floors.
	f.s._ensure_services()
	return {"facts":f.w.freeze(),"mode":mode,"dirt_ids":dirt_ids,"origin":origin,"validation":f.w.validate(_content) if setup_error.is_empty() else setup_error,"generated_all_dirt":not dirt_ids.has("")}

func _check(input: Dictionary) -> Dictionary:
	var world: WorldState = WorldState.new(input.facts.duplicate(true))
	var sim: HospitalSimulation = HospitalSimulation.new(world,_content)
	var patch_ids: Array = input.dirt_ids
	var original_environment: Dictionary = input.facts.environment
	var original_patches: Dictionary = original_environment.dirt
	var ordered: Dictionary = {
		"priority":[0,1], "priority_unreachable":[1], "older_first":[0], "fractional":[2], "equal_grid_distance":[0], "equal_work_distance":[0],
		"blocked_stub":[], "wide":[0], "single_lift":[2], "single_lift_cross_floor":[0], "multiple_lifts":[0],
		"assigned_floor":[0], "unavailable":[],
	}
	var expected: Array = []
	for index: int in ordered[input.mode]: expected.append(patch_ids[index])
	sim.services.environment.dispatch(world)
	var assigned: Array = []
	var real_routes: bool = true
	for id: String in world.staff_ids("cleaner"):
		var job_id: String = world.facts.staff[id].get("active_job_id","")
		if job_id.is_empty(): continue
		var patch: Dictionary = world.facts.environment.dirt[job_id]
		assigned.append(job_id)
		real_routes = real_routes and patch.worker_id==id and patch.phase=="travelling" and sim.space.route(world,id,int(patch.floor_id),patch.work_cell).ok
	var untouched_work: bool = world.facts.environment.dirt.keys()==original_patches.keys()
	for id: String in world.facts.environment.dirt:
		var patch: Dictionary = world.facts.environment.dirt[id]
		var original: Dictionary = original_patches[id]
		untouched_work = untouched_work and patch.remaining_milli==original.remaining_milli and patch.generated_tick==original.generated_tick and patch.contributions==original.contributions
	var checks: Dictionary = {
		"complete_legal_input":input.validation.is_empty() and input.generated_all_dirt,
		"ordered_unique_assignments":assigned==expected,
		"reachable_owned_work_positions":real_routes,
		"all_tasks_keep_work_and_age":untouched_work,
		"pinned_job_unchanged":original_environment.pinned_dirt_id==world.facts.environment.pinned_dirt_id,
		"random_streams_unchanged":input.facts.rng==world.facts.rng,
		"scopes_closed":sim.space._route_queries.is_empty(),
		"valid_final_world":world.validate(_content).is_empty(),
	}
	if input.mode=="priority_unreachable":
		var blocked: Dictionary = world.facts.environment.dirt[patch_ids[0]]
		checks.unreachable_job_keeps_owner_empty_and_reason = blocked.worker_id.is_empty() and not blocked.reason.is_empty()
	if input.mode=="multiple_lifts":
		checks.other_floor_untouched = world.facts.environment.dirt[patch_ids[2]]==original_patches[patch_ids[2]]
	if input.mode=="wide":
		var patch: Dictionary = world.facts.environment.dirt[patch_ids[0]]
		checks.complete_body_edge_keeps_zero_walk_operation = patch.work_cell==[40,80]
	if input.mode=="equal_work_distance":
		var right: Dictionary = sim.space.route_cost(world,"cleaner_a",1,[43,84])
		var above: Dictionary = sim.space.route_cost(world,"cleaner_a",1,[42,83])
		var patch: Dictionary = world.facts.environment.dirt[patch_ids[0]]
		checks.wall_creates_equal_walk_distances = right.get("walking_distance",-1)==3 and above.get("walking_distance",-1)==3
		checks.original_contact_order_breaks_tie = patch.get("work_cell",[])==[42,83]
	if input.mode=="blocked_stub":
		checks.literal_current_body_is_clear = not sim.space.body_rectangle(world.facts.actors.cleaner_a).intersects(Rect2(44,80,1,1),false)
	var validation: String = world.validate(_content)
	sim.dispose()
	return {"ok":not checks.values().has(false),"mode":input.mode,"checks":checks,"expected":expected,"assigned":assigned,"input_validation":input.validation,"validation":validation}

func _reassignment(builder: RefCounted) -> Dictionary:
	var f: Dictionary = builder._new("同层多人和改派交接")
	_floors(f.w)
	builder._staff(f,"cleaner_a","cleaner",[40,80])
	builder._staff(f,"cleaner_b","cleaner",[40,82])
	var env: HospitalEnvironment = f.s.services.environment
	var ground: String = env.spawn_dirt(f.w,"core:CL01","ground","ground",1,[40,80])
	var upper_a: String = env.spawn_dirt(f.w,"core:CL01","upper_a","upper_a",2,[42,80])
	var upper_b: String = env.spawn_dirt(f.w,"core:CL01","upper_b","upper_b",2,[46,82])
	if "" in [ground,upper_a,upper_b]: return {"ok":false,"reason":"合法清扫任务未生成"}
	var dirt: Dictionary = f.w.facts.environment.dirt
	builder._work_tick(f,"environment")
	var progress: Dictionary = dirt[ground].duplicate(true)
	var checks: Dictionary = {"actual_partial_work":progress.worker_id=="cleaner_a" and progress.remaining_milli>0 and progress.remaining_milli<progress.total_milli}
	var start: Dictionary = f.w.facts.actors.cleaner_a.location.duplicate(true)
	var panel := HospitalEnvironmentPanel.new()
	panel.simulation = f.s
	panel.floor_id = 2
	panel.build_controls()
	var applied: Array = []
	panel.command_requested.connect(func(kind: String, payload: Dictionary) -> void: applied.append(builder._command(f,kind,payload,"floor_a").accepted))
	for button: Node in panel.get_children():
		if button is Button and button.text=="改派到本层" and not button.disabled: button.pressed.emit()
	panel.free()
	checks.reassigned_in_place = applied==[true] and f.w.facts.actors.cleaner_a.location==start and dirt[ground].worker_id=="" and dirt[ground].phase=="queued"
	checks.kept_progress = dirt[ground].remaining_milli==progress.remaining_milli and dirt[ground].contributions==progress.contributions and dirt[ground].generated_tick==progress.generated_tick
	var saved: Dictionary = f.w.freeze()
	checks.command_retry = builder._command(f,"assign_cleaning_floor",{"staff_id":"cleaner_a","floor_id":2},"floor_a").accepted and f.w.freeze()==saved
	checks.invalid_floor_atomic = not builder._command(f,"assign_cleaning_floor",{"staff_id":"cleaner_a","floor_id":3}).accepted and f.w.freeze()==saved
	checks.non_cleaner_atomic = not builder._command(f,"assign_cleaning_floor",{"staff_id":"unknown","floor_id":1}).accepted and f.w.freeze()==saved
	var invalid: Dictionary = saved.duplicate(true)
	invalid.staff.cleaner_a.cleaning_floor = 3
	checks.reject_unbuilt_saved_duty = not WorldState.new(invalid).validate(_content).is_empty()
	var restored: Dictionary = builder._restore(f)
	env = restored.s.services.environment
	var world: WorldState = restored.w
	dirt = world.facts.environment.dirt
	env.dispatch(world)
	checks.other_cleaner_takes_partial = dirt[ground].worker_id=="cleaner_b" and dirt[ground].remaining_milli==progress.remaining_milli
	checks.restored_duty = HospitalEnvironment.cleaning_floor(world.facts.staff.cleaner_a)==2 and dirt[upper_a].worker_id=="cleaner_a"
	var other: CommandResult = builder._command(restored,"assign_cleaning_floor",{"staff_id":"cleaner_b","floor_id":2})
	env.dispatch(world)
	checks.shared_duty_distinct_jobs = other.accepted and dirt[upper_a].worker_id=="cleaner_a" and dirt[upper_b].worker_id=="cleaner_b" and dirt[ground].worker_id==""
	env.advance(world)
	checks.real_departure = world.facts.moves.has("cleaner_a") and world.facts.actors.cleaner_a.location==start and dirt[upper_a].remaining_milli==dirt[upper_a].total_milli
	var returned: CommandResult = builder._command(restored,"assign_cleaning_floor",{"staff_id":"cleaner_a","floor_id":1})
	checks.release_while_walking = returned.accepted and not world.facts.moves.has("cleaner_a") and world.facts.actors.cleaner_a.location==start and dirt[upper_a].worker_id=="" and dirt[upper_b].worker_id=="cleaner_b"
	checks.valid_world = world.validate(_content).is_empty()
	return {"ok":not checks.values().has(false),"mode":"reassign","checks":checks}

func _deduplicated_requests(builder: RefCounted) -> Dictionary:
	var input: Dictionary=_input(builder,"priority")
	var world: WorldState = WorldState.new(input.facts.duplicate(true))
	var sim: HospitalSimulation = HospitalSimulation.new(world,_content)
	var before: Dictionary = world.freeze()
	var request: Dictionary={"actor_id":"cleaner_a","floor_id":1,"root":Vector2i(40,80)}
	var requests: Array=[request,request.duplicate(true),request.duplicate(true)]
	sim.space.begin_dynamic_route_query(world)
	sim.space._navigation.prepare_structural_field_requests(sim.space,world,requests)
	var once: int=int(sim.space.query_counts.get("native_field_requests",0))
	sim.space._navigation.prepare_structural_field_requests(sim.space,world,requests)
	var checks: Dictionary={"legal_source":input.validation.is_empty() and world.validate(_content).is_empty(),"duplicate_roots_build_one_field":once==1,"prepared_roots_do_not_build_again":int(sim.space.query_counts.get("native_field_requests",0))==once,"facts_and_rng_unchanged":world.freeze()==before}
	sim.space.end_route_query()
	checks.closed_query=sim.space._route_queries.is_empty()
	sim.dispose()
	return {"ok":not checks.values().has(false),"mode":"duplicate_explicit_roots","checks":checks}

func run(content: HospitalContent) -> Dictionary:
	_content = content
	var builder: RefCounted = load("res://tests/acceptance/operations.gd").new()
	builder._content = content
	var rows: Array = []
	for mode: String in ["priority","priority_unreachable","older_first","fractional","equal_grid_distance","equal_work_distance","blocked_stub","wide","single_lift","single_lift_cross_floor","multiple_lifts","assigned_floor","unavailable"]:
		rows.append(_check(_input(builder,mode)))
	rows.append(_reassignment(builder))
	rows.append(_deduplicated_requests(builder))
	for simulation: HospitalSimulation in builder._live: simulation.dispose()
	return {"checks":{"cleanup_assignment_and_fallbacks":rows.all(func(row: Dictionary)->bool:return row.ok)},"rows":rows}
