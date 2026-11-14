extends RefCounted

enum RowSlot { FLOOR_ID, CELL, OBSERVATION, COVERAGE, SIZE }

# Read-only observation workers. Every mutable service and result slot has one job
# owner; the main world and prepared source values are borrowed until the barrier.
class WorkerEnvironment extends HospitalEnvironment:
	var coverage_seed: Dictionary = {}
	func _cached_coverage(floor_id: int, key: String) -> Variant:
		var previous: Variant = super._cached_coverage(floor_id,key)
		if previous!=null: return previous
		# _coverage_edges replaces rebuilt floors with source-bearing entries,
		# invalidating every historical seed value for that floor.
		var local_entry: Variant = _coverage_cache.get(floor_id)
		if local_entry!=null and local_entry.has("source"): return null
		var seed_entry: Variant = coverage_seed.get(floor_id)
		if seed_entry==null: return null
		var current: Dictionary = seed_entry.current
		return current[key] if current.has(key) else seed_entry.retained.get(key)
	var _owned_diagnostics: bool = false
	var _owned_fast_checks: int = 0
	var _owned_fallback_checks: int = 0
	func _owned_at(world: WorldState, floor_id: int, cell: Vector2i) -> bool:
		if _query.get("worker_owned_prepared",false)!=true or _query_depth<=0 or not is_same(_query.get("world"),world) or space==null or space.get_script()!=preload("res://game/building/hospital_space.gd"):
			if _owned_diagnostics: _owned_fallback_checks += 1
			return super._owned_at(world,floor_id,cell)
		var raw_floors: Variant = _query.get("edges")
		if not raw_floors is Dictionary:
			if _owned_diagnostics: _owned_fallback_checks += 1
			return super._owned_at(world,floor_id,cell)
		var floors: Dictionary = raw_floors
		var raw_edge: Variant = floors.get(floor_id)
		if not raw_edge is Dictionary:
			if _owned_diagnostics: _owned_fallback_checks += 1
			return super._owned_at(world,floor_id,cell)
		var edge: Dictionary = raw_edge
		var raw_owned: Variant = edge.get("owned")
		if not raw_owned is Dictionary:
			if _owned_diagnostics: _owned_fallback_checks += 1
			return super._owned_at(world,floor_id,cell)
		if _owned_diagnostics: _owned_fast_checks += 1
		if floor_id<1 or cell.x<0 or cell.y<0 or cell.x>=96 or cell.y>=96: return false
		var owned: Dictionary = raw_owned
		return owned.has(Vector2i(cell.x/32,cell.y/32))

class SampleJob extends RefCounted:
	var environment: WorkerEnvironment
	var world: WorldState
	var requests: Array = []
	var processed: int = 0
	var thread_id: int = 0
	var coverage_lookups: int = 0
	var elapsed_us: int = 0
	var diagnostics: bool = false
	func _init(database: HospitalContent) -> void:
		environment = WorkerEnvironment.new(database,HospitalSpace.new(database))
	func prepare(source: HospitalEnvironment, current: WorldState, batch: Array, seed: Dictionary, diagnostic_times: bool = false, bounds: Variant = null) -> void:
		world = current
		requests = batch
		processed = 0
		thread_id = 0
		coverage_lookups = 0
		elapsed_us = 0
		diagnostics = diagnostic_times
		environment._owned_diagnostics = diagnostic_times
		environment._owned_fast_checks = 0
		environment._owned_fallback_checks = 0
		environment.begin_query(current)
		environment._query.facilities = source._query.facilities
		environment._query.screens = source._query.screens
		environment._query.samples = source._query.samples
		environment._query.facilities_ready = true
		environment._query.samples_ready = true
		environment._query.edges = source._query.edges.duplicate()
		# The prepared owned projection belongs to this canonical source only;
		# custom observation inputs retain the original ownership query.
		environment._query.worker_owned_prepared = current.facts.floors.has("completed_top_floor") and source.get_script()==preload("res://game/operations/environment_service.gd") and source.space!=null and source.space.get_script()==preload("res://game/building/hospital_space.gd") and source._query_depth>0 and is_same(source._query.get("world"),current)
		if environment._query.worker_owned_prepared and bounds is Dictionary:
			environment._query.observation_bounds = bounds
			environment._query.observation_bounds_complete = true
		environment._positive_definitions = source._positive_definitions.duplicate()
		environment._coverage_cache = {}
		environment.coverage_seed = seed
		if diagnostics:
			# HospitalSpace also uses counters whose keys are initialized once.
			for key: String in environment.space.query_counts:
				environment.space.query_counts[key] = 0
	func run() -> void:
		var started: int = Time.get_ticks_usec() if diagnostics else 0
		for index: int in requests.size():
			var request: Array = requests[index]
			environment._query.coverage = {}
			var observation: Dictionary = environment.sample_at(world,int(request[RowSlot.FLOOR_ID]),request[RowSlot.CELL])
			var coverage: Dictionary = environment._query.coverage
			request[RowSlot.OBSERVATION] = observation
			request[RowSlot.COVERAGE] = coverage
			# This job's next request may reuse every earlier result. The per-query
			# map is merged once when the main thread first reads this location.
			for floor_id: int in coverage:
				if diagnostics: coverage_lookups += (coverage[floor_id] as Dictionary).size()
				var previous: Dictionary = environment._coverage_cache.get_or_add(floor_id,{"coverage":{}})
				previous.coverage.merge(coverage[floor_id])
			processed += 1
		if diagnostics: elapsed_us = Time.get_ticks_usec()-started
		if diagnostics: thread_id = OS.get_thread_caller_id()
	func release_borrowed() -> void:
		world = null
		requests = []
		environment._query = {}
		environment._query_depth = 0
		environment._coverage_cache = {}
		environment.coverage_seed = {}
		environment._facility_sources = {}
		environment._owned_diagnostics = false
		environment._owned_fast_checks = 0
		environment._owned_fallback_checks = 0

var _jobs: Array = []
var _content: HospitalContent
var _rows: Dictionary = {}
var _default_observation: Dictionary = {}
var _diagnostics: bool = false
var _timing: Dictionary = {}
var _apply_started: int = 0
var _last: Dictionary = {}
var _stats: Dictionary = {"batches":0,"jobs":0,"processed":0,"consumed":0,"failed_batches":0,"main_empty_observations":0}

func prepare(world: WorldState, source: HospitalEnvironment, visit_ids: Array, task_count: int, diagnostics: bool, visit_places: Array = []) -> bool:
	_diagnostics = diagnostics
	_timing.clear()
	_rows.clear()
	if _diagnostics:
		for key: String in ["coverage_distinct_lookups","coverage_native_calls","coverage_fallback_calls"]: _stats.get_or_add(key,0)
		_stats.get_or_add("threads",{})
		_stats.get_or_add("timings_us",{})
	var stamp: int = Time.get_ticks_usec() if _diagnostics else 0
	var request_floors: Dictionary = {}
	visit_places.resize(visit_ids.size())
	visit_places.fill(null)
	var experiences: Dictionary = world.facts.get("patient_experience",{}).get("experience",{})
	var visits: Dictionary = world.facts.get("visits",{})
	for index: int in visit_ids.size():
		var visit_id: String = visit_ids[index]
		var experience: Variant = experiences.get(visit_id)
		if experience==null or int(experience.closed_tick)>=0: continue
		var visit: Dictionary = visits[visit_id]
		var place: Variant = HospitalEnvironment.patient_observation_place(world,visit,source.space)
		if place==null: continue
		visit_places[index] = place
		_rows[place] = false
		request_floors[place.x] = true
	_mark("requests_us",stamp)
	if _rows.is_empty():
		_last = {"ok":true,"job_count":0,"requested":0,"processed":0,"consumed":0}
		if _diagnostics: _last.jobs = []
		return false
	stamp = Time.get_ticks_usec() if _diagnostics else 0
	# These are the only lazy source builders that can touch WorldState's
	# operation indexes. Complete them on main before any job is dispatched.
	source._prepare_facility_sources(world)
	source._prepare_sample_sources(world)
	var observation_bounds: Variant = source._prepare_observation_bounds(world,request_floors.keys())
	var missing_edges: Dictionary = {}
	for floor_id: int in request_floors:
		if source._query.edges.has(floor_id): continue
		var positive: bool = not source._query.facilities.get(floor_id,{}).is_empty() or not source._query.samples.walls.get(floor_id,{}).is_empty()
		var dirt: bool = not source._query.samples.dirt.get(floor_id,{}).is_empty()
		var noise: bool = not source._query.samples.machines.get(floor_id,{}).is_empty() or not source._query.samples.construction.get(floor_id,{}).is_empty()
		if positive or dirt or noise: missing_edges[floor_id] = true
	for place: Vector3i in _rows:
		if missing_edges.is_empty(): break
		var floor_id: int = place.x
		if not missing_edges.has(floor_id): continue
		if not source.space.owned(world,floor_id,Vector2i(place.y,place.z)): continue
		source._coverage_edges(world,floor_id)
		missing_edges.erase(floor_id)
	# The native empty-source fast path needs no worker observation. Keep every
	# requested result, and dispatch only the requests that still need sampling.
	var worker_requests: Array = _prepare_worker_requests(world,source,_rows,observation_bounds)
	var main_empty: int = _rows.size()-worker_requests.size()
	if main_empty>0:
		var rules: Dictionary = source.content.balance.environment
		_default_observation = {"value":clampi(int(rules.base)+int(rules.clean_bonus),0,100),"noise":0,"dirt":0,"clean":true,"water":false,"light":false,"quiet":true,"moist":false,"dry":false,"cool":false,"sources":[],"subject_id":"","reference":true,"status":"current"}
		_default_observation.sources.make_read_only()
		_default_observation.make_read_only()
	var count: int = mini(4,mini(maxi(1,task_count),worker_requests.size()))
	_mark("preparation_us",stamp)
	stamp = Time.get_ticks_usec() if _diagnostics else 0
	if _content!=source.content:
		_jobs = []
		_content = source.content
	while _jobs.size()<count: _jobs.append(SampleJob.new(_content))
	_mark("initialization_us",stamp)
	stamp = Time.get_ticks_usec() if _diagnostics else 0
	# Workers read the prepared floor maps until the barrier and write only
	# their own overlays. The source owner resumes writes after they release it.
	var coverage_seed: Dictionary = _prepare_coverage_seed(source,worker_requests) if count>0 else {}
	for index: int in count:
		var low: int = worker_requests.size()*index/count
		var high: int = worker_requests.size()*(index+1)/count
		(_jobs[index] as SampleJob).prepare(source,world,worker_requests.slice(low,high),coverage_seed,_diagnostics,observation_bounds)
	_mark("preparation_us",stamp)
	stamp = Time.get_ticks_usec() if _diagnostics else 0
	var group: int = -1
	if count==1:
		# One independent observation job needs no thread-pool dispatch/barrier.
		# Use the same virtual runner and result validation as the parallel path.
		_run_job(0)
		_mark("inline_job_us",stamp)
	elif count>1:
		group = WorkerThreadPool.add_group_task(_run_job,count,count,false,"Department environment observations")
		_mark("dispatch_us",stamp)
		stamp = Time.get_ticks_usec() if _diagnostics else 0
		WorkerThreadPool.wait_for_group_task_completion(group)
		_mark("wait_us",stamp)
	stamp = Time.get_ticks_usec() if _diagnostics else 0
	var valid: bool = true
	var processed: int = main_empty
	var job_rows: Variant = [] if _diagnostics else null
	for index: int in count:
		var job: SampleJob = _jobs[index]
		var low: int = worker_requests.size()*index/count
		var high: int = worker_requests.size()*(index+1)/count
		valid = valid and job.processed==high-low and job.requests.size()==high-low
		processed += job.processed
		if _diagnostics:
			var native_calls: int = int(job.environment.space.query_counts.get("environment_coverage_native_calls",0))
			var fallback_calls: int = int(job.environment.space.query_counts.get("environment_coverage_fallbacks",0))
			job_rows.append({"job":index,"thread_id":job.thread_id,"requested":job.requests.size(),"processed":job.processed,"coverage_distinct_lookups":job.coverage_lookups,"coverage_native_calls":native_calls,"coverage_fallback_calls":fallback_calls,"elapsed_us":job.elapsed_us,"owned_fast_checks":job.environment._owned_fast_checks,"owned_fallback_checks":job.environment._owned_fallback_checks})
			_timing["worker_job_elapsed_us"] = int(_timing.get("worker_job_elapsed_us",0))+job.elapsed_us
			_stats.coverage_distinct_lookups += job.coverage_lookups
			_stats.coverage_native_calls += native_calls
			_stats.coverage_fallback_calls += fallback_calls
		for number: int in range(low,high):
			var request: Array = worker_requests[number]
			if number-low>=job.requests.size() or not is_same(request,job.requests[number-low]) or request.size()!=RowSlot.SIZE:
				valid = false
				continue
			if not request[RowSlot.OBSERVATION] is Dictionary or not request[RowSlot.COVERAGE] is Dictionary:
				valid = false
				continue
			var observation: Dictionary = request[RowSlot.OBSERVATION]
			if not observation.get("value") is int or not observation.get("noise") is int or not observation.get("dirt") is int or not observation.get("clean") is bool or not observation.get("water") is bool or not observation.get("subject_id") is String or not observation.get("status") is String:
				valid = false
				continue
			var status: String = observation.status
			if not observation.subject_id.is_empty() or not status in ["current","outside_owned_floor"]:
				valid = false
				continue
			if int(observation.value)<0 or int(observation.value)>100: valid = false
		if _diagnostics:
			for key: String in job.environment.space.query_counts:
				var queries: int = int(job.environment.space.query_counts[key])
				if queries>0: source.space.query_counts[key] = int(source.space.query_counts.get(key,0))+queries
			var thread_key: String = str(job.thread_id)
			_stats.threads[thread_key] = int(_stats.threads.get(thread_key,0))+1
		job.release_borrowed()
	valid = valid and processed==_rows.size()
	_stats.batches += 1
	_stats.jobs += count
	_stats.processed += processed
	_stats.main_empty_observations += main_empty
	_last = {"ok":valid,"main_empty_observations":main_empty,"job_count":count,"requested":_rows.size(),"processed":processed,"consumed":0}
	if _diagnostics: _last.merge({"group_id":group,"main_thread_id":OS.get_main_thread_id(),"jobs":job_rows})
	_mark("harvest_us",stamp)
	if not valid:
		_stats.failed_batches += 1
		_rows.clear()
		_record_times(source)
	return valid

# Share each worker floor once. A worker reads the current map before history
# and solves any remaining miss in its private cache.
func _prepare_coverage_seed(source: HospitalEnvironment, requests: Array) -> Dictionary:
	var seed: Dictionary = {}
	for request: Array in requests:
		var floor_id: int = int(request[RowSlot.FLOOR_ID])
		if seed.has(floor_id): continue
		var entry: Dictionary = {"current":source._query.coverage.get(floor_id,{}),
			"retained":source._coverage_cache.get(floor_id,{}).get("coverage",{})}
		entry.make_read_only()
		seed[floor_id] = entry
	seed.make_read_only()
	return seed

# This is exactly the source-free branch of native _observe_at, before any
# coverage, water permission or floor material is needed. Unknown/custom paths
# retain their original workers, including result validation and failure hooks.
func _prepare_worker_requests(world: WorldState, source: HospitalEnvironment, places: Dictionary, bounds: Variant) -> Array:
	var use_bounds: bool = get_script()==preload("res://game/operations/environment_sample_batch.gd") and source.get_script()==HospitalEnvironment and source.space!=null and source.space.get_script()==HospitalSpace and bounds is Dictionary and source._query_depth>0 and is_same(source._query.get("world"),world)
	var pending: Array = []
	var surfaces: Dictionary = world.facts.get("environment",{}).get("surfaces",{})
	var has_surfaces: bool = not surfaces.is_empty()
	for place: Vector3i in places:
		var floor_id: int = place.x
		var point := Vector2i(place.y,place.z)
		var regions: Variant = bounds.get(floor_id) if use_bounds else null
		var empty: bool = regions is Array and FloorNavigation.FLOOR_BOUNDS.has_point(point)
		if empty:
			for region: BitMap in regions:
				if region!=null and region.get_bitv(point): empty = false; break
		if empty and has_surfaces: empty = surfaces.get(source._surface_key(floor_id,[point.x,point.y],"floor"),{}).is_empty()
		if empty:
			# Same canonical owned projection as WorkerEnvironment._owned_at.
			var edge: Variant = source._query.edges.get(floor_id)
			if edge is Dictionary and edge.get("owned") is Dictionary:
				empty = floor_id>=1 and edge.owned.has(Vector2i(point.x/32,point.y/32))
			else:
				empty = source.space.owned(world,floor_id,point)
		if empty: continue
		var request: Array = [floor_id,[point.x,point.y],null,null]
		places[place] = request
		pending.append(request)
	return pending

func _run_job(index: int) -> void:
	(_jobs[index] as SampleJob).run()

func begin_apply() -> void:
	_apply_started = Time.get_ticks_usec() if _diagnostics else 0

func consume(source: HospitalEnvironment, place: Vector3i) -> Dictionary:
	var entry: Variant = _rows[place]
	if entry is bool:
		if not entry:
			_rows[place] = true
			_stats.consumed += 1
			_last.consumed += 1
		return _default_observation
	var row: Array = entry
	var coverage: Variant = row[RowSlot.COVERAGE]
	if coverage!=null:
		var stamp: int = Time.get_ticks_usec() if _diagnostics else 0
		for floor_id: int in coverage:
			source._query.coverage.get_or_add(floor_id,{}).merge(coverage[floor_id])
		_mark("coverage_merge_us",stamp)
		row[RowSlot.COVERAGE] = null
		_stats.consumed += 1
		_last.consumed += 1
	return row[RowSlot.OBSERVATION]

func end_apply(source: HospitalEnvironment) -> void:
	_mark("main_apply_inclusive_us",_apply_started)
	_last.all_results_consumed = int(_last.consumed)==_rows.size()
	_rows.clear()
	_record_times(source)

func _mark(key: String, started: int) -> void:
	if _diagnostics: _timing[key] = int(_timing.get(key,0))+Time.get_ticks_usec()-started

func _record_times(source: HospitalEnvironment) -> void:
	if not _diagnostics: return
	_last.timings_us = _timing.duplicate()
	for key: String in _timing:
		_stats.timings_us[key] = int(_stats.timings_us.get(key,0))+int(_timing[key])
		var counter: String = "diag_worker_sample_"+key
		source.space.query_counts[counter] = int(source.space.query_counts.get(counter,0))+int(_timing[key])

func report() -> Dictionary:
	var result: Dictionary = _stats.duplicate(true)
	if not _diagnostics:
		for key: String in ["coverage_distinct_lookups","coverage_native_calls","coverage_fallback_calls","threads","timings_us"]: result.erase(key)
	result.last_batch = _last.duplicate(true)
	result.diagnostics_enabled = _diagnostics
	result.limits = ["Timings include task/clock/container overhead and are diagnostic only.","Main apply includes serial water and coverage merge; these intervals must not be added.","Worker job elapsed spans overlap and are not thread CPU time or a complete-step partition.","Coverage lookups count distinct keys per request, compared separately with actual native/fallback computations.","Per-job independent coverage reuse can duplicate misses across chunks; all query work is retained."]
	return result
