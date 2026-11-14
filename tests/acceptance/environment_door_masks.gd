extends "res://tests/acceptance/environment_direct_query.gd"

const Batch = preload("res://game/operations/environment_sample_batch.gd")
var _screen_case: bool = false

func run_mask_cases(database: HospitalContent, selected: Array) -> Dictionary:
	_content = database
	var cases: Dictionary = {"ENV-MASK-MOVE":_moving_masks,"ENV-MASK-SCREEN":_screen_masks,"ENV-MASK-CANCEL":_cancel_masks,"ENV-MASK-ISOLATION":_isolation,"ENV-MASK-BOUNDS":_bounds,"ENV-MASK-RAW":_raw_masks}
	var rows: Dictionary = {}
	for id: String in selected:
		if not cases.has(id): return {"ok":false,"unknown_case":id}
		rows[id] = cases[id].call()
	return {"ok":not rows.is_empty() and rows.values().all(func(row: Dictionary)->bool:return row.ok),"cases":rows}

func _counts(space: HospitalSpace) -> Dictionary:
	var result: Dictionary = {}
	for key: String in ["source_checks","mask_builds"]:
		result[key] = _count(space,"coverage_"+key)
	return result

func _seed_door_sources(x: Dictionary) -> void:
	super._seed_door_sources(x)
	if _screen_case:
		_facility(x,"door_screen","core:FUR23",[37,79],"room")
		x.world.touch()

func _grid_matches(x: Dictionary, edges: Dictionary) -> bool:
	var ok: bool = true
	x.e.begin_query(x.world)
	for y: int in range(76,84):
		for column: int in range(34,41):
			for noise: bool in [false,true]:
				var actual: Dictionary = Coverage.new()._coordinate_view(x.e._coverage(x.world,1,[column,y],4,noise,edges))
				var expected: Dictionary = Coverage.new()._reference(x,1,[column,y],4,noise)
				ok = ok and actual==expected and actual.keys()==expected.keys()
	x.e.end_query()
	return ok

func _coverage_matches(x: Dictionary, origin: Array, noise: bool = false) -> bool:
	return super._coverage_matches(x,origin,noise) and super._coverage_matches(x,origin,true)

func _moving_masks() -> Dictionary:
	_screen_case = false
	return _direct_door()

func _screen_masks() -> Dictionary:
	_screen_case = true
	return super._door()

func _cancel_masks() -> Dictionary:
	_screen_case = false
	var suite: RefCounted = load("res://tests/acceptance/space.gd").new()
	suite.content = _content
	var sim: HospitalSimulation = suite._fixture()
	var built: CommandResult = suite._command(sim,"build_room",suite._room("room",[35,68],[12,12]))
	suite._add_actor(sim,"giant","core:S59",[36,84])
	var x: Dictionary = {"world":sim.world,"space":sim.space,"e":sim.services.environment}
	var door: Dictionary = suite._doors(sim.world,"room")[0]
	var initial: Dictionary = _edges(x.e,x.world)
	var second: HospitalEnvironment = HospitalEnvironment.new(_content,x.space)
	var other_world: WorldState = WorldState.new(x.world.freeze())
	var foreign_service: HospitalEnvironment = HospitalEnvironment.new(_content,x.space)
	var foreign_edges: Dictionary = super._edges(foreign_service,other_world)
	var second_initial: Dictionary = super._edges(second,x.world)
	var reason: String = sim.space.request_move(sim.world,"giant",1,[36,71])
	for _step: int in 120:
		_movement_tick(sim)
		if sim.space.body_rectangle(sim.world.facts.actors.giant).intersects(sim.space._door_rect(door,int(door.span)),false): break
	var held: Dictionary = _edges(x.e,x.world)
	var second_held: Dictionary = super._edges(second,x.world)
	var foreign_held: Dictionary = super._edges(foreign_service,other_world)
	# Prepare and finish a legitimate synchronous read batch while world is fixed.
	x.e.begin_query(x.world);x.e._coverage_edges(x.world,1)
	var job: RefCounted = Batch.SampleJob.new(_content)
	job.prepare(x.e,x.world,[],{})
	job.run()
	var borrowed: Dictionary = job.environment._query.edges[1]
	var old_ordinary: PackedByteArray = borrowed.native_coverage.ordinary.duplicate()
	var old_noise: PackedByteArray = borrowed.native_coverage.noise.duplicate()
	job.release_borrowed();x.e.end_query()
	# Only retained data is inspected after this point; no worker reads a changed world.
	var cancelled: bool = sim.space.cancel_ground_move(sim.world,"giant")
	var stopped_in_opening: bool = sim.space.body_rectangle(sim.world.facts.actors.giant).intersects(sim.space._door_rect(door,int(door.span)),false)
	var retreat: String = sim.space.request_move(sim.world,"giant",1,[36,84])
	for _step: int in 150:
		_movement_tick(sim)
		if sim.world.facts.moves.is_empty(): break
	var released: Dictionary = _edges(x.e,x.world)
	var second_released: Dictionary = super._edges(second,x.world)
	var checks: Dictionary = {"same_static_masks":is_same(initial,held) and is_same(initial,released) and is_same(second_initial,second_held) and is_same(second_initial,second_released),"foreign_world_listener_isolated":is_same(foreign_edges,foreign_held),"legal_real_move":built.accepted and reason.is_empty(),"cancel_keeps_body_then_reverses":cancelled and stopped_in_opening and retreat.is_empty() and sim.space.at(sim.world,"giant",1,[36,84]) and sim.world.facts.adaptations.is_empty(),"old_worker_snapshot_immutable":borrowed.native_coverage.ordinary==old_ordinary and borrowed.native_coverage.noise==old_noise,"raw_grid_equal":_grid_matches(x,released),"valid":sim.world.validate(_content).is_empty()}
	var result: Dictionary = {"ok":not checks.values().has(false),"checks":checks}
	sim.dispose()
	return result

func _isolation() -> Dictionary:
	var x: Dictionary = _fixture()
	HospitalFactory._add_room(x.world,{"id":"room","type":"core:rest","anchor":[35,68],"size":[12,12],"door":{"definition_id":"core:DR01","offset":1}},_content)
	x.world.touch()
	var e2: HospitalEnvironment = HospitalEnvironment.new(_content,x.space)
	var a: Dictionary = super._edges(x.e,x.world)
	var b: Dictionary = super._edges(e2,x.world)
	var foreign: WorldState = WorldState.new(x.world.freeze())
	var before: Dictionary = _counts(x.space)
	var ephemeral: HospitalEnvironment = HospitalEnvironment.new(_content,x.space)
	super._edges(ephemeral,x.world)
	var weak_service: WeakRef = weakref(ephemeral)
	ephemeral = null
	before = _counts(x.space)
	var door: Dictionary = x.world.facts.floors.overrides["1"].doors[0]
	x.space.emit_signal("reservation_updated",foreign,str(door.id))
	x.space.emit_signal("reservation_updated",x.world,"not_a_door")
	x.space.emit_signal("reservation_updated",x.world,str(door.id))
	var checks: Dictionary = {"legal":x.world.validate(_content).is_empty(),"signals_do_not_retain_temporary_services":weak_service.get_ref()==null,"foreign_non_door_same_span_do_not_replace":is_same(a,super._edges(x.e,x.world)) and is_same(b,super._edges(e2,x.world)),"no_work_for_noop_notifications":before==_counts(x.space)}

	var result: Dictionary = {"ok":not checks.values().has(false),"checks":checks}
	Coverage.new()._dispose(x)
	return result

func _bounds() -> Dictionary:
	var x: Dictionary = _fixture()
	# Legal upper floors are generated from the canonical completed-floor model.
	x.world.facts.floors.completed_top_floor = {}
	for plot: Array in x.world.facts.floors.overrides["1"].plots: x.world.facts.floors.completed_top_floor["%d:%d" % plot] = 12
	x.world.touch()
	var checks: Dictionary = {"legal_input":x.world.validate(_content).is_empty()}
	for floor_id: int in range(1,13):
		x.e.begin_query(x.world)
		var edges: Dictionary = x.e._coverage_edges(x.world,floor_id)
		for n: int in 140: x.e._coverage(x.world,floor_id,[32+n%28,68+n/28],1,false,edges)
		x.e.end_query()
		checks["floor_%d_distinct_queries_retained"%floor_id] = x.e._coverage_cache.size()==floor_id and x.e._coverage_cache[floor_id].coverage.size()==140
	checks.all_queried_floors_retained = x.e._coverage_cache.size()==12
	var result: Dictionary = {"ok":not checks.values().has(false),"checks":checks}
	Coverage.new()._dispose(x)
	return result

# Private raw acquisition checks complete source replacement without owner notifications.
func _raw_masks() -> Dictionary:
	var x: Dictionary = _fixture()
	HospitalFactory._add_room(x.world,{"id":"room","type":"core:rest","anchor":[40,70],"size":[8,8],"door":{"definition_id":"core:DR04","offset":3}},_content)
	# Isolate wall-edge propagation from legacy factory blocked-cell walls.
	x.world.facts.floors.overrides["1"].blocked.clear()
	x.world.touch()
	var checks: Dictionary = {"static_fixture_legal":x.world.validate(_content).is_empty()}
	var door: Dictionary = x.world.facts.floors.overrides["1"].doors[0]
	var original_cell: Array = door.cell.duplicate()
	var original_span: int = int(door.span)
	var index: FloorStaticGeometry = x.space._navigation.floor_geometry(x.space,x.world,1)
	var initial: Dictionary = x.e._coverage_edges(x.world,1)
	var geometry_revision: int = x.world.geometry_revision
	var reservation_revision: int = x.space.reservation_revision
	var snapshots: Array = []
	var rows: Array = []
	for boundary: String in ["span3","span4","restore3","delete","shift_cell","restore_cell"]:
		match boundary:
			"span3", "span4", "restore3": door.span = 4 if boundary=="span4" else 3
			"delete": door.span = original_span
			"shift_cell": door.cell = [int(original_cell[0])+1,int(original_cell[1])]
			"restore_cell": door.cell = original_cell.duplicate()
		var reads: int = _count(x.space,"coverage_source_checks")
		var edges: Dictionary = x.e._coverage_edges(x.world,1)
		var ok: bool = _raw_grid_matches(x,edges) and _count(x.space,"coverage_source_checks")==reads+1
		var fourth: Array = [int(door.cell[0])+3,int(door.cell[1])-1]
		var other: Array = [int(door.cell[0])+3,int(door.cell[1])]
		if boundary=="span4": checks.fourth_edge_opens_without_owner_notification = x.e._edge_open(x.world,1,fourth,other,false,edges)
		if boundary=="restore3": checks.fourth_edge_closes_after_raw_restore = not x.e._edge_open(x.world,1,fourth,other,false,edges)
		if boundary in ["delete","restore_cell"]: checks[boundary+"_returns_original_masks"] = edges.native_coverage==initial.native_coverage
		for saved: Dictionary in snapshots:
			ok = ok and saved.edges.native_coverage.ordinary==saved.ordinary and saved.edges.native_coverage.noise==saved.noise
		snapshots.append({"edges":edges,"ordinary":edges.native_coverage.ordinary.duplicate(),"noise":edges.native_coverage.noise.duplicate()})
		rows.append({"boundary":boundary,"ok":ok})
	checks.no_notifications_or_index_refresh = geometry_revision==x.world.geometry_revision and reservation_revision==x.space.reservation_revision and is_same(index,x.space._navigation.floor_geometry(x.space,x.world,1))
	checks.all_raw_inputs_match_independent_bfs_and_preserve_snapshots = rows.all(func(row: Dictionary)->bool:return row.ok)
	var result: Dictionary = {"ok":not checks.values().has(false),"checks":checks,"rows":rows,"scope":"Private raw calculation inputs without notifications; not legal reservation transitions or actual movement"}
	Coverage.new()._dispose(x)
	return result

func _raw_grid_matches(x: Dictionary, edges: Dictionary) -> bool:
	for y: int in range(75,81):
		for column: int in range(40,49):
			for noise: bool in [false,true]:
				var actual: Dictionary = Coverage.new()._coordinate_view(x.e._coverage(x.world,1,[column,y],4,noise,edges))
				var expected: Dictionary = Coverage.new()._reference(x,1,[column,y],4,noise)
				if actual!=expected or actual.keys()!=expected.keys(): return false
	return true
