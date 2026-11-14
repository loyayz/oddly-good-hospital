extends "res://tests/acceptance/environment_empty_batch.gd"

const InspectBatch = preload("res://tests/acceptance/environment_seed_inspection.gd")
const FullSeedBatch = preload("res://tests/acceptance/environment_seed_full_reference.gd")
const CoverageCases = preload("res://tests/acceptance/environment_coverage.gd")

func run_seed_cases(database: HospitalContent, selected: Array) -> Dictionary:
	_content=database
	var methods: Dictionary={"ENV-SEED-FLOORS":_business_pair,"ENV-SEED-PRIORITY":_priority,"ENV-SEED-FRESH":_fresh,"ENV-SEED-OWNERSHIP":_ownership}
	var rows: Dictionary={}
	for id: String in selected:
		if not methods.has(id):return {"ok":false,"error":"unknown selector "+id}
		rows[id]=methods[id].call()
	return {"ok":not rows.is_empty() and rows.values().all(func(row:Dictionary)->bool:return row.ok),"cases":rows,"scope":"Borrowed floor maps and an independent copy of all floors are checked against complete business facts and coverage order."}

func _scene() -> Dictionary:
	var x: Dictionary=fixture()
	var plots: Array=HospitalSpace.floor_plots(x.world,1).duplicate(true)

	for plot: Array in plots:x.world.facts.floors.completed_top_floor[HospitalSpace.plot_key(plot)]=4
	for floor_id: int in [2,3,4]:
		x.world.facts.floors.overrides[str(floor_id)]={"plots":plots.duplicate(true),"blocked":[],"wall_edges":[],"doors":[],"paths":[]}
	x.world.facts.actors.patient_subject_1.location.cell=[43,78]
	for input: Array in [["seed_2",2,[40,78]],["seed_3",2,[43,78]],["seed_4",3,[55,88]]]:
		var visit: Dictionary=_visit(x,str(input[0]),input[2])
		x.world.register_visit(visit.id)
		x.world.facts.actors[visit.actor_id].location.floor_id=int(input[1])
	for floor_id: int in [1,2]:
		var light: String="seed_light_"+str(floor_id)
		_facility(x,light,"core:FUR19",[41,78])
		x.world.facts.facilities[light].floor_id=floor_id
		var screen: String="seed_screen_"+str(floor_id)
		_facility(x,screen,"core:FUR23",[46,78])
		x.world.facts.facilities[screen].floor_id=floor_id
	x.world.facts.research.append("core:R15")
	x.world.touch()
	x.p.ensure(x.world)
	var result: Dictionary={"facts":x.world.freeze(),"validation":x.world.validate(_content)}
	_release_fixture(x)
	return result

func _release_fixture(x: Dictionary) -> void:
	x.e.waiting_life=null
	x.l.environment=null
	x.p.environment=null
	x.p.waiting_life=null
	x.c.recruitment=null
	x.a.dispose()

func _simulation(facts: Dictionary, database: HospitalContent, batch: RefCounted) -> Dictionary:
	var sim:=HospitalSimulation.new(WorldState.new(facts.duplicate(true)),database)
	sim.services.experience.sample_workers_enabled=true
	sim.services.experience.sample_worker_tasks=4
	sim.services.experience.sample_worker_diagnostics=true
	sim.services.experience._worker_sample_batch=batch
	return {"sim":sim,"world":sim.world,"e":sim.services.environment,"p":sim.services.experience,"batch":batch}

func _key(floor_id: int, cell: Array, radius: int, noise: bool) -> String:
	return "%d:%d:%d:%d:%d" % [floor_id,int(cell[0]),int(cell[1]),radius,int(noise)]

func _modes(source: HospitalEnvironment) -> Array:
	var rules: Dictionary=source.content.balance.environment
	return [[int(rules.upgraded_range_cells),false],[int(rules.range_cells),false],[int(rules.range_cells),true]]

func _warm(x: Dictionary) -> void:
	# Real coverage API inputs populate all three key classes. [43,78] is
	# deliberately left cold for two actual sample requests to use native BFS.
	x.e.begin_query(x.world)
	for floor_id: int in [1,2,3,4]:
		var edges: Dictionary=x.e._coverage_edges(x.world,floor_id)
		for cell: Array in [[40,78],[60,90]]:
			for mode: Array in _modes(x.e):x.e._coverage(x.world,floor_id,cell,int(mode[0]),bool(mode[1]),edges)
	x.e.end_query()

func _cache_values(source: HospitalEnvironment) -> Dictionary:
	var result: Dictionary={}
	for floor_id: int in source._coverage_cache:
		var coverage: Dictionary=source._coverage_cache[floor_id].coverage
		result[floor_id]={"order":coverage.keys(),"values":coverage.duplicate(true)}
	return result

func _closed(x: Dictionary) -> bool:
	if not x.e._query.is_empty() or x.e._query_depth!=0 or not x.sim.space._route_queries.is_empty():return false
	for job: RefCounted in x.batch._jobs:
		if job.world!=null or not job.environment.coverage_seed.is_empty() or not job.environment._query.is_empty():return false
	return true

func _sample_pair(control: Dictionary, current: Dictionary) -> Dictionary:
	for x: Dictionary in [control,current]:
		x.world.facts.sim_tick=int(x.world.facts.patient_experience.experience.subject_0.next_anger_tick)
		x.p.sample(x.world)
	var a: Dictionary=control.p.sample_worker_report().last_batch
	var b: Dictionary=current.p.sample_worker_report().last_batch
	var same_protocol: bool=a.requested==b.requested and a.processed==b.processed and a.consumed==b.consumed and a.main_empty_observations==b.main_empty_observations and a.jobs.size()==b.jobs.size()
	var valid: String=control.world.validate(_content)+current.world.validate(_content)
	return {"ok":control.world.freeze()==current.world.freeze() and _cache_values(control.e)==_cache_values(current.e) and same_protocol and _closed(control) and _closed(current) and valid.is_empty(),"complete_business_facts_equal":control.world.freeze()==current.world.freeze(),"coverage_values_and_insertion_order_equal":_cache_values(control.e)==_cache_values(current.e),"same_complete_requests_and_worker_protocol":same_protocol,"validation":valid,"requested":b.requested,"consumed":b.consumed,"main_empty":b.main_empty_observations,"jobs":b.jobs.size()}

func _business_pair() -> Dictionary:
	var input: Dictionary=_scene()
	var control: Dictionary=_simulation(input.facts,_content,FullSeedBatch.new())
	var current: Dictionary=_simulation(input.facts,_content,InspectBatch.new())
	_warm(control);_warm(current)
	var retained: Dictionary={3:current.e._coverage_cache[3].coverage,4:current.e._coverage_cache[4].coverage}
	var retained_values: Dictionary={3:retained[3].duplicate(true),4:retained[4].duplicate(true)}
	var report: Dictionary=_sample_pair(control,current)
	var seed: Dictionary=current.batch.captured_seed
	var checks: Dictionary={"legal_input":input.validation.is_empty(),"all_business_results":report.ok,"four_real_jobs_and_all_five_observations":report.jobs==4 and report.requested==5 and report.consumed==5 and report.main_empty==1,"worker_floors_only":seed.has(1) and seed.has(2) and not seed.has(3) and not seed.has(4),"full_reference_keeps_all_history":control.batch.captured_seed.has(3) and control.batch.captured_seed.has(4),"shared_readonly_seed":current.batch.shared_seed and seed.is_read_only(),"native_miss_keeps_real_solver":current.p.sample_worker_report().coverage_native_calls>0,"unrequested_history_retained":is_same(retained[3],current.e._coverage_cache[3].coverage) and is_same(retained[4],current.e._coverage_cache[4].coverage) and retained[3]==retained_values[3] and retained[4]==retained_values[4]}
	for floor_id: int in [1,2]:
		checks["readonly_floor_"+str(floor_id)]=seed[floor_id].is_read_only() and is_same(seed[floor_id].retained,current.e._coverage_cache[floor_id].coverage)
		for mode: Array in _modes(current.e):
			var key: String=_key(floor_id,[40,78],int(mode[0]),bool(mode[1]))
			checks["mode_"+key]=seed[floor_id].retained.has(key) and is_same(seed[floor_id].retained[key],current.e._coverage_cache[floor_id].coverage[key])
	control.sim.dispose();current.sim.dispose()
	return {"ok":not checks.values().has(false),"checks":checks,"sample":report}

func _priority() -> Dictionary:
	var input: Dictionary=_scene()
	var x: Dictionary=_simulation(input.facts,_content,InspectBatch.new())
	_warm(x)
	var requests: Array=[[1,[40.75,78.25],null,null],[2,[40,78],null,null]]
	x.e.begin_query(x.world)
	x.e._prepare_facility_sources(x.world);x.e._prepare_sample_sources(x.world)
	var positive: String=_key(1,[40,78],int(_content.balance.environment.upgraded_range_cells),false)
	var negative: String=_key(1,[40,78],int(_content.balance.environment.range_cells),false)
	var null_key: String=_key(1,[40,78],int(_content.balance.environment.range_cells),true)
	var old: Dictionary={"retained":0};var now: Dictionary={"current":0};var empty: Dictionary={}
	# Artificial payloads check mapping precedence only. No observation is
	# executed against these deliberately non-geometric dictionaries.
	x.e._coverage_cache[1].coverage[positive]=old
	x.e._coverage_cache[1].coverage[null_key]={"obsolete":0}
	x.e._query.coverage={1:{positive:now,negative:empty,null_key:null}}
	var original: Dictionary=x.world.freeze()
	var source_keys: Array=x.e._coverage_cache[1].coverage.keys()
	var seed: Dictionary=x.batch._prepare_coverage_seed(x.e,requests)
	var complete: Dictionary=FullSeedBatch.new()._prepare_coverage_seed(x.e,requests)
	var worker: RefCounted=Batch.WorkerEnvironment.new(_content,HospitalSpace.new(_content))
	worker.coverage_seed=seed
	var checks: Dictionary={"legal_world":input.validation.is_empty(),"current_overrides_history":is_same(worker._cached_coverage(1,positive),now)
		and is_same(complete[1].current[positive],now),"empty_dictionary_is_hit":is_same(worker._cached_coverage(1,negative),empty),
		"borrows_source_maps":is_same(seed[1].retained,x.e._coverage_cache[1].coverage) and is_same(seed[1].current,x.e._query.coverage[1]),
		"readonly_descriptors":seed.is_read_only() and seed[1].is_read_only(),
		"source_maps_and_payloads_not_frozen":not seed[1].retained.is_read_only() and not seed[1].current.is_read_only() and not now.is_read_only() and not empty.is_read_only(),
		"history_membership_not_changed":source_keys==x.e._coverage_cache[1].coverage.keys(),"world_readonly":x.world.freeze()==original}
	checks.current_null_keeps_a_miss=seed[1].current.has(null_key) and seed[1].current[null_key]==null and worker._cached_coverage(1,null_key)==null
	var private_value: Dictionary={}
	worker._coverage_cache={1:{"coverage":{positive:private_value}}}
	checks.private_overlay_precedes_seed=is_same(worker._cached_coverage(1,positive),private_value)
	worker.begin_query(x.world)
	worker._query.edges={}
	worker._coverage_cache={}
	worker._coverage_edges(x.world,1)
	checks.rebuilt_floor_rejects_previous_seed=worker._cached_coverage(1,positive)==null
	worker.end_query()
	worker.coverage_seed={};worker._coverage_cache={}
	x.e._query.coverage={};x.e.end_query();x.sim.dispose()
	return {"ok":not checks.values().has(false),"checks":checks,"scope":"Internal seed map semantics only; marker payloads do not claim real coverage or environmental values."}

func _fresh() -> Dictionary:
	var input: Dictionary=_scene()
	var control: Dictionary=_simulation(input.facts,_content,FullSeedBatch.new())
	var current: Dictionary=_simulation(input.facts,_content,InspectBatch.new())
	_warm(control);_warm(current)
	var rows: Array=[]
	for boundary: String in ["initial","repeat_same_source","actor","layout","facts_replacement","new_world","new_content_instance"]:
		if boundary=="actor":
			for x: Dictionary in [control,current]:
				var actor: Dictionary=x.world.facts.actors.patient_subject_0
				# Independent next observation input, not a claim of completed travel.
				actor.location.floor_id=2;actor.location.cell=[45.25,79.5]
				x.world.touch(false);x.sim.space.sync_actor(x.world,actor.id)
		if boundary=="layout":
			for x: Dictionary in [control,current]:
				x.world.facts.facilities.seed_light_1.cell=[47,80]
				x.world.touch()
		if boundary=="facts_replacement":
			for x: Dictionary in [control,current]:x.world.facts=x.world.freeze()
		if boundary in ["new_world","new_content_instance"]:
			var database: HospitalContent=HospitalContent.new() if boundary=="new_content_instance" else _content
			var old_control: Dictionary=control;var old_current: Dictionary=current
			control=_simulation(old_control.world.freeze(),database,old_control.batch)
			current=_simulation(old_current.world.freeze(),database,old_current.batch)
			old_control.sim.dispose();old_current.sim.dispose()
		var row: Dictionary=_sample_pair(control,current)
		row.boundary=boundary
		row.borrowers_released=_closed(control) and _closed(current)
		row.same_seed_for_all_jobs=current.batch.shared_seed
		row.ok=row.ok and row.borrowers_released and row.same_seed_for_all_jobs
		rows.append(row)
	control.sim.dispose();current.sim.dispose()
	return {"ok":input.validation.is_empty() and rows.all(func(row:Dictionary)->bool:return row.ok),"rows":rows,"scope":"Same complete observations and business facts at named legal read boundaries; content case changes content instance ownership, not game rules."}

func _ownership() -> Dictionary:
	var input: Dictionary=_scene()
	var x: Dictionary=_simulation(input.facts,_content,InspectBatch.new())
	_warm(x)
	x.e.begin_query(x.world)
	x.e._prepare_facility_sources(x.world);x.e._prepare_sample_sources(x.world)
	var edges: Dictionary=x.e._coverage_edges(x.world,1)
	# These are calculation inputs for the coverage lookup; the live actor body
	# and its location are never changed to manufacture completed travel.
	var cell: Array[float]=[40.75,78.25]
	var request: Array=[1,cell,null,null]
	var requests: Array[Array]=[request,request.duplicate()]
	var before: Dictionary=x.world.freeze()
	var history: Dictionary=x.e._coverage_cache[1].coverage
	var facilities: Dictionary=x.e._query.facilities
	var samples: Dictionary=x.e._query.samples
	var edge_maps: Dictionary=x.e._query.edges
	var history_keys: Array=history.keys()
	var history_values: Dictionary=history.duplicate(true)
	for mode: Array in _modes(x.e):x.e._coverage(x.world,1,cell,int(mode[0]),bool(mode[1]),edges)
	var query_coverage: Dictionary=x.e._query.coverage
	var query_floor: Dictionary=query_coverage[1]
	var query_before: Dictionary=query_coverage.duplicate(true)
	var seed: Dictionary=x.batch._prepare_coverage_seed(x.e,requests)
	var checks: Dictionary={"legal_input":input.validation.is_empty(),"typed_cells_and_requests_unchanged":cell.is_typed() and cell.get_typed_builtin()==TYPE_FLOAT and requests.is_typed() and requests.get_typed_builtin()==TYPE_ARRAY and cell[0]==40.75 and cell[1]==78.25 and is_same(request[1],cell) and is_same(requests[0],request),"request_containers_not_frozen":not cell.is_read_only() and not request.is_read_only() and not requests.is_read_only(),"source_roots_preserve_identity":is_same(history,x.e._coverage_cache[1].coverage) and is_same(facilities,x.e._query.facilities) and is_same(samples,x.e._query.samples) and is_same(edge_maps,x.e._query.edges) and is_same(query_coverage,x.e._query.coverage) and is_same(query_floor,x.e._query.coverage[1]),"source_values_order_and_mutability_preserved":history.keys()==history_keys and history==history_values and query_coverage==query_before and not history.is_read_only() and not query_floor.is_read_only(),
		"one_entry_for_two_requests_on_the_floor":seed.size()==1,"readonly_descriptors_borrow_both_maps":not is_same(seed,query_coverage)
		and is_same(seed[1].current,query_floor) and is_same(seed[1].retained,history) and seed.is_read_only() and seed[1].is_read_only()}
	var worker: RefCounted=Batch.WorkerEnvironment.new(_content,HospitalSpace.new(_content))
	worker.begin_query(x.world);worker._query.edges[1]=edges;worker.coverage_seed=seed
	for mode: Array in _modes(x.e):
		var key: String=_key(1,cell,int(mode[0]),bool(mode[1]))
		var payload: Dictionary=query_floor[key]
		var result: Dictionary=worker._coverage(x.world,1,cell,int(mode[0]),bool(mode[1]),edges)
		checks["borrow_same_payload_"+key]=is_same(seed[1].current[key],payload) and is_same(result,payload) and not payload.is_read_only()
		var cold: RefCounted=Batch.WorkerEnvironment.new(_content,HospitalSpace.new(_content))
		cold.begin_query(x.world);cold._query.edges[1]=edges
		var solved: Dictionary=cold._coverage(x.world,1,cell,int(mode[0]),bool(mode[1]),edges)
		checks["cold_full_native_result_"+key]=solved==payload and solved.keys()==payload.keys() and cold.space.query_counts.get("environment_coverage_native_calls",0)==1 and cold.space.query_counts.get("environment_coverage_fallbacks",0)==0
		cold.end_query()
	checks.worker_queries_do_not_mutate_source=history.keys()==history_keys and history==history_values and query_coverage==query_before
	checks.seed_hits_need_no_native_or_fallback=worker.space.query_counts.get("environment_coverage_native_calls",0)==0 and worker.space.query_counts.get("environment_coverage_fallbacks",0)==0
	worker.end_query();worker.coverage_seed={}
	x.e.end_query()
	checks.complete_world_readonly=x.world.freeze()==before
	x.sim.dispose()
	return {"ok":not checks.values().has(false),"checks":checks,"scope":"Typed request arrays and real fractional-origin coverage calculation; independent immutable wrapper maps borrow actual same-source payloads. No live body is relocated and no completion is fabricated."}
