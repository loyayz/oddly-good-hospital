extends RefCounted

# These are legal inputs immediately before selection. Actual movement, work,
# handoff and completion remain covered by OPS-13/14/16/17.
func run(content: HospitalContent) -> Dictionary:
	var builder: RefCounted = load("res://tests/acceptance/operations.gd").new()
	builder._content = content
	var safety: Dictionary = _safety(builder)
	var cleanup: Dictionary = _cleanup(builder)
	var positions: Dictionary = _positions(builder)
	for simulation: HospitalSimulation in builder._live: simulation.dispose()
	return {"ok":safety.ok and cleanup.ok and positions.ok,"details":{"safety":safety,"cleanup":cleanup,"position_full_enumeration":positions}}

func _positions(builder: RefCounted) -> Dictionary:
	var f: Dictionary = builder._new("清扫操作位完整路线对照")
	builder._staff(f,"position_cleaner","cleaner",[40.25,80])
	var environment: HospitalEnvironment = f.s.services.environment
	var valid: bool = true
	var observations: Array = []
	for blocked: bool in [false,true]:
		if blocked:
			f.w.facts.floors.overrides["1"].blocked.append([42,80])
			f.w.touch()
		for target: Array in [[42,80],[40,82],[40,80]]:
			for adjacent: bool in [false,true]:
				var expected: Dictionary = {}
				for offset: Array in ([[0,0],[-1,0],[0,-1],[0,1],[1,0]] if not adjacent else [[-1,0],[0,-1],[0,1],[1,0]]):
					var cell: Array = [int(target[0])+int(offset[0]),int(target[1])+int(offset[1])]
					if not environment._edge_open(f.w,1,target,cell,false): continue
					var route: Dictionary = f.s.space.route(f.w,"position_cleaner",1,cell)
					if route.ok and (expected.is_empty() or float(route.walking_distance)<float(expected.distance)):
						expected = {"cell":cell,"distance":route.walking_distance}
				var before: Dictionary = f.w.freeze()
				var actual: Dictionary = environment._work_position(f.w,"position_cleaner",1,target,adjacent)
				var equal: bool = actual==expected and before==f.w.freeze()
				valid = valid and equal
				observations.append({"blocked":blocked,"target":target,"adjacent":adjacent,"equal":equal,"actual":actual})
	return {"ok":valid,"observations":observations}

func _safety(builder: RefCounted) -> Dictionary:
	var f: Dictionary = builder._new("装修单元当前身体边界")
	builder._staff(f,"safety_actor","cleaner",[41,80])
	var actor: Dictionary = f.w.facts.actors.safety_actor
	var environment: HospitalEnvironment = f.s.services.environment
	var order: Dictionary = {"floor_id":1}
	var unit: Dictionary = {"cell":[42,80],"worker_id":""}
	var rect: Rect2 = f.s.space.body_rectangle(actor)
	actor.location.cell[0] = float(actor.location.cell[0])+42.0-rect.end.x
	f.s.space.sync_actor(f.w,"safety_actor")
	var before: Dictionary = f.w.freeze()
	var touching: bool = environment._unit_safe(f.w,order,unit)
	var readonly: bool = f.w.freeze()==before
	# Real movement publishes its body before the next phase reads occupancy.
	actor.location.cell[0] += 0.125
	f.s.space.sync_actor(f.w,"safety_actor")
	var entered: bool = not environment._unit_safe(f.w,order,unit)
	var batch: Dictionary = {}
	var batch_blocked: bool = not environment._unit_safe(f.w,order,unit,batch)
	var clear_unit: Dictionary = {"cell":[46,80],"worker_id":""}
	var batch_clear: bool = environment._unit_safe(f.w,order,clear_unit,batch)
	unit.worker_id = "safety_actor"
	var own_worker: bool = environment._unit_safe(f.w,order,unit) and environment._unit_safe(f.w,order,unit,batch)
	unit.worker_id = ""
	batch_blocked = batch_blocked and not environment._unit_safe(f.w,order,unit,batch)
	actor.location.cell = [45,80]
	f.s.space.sync_actor(f.w,"safety_actor")
	var departed: bool = environment._unit_safe(f.w,order,unit)
	var valid: String = f.w.validate(builder._content)
	return {"ok":touching and entered and own_worker and batch_blocked and batch_clear and departed and readonly and valid.is_empty(),"touching_edge_clear":touching,"fractional_body_entry_blocks":entered,"own_worker_excluded":own_worker,"batch_uses_same_live_body_and_per_unit_worker":batch_blocked and batch_clear,"next_boundary_reads_published_movement":departed,"query_readonly":readonly,"validation":valid}

func _cleanup(builder: RefCounted) -> Dictionary:
	var f: Dictionary = builder._new("清洁先老化后置顶及唯一派单")
	f.w.facts.sim_tick = 1000
	builder._staff(f,"cleaner_a","cleaner",[40,80])
	builder._staff(f,"cleaner_b","cleaner",[40,82])
	var environment: HospitalEnvironment = f.s.services.environment
	var aged: String = environment.spawn_dirt(f.w,"core:CL01","aged_source","aged_fact",1,[47,80])
	var pinned: String = environment.spawn_dirt(f.w,"core:CL01","pinned_source","pinned_fact",1,[44,82])
	var other: String = environment.spawn_dirt(f.w,"core:CL01","other_source","other_fact",1,[42,80])
	if "" in [aged,pinned,other]: return {"ok":false,"reason":"合法前置未生成全部污物"}
	f.w.facts.environment.dirt[aged].generated_tick = 0
	f.w.facts.environment.pinned_dirt_id = pinned
	environment.dispatch(f.w)
	var ordering: bool = f.w.facts.staff.cleaner_a.active_job_id==aged and f.w.facts.staff.cleaner_b.active_job_id==pinned and f.w.facts.environment.dirt[other].worker_id==""
	var routes: bool = true
	for id: String in [aged,pinned]:
		var patch: Dictionary = f.w.facts.environment.dirt[id]
		routes = routes and f.s.space.route(f.w,patch.worker_id,1,patch.work_cell).ok
	var unique: bool = f.w.facts.environment.dirt[aged].worker_id!=f.w.facts.environment.dirt[pinned].worker_id
	var g: Dictionary = builder._new("责任层和无操作位保留原任务")
	load("res://tests/acceptance/cleanup_structural_fields.gd").new()._floors(g.w)
	builder._staff(g,"region_cleaner","cleaner",[40,80])
	var restricted: HospitalEnvironment = g.s.services.environment
	var outside: String = restricted.spawn_dirt(g.w,"core:CL01","outside_source","outside_fact",2,[47,80])
	var blocked: String = restricted.spawn_dirt(g.w,"core:CL01","blocked_source","blocked_fact",1,[44,80])
	var reachable: String = restricted.spawn_dirt(g.w,"core:CL01","reachable_source","reachable_fact",1,[42,82])
	if "" in [outside,blocked,reachable]: return {"ok":false,"reason":"严格区域前置未生成全部污物"}
	for cell: Array in [[44,80],[43,80],[44,79],[44,81],[45,80]]: g.w.facts.floors.overrides["1"].blocked.append(cell)
	g.w.touch()
	restricted.dispatch(g.w)
	var region: bool = g.w.facts.staff.region_cleaner.active_job_id==reachable and g.w.facts.environment.dirt[outside].worker_id=="" and g.w.facts.environment.dirt[blocked].worker_id=="" and g.w.facts.environment.dirt[blocked].remaining_milli==4000 and not g.w.facts.environment.dirt[blocked].reason.is_empty()
	var validations: Array = [f.w.validate(builder._content),g.w.validate(builder._content)]
	return {"ok":ordering and unique and routes and region and validations==["",""],"aged_before_pinned_then_other":ordering,"unique_assignment":unique,"actual_work_positions_reachable":routes,"region_and_unreachable_preserve_tasks":region,"validation":validations}
