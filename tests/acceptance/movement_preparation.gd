extends RefCounted

const BedPassage = preload("res://tests/acceptance/bed_passage.gd")

class ObservedNavigation extends HospitalNavigation:
	var reads: int=0
	func _init(geometry: HospitalSpace) -> void: super(geometry)
	func structural_clearance(world: WorldState, actor: Dictionary, floor_id: int, members: Array=[], offsets: Dictionary={}) -> RouteClearance:
		reads+=1
		return super.structural_clearance(world,actor,floor_id,members,offsets)

class ObservedWalking extends HospitalMovement:
	var checks: int = 0
	var blockers: Array[String] = []

	func _walk_contact(world: WorldState, movement: Dictionary, step: BodyIndex.Record, bounds: Rect2, stretch: Rect2, direction: Vector2, nearby: Array, sensor: Rect2, next: Vector2) -> MotionResult:
		var result: MotionResult = super._walk_contact(world,movement,step,bounds,stretch,direction,nearby,sensor,next)
		if step.id=="walker":
			checks += 1
			if result!=null: blockers = result.blocker_actor_ids.duplicate()
		return result

func _sweep(index: BodyIndex, id: String, floor_id: int, rect: Rect2) -> void:
	var record := BodyIndex.Record.new()
	record.id = id
	record.sweep_from = rect
	record.sweep_to = rect
	index.commit_sweep(record,floor_id)

func run(suite: RefCounted) -> Dictionary:
	var checks: Dictionary={}
	var bodies: BodyIndex=BodyIndex.new()
	bodies.update("shared",1,Rect2(0,0,1,1))
	_sweep(bodies,"shared",1,Rect2(1,0,1,1))
	bodies.update("人物",1,Rect2(2,0,1,1))
	_sweep(bodies,"sweep",1,Rect2(3,0,1,1))
	_sweep(bodies,"upstairs",2,Rect2(0,0,1,1))
	var regions: Array[Rect2]=[Rect2(6,0,1,1),Rect2(9,0,1,1)]
	bodies.update_compound("compound",1,regions)
	for row: Array in [[1,Rect2(0,0,10,1),[],["compound","shared","sweep","人物"]],[1,Rect2(0,0,10,1),["shared"],["compound","sweep","人物"]],[1,Rect2(7,0,1,1),[],[]],[1,Rect2(1,1,1,1),[],[]],[2,Rect2(0,0,10,1),[],["upstairs"]],[3,Rect2(0,0,10,1),[],[]]]:
		checks["complete_union_"+str(checks.size())]=bodies.contact_candidates(row[0],row[1],row[2])==row[3]
	checks.current_body_excludes_sweep=bodies.candidates(1,Rect2(1,0,1,1)).is_empty()
	bodies.remove("shared")
	checks.sweep_remains_after_body_boards=bodies.contact_candidates(1,Rect2(1,0,1,1))==["shared"]
	bodies.expire_sweeps()
	checks.expired_sweeps_absent=bodies.contact_candidates(1,Rect2(0,0,10,1))==["compound","人物"] and bodies.contact_candidates(2,Rect2(0,0,10,1)).is_empty()
	_sweep(bodies,"renewed",1,Rect2(3,0,1,1))
	bodies.clear(true)
	checks.current_sweep_survives_body_refresh=bodies.contact_candidates(1,Rect2(0,0,10,1))==["renewed"] and bodies.candidates(1,Rect2(0,0,10,1)).is_empty()
	bodies.expire_sweeps()
	checks.both_empty=bodies.contact_candidates(1,Rect2(0,0,10,1)).is_empty()

	var sim: HospitalSimulation=suite._fixture()
	suite._add_actor(sim,"prepared_walker","core:S49",[40,85])
	var space: HospitalSpace=sim.space
	var navigation: ObservedNavigation=ObservedNavigation.new(space)
	space.navigation=navigation
	var world: WorldState=sim.world
	var actor: Dictionary=world.facts.actors.prepared_walker
	var requested: String=space.request_move(world,actor.id,1,[48,85])
	space.advance(world,world.present_actor_count())
	world.facts.sim_tick+=1;world.touch(false);space.finish_boundary(world)
	navigation.reads=0
	var query: RouteClearance=space.movement._route_geometry(world,actor,1)
	var prepare_reads: int=navigation.reads
	var before: Dictionary=world.freeze()
	for i: int in 20:
		checks["same_prepared_geometry_"+str(i)]=is_same(query,space.movement._route_geometry(world,actor,1))
	var repeat_reads: int=navigation.reads-prepare_reads
	checks.one_canonical_read=prepare_reads<=1 and repeat_reads==0 and before==world.freeze()
	var read_count: int=navigation.reads
	var start: Array=actor.location.cell.duplicate()
	space.advance(world,world.present_actor_count())
	world.facts.sim_tick+=1;world.touch(false);space.finish_boundary(world)
	checks.real_step_reuses_geometry=requested.is_empty() and actor.location.cell!=start and is_same(query,space.movement._route_geometry(world,actor,1)) and navigation.reads==read_count
	var real_step_reads: int=navigation.reads-read_count
	# A real static edit invalidates prepared geometry; no empty revision bump.
	world.facts.floors.overrides["1"].blocked.append([52,90]);world.touch()
	space.movement._route_geometry(world,actor,1)
	checks.geometry_edit_observed=navigation.reads==read_count+1
	read_count=navigation.reads
	actor.species_id="core:S50";world.touch(false)
	space.movement._route_geometry(world,actor,1)
	checks.body_change_observed=navigation.reads==read_count+1
	read_count=navigation.reads
	var restored: WorldState=WorldState.new(world.freeze())
	space.movement._route_geometry(restored,restored.facts.actors.prepared_walker,1)
	checks.world_switch_observed=navigation.reads==read_count+1
	space._navigation._trim_source_payloads(0)
	read_count=navigation.reads
	space.movement._route_geometry(restored,restored.facts.actors.prepared_walker,1)
	checks.source_discard_observed=navigation.reads==read_count+1
	space._navigation=NavigationCache.new()
	read_count=navigation.reads
	space.movement._route_geometry(restored,restored.facts.actors.prepared_walker,1)
	checks.cache_owner_switch_observed=navigation.reads==read_count+1
	var result: HospitalMovement.MotionResult=HospitalMovement.MotionResult.new()
	result.requested_motion=Vector2.ONE;result.actual_motion=Vector2.ONE
	result.blocker_actor_ids.append("x");result.static_reason="wall"
	result.reset()
	checks.scratch_reset=not result.blocked and result.requested_motion==Vector2.ZERO and result.actual_motion==Vector2.ZERO
	# A wider patient expands the test bed's two-cell starting footprint.
	# Reserving the bed must replace the prepared structural geometry.
	var beds: RefCounted=BedPassage.new()
	beds.content=BedPassage.NarrowBedContent.new()
	var fixture: Dictionary=beds.fixture("core:S59",false)
	var bed_world: WorldState=fixture.w
	var bed_space: HospitalSpace=fixture.s
	checks.bed_expansion_fixture=fixture.fit.get("ok",false) and bed_world.validate(beds.content).is_empty() and bed_world.facts.facilities.bed.footprint==[2,3] and fixture.fit.footprint==[3,3]
	bed_world.facts.actors.p.location.cell=fixture.fit.patient_cell.duplicate()
	bed_world.facts.actors.walker.location.cell=[39,85];bed_world.touch()
	var bed_navigation: ObservedNavigation=ObservedNavigation.new(bed_space)
	bed_space.navigation=bed_navigation
	var walking: String=bed_space.request_move(bed_world,"walker",1,[49,85])
	beds.tick(fixture)
	bed_space.movement._route_geometry(bed_world,bed_world.facts.actors.walker,1)
	var geometry_revision: int=bed_world.geometry_revision
	var invalidation: int=bed_space._navigation.invalidation_revision
	var reserved: String=bed_space.reserve_facility(bed_world,"bed","p","p",["n","d"])
	bed_navigation.reads=0
	bed_space.movement._route_geometry(bed_world,bed_world.facts.actors.walker,1)
	checks.adapted_source_invalidates=walking.is_empty() and reserved.is_empty() and bed_world.geometry_revision==geometry_revision and bed_space._navigation.invalidation_revision>invalidation and bed_navigation.reads==1
	checks.merge(_route_changes(suite))
	checks.merge(_front_of_walker(suite))
	var recovery: Dictionary=_local_recovery(suite)
	checks.merge(recovery.checks)
	return suite._done(sim,checks.values().all(func(ok: bool)->bool:return ok),{"checks":checks,"canonical_prepare_reads":prepare_reads,"repeated_requests":20,"repeat_canonical_reads":repeat_reads,"real_step_canonical_reads":real_step_reads,"local_recovery_work":recovery.work})

func _front_of_walker(suite: RefCounted) -> Dictionary:
	var fixed: HospitalSimulation = suite._fixture()
	suite._add_actor(fixed,"walker","core:S49",[40,85])
	var stationary: Dictionary = fixed.world.facts.actors.walker
	var width: float = fixed.space.body_rectangle(stationary).size.x
	suite._add_actor(fixed,"person","core:S49",[40+width+0.65,85])
	var observer := ObservedWalking.new(fixed.space)
	fixed.space.movement = observer
	var request: String = fixed.space.request_move(fixed.world,"walker",1,[48,85])
	var before: Vector2 = ConvoyTrail.point(stationary.location.cell)
	for _step: int in 3: _advance_movement(fixed)
	var after: Vector2 = ConvoyTrail.point(stationary.location.cell)
	var runs_to_boundary: bool = request.is_empty() and after.x>before.x+0.59 and observer.checks==1
	_advance_movement(fixed)
	var stops_at_contact: bool = ("person" in observer.blockers and ConvoyTrail.point(stationary.location.cell)==after
		and not fixed.space.body_rectangle(stationary).intersects(fixed.space.body_rectangle(fixed.world.facts.actors.person),false))
	fixed.dispose()

	var crossing: HospitalSimulation = suite._fixture()
	suite._add_actor(crossing,"walker","core:S49",[40,85])
	suite._add_actor(crossing,"crossing","core:S49",[41,84.43])
	observer = ObservedWalking.new(crossing.space)
	crossing.space.movement = observer
	var walker: Dictionary = crossing.world.facts.actors.walker
	var entrant: Dictionary = crossing.world.facts.actors.crossing
	var walk: String = crossing.space.request_move(crossing.world,"walker",1,[48,85])
	_advance_movement(crossing)
	var indexed: BodyIndex.Record = crossing.space._actor_index.record("walker")
	var prepared: bool = indexed.clear_walk.has_area()
	var entrant_origin: Array = entrant.location.cell
	var enter: String = crossing.space.request_move(crossing.world,"crossing",1,[41,85.43])
	_advance_movement(crossing)
	var rechecked: bool = entrant.location.cell!=entrant_origin and observer.checks==2 and observer.blockers.is_empty()
	var walker_origin: Array = walker.location.cell
	_advance_movement(crossing)
	var stopped: bool = (walk.is_empty() and enter.is_empty() and prepared and rechecked
		and ("crossing" in observer.blockers) and walker.location.cell==walker_origin
		and not crossing.space.body_rectangle(walker).intersects(crossing.space.body_rectangle(entrant),false))
	crossing.dispose()
	return {"front_with_body_ahead_reuses_clear_prefix":runs_to_boundary,"front_senses_real_contact_at_boundary":stops_at_contact,
		"entering_sweep_interrupts_prepared_walk":stopped}

func _route_changes(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	suite._add_actor(sim,"walker","core:S49",[40,85])
	var world: WorldState = sim.world
	var actor: Dictionary = world.facts.actors.walker
	var goal: Array = [48,85]
	var requested: String = sim.space.request_move(world,actor.id,1,goal)
	_advance_movement(sim)
	var checks_before: int = sim.space.query_counts.route_checks
	var start: Array = actor.location.cell.duplicate()
	for step: int in 3:
		_advance_movement(sim)
	var follows_route: bool = requested.is_empty() and actor.location.cell!=start and sim.space.query_counts.route_checks==checks_before

	actor.species_id = "core:S50"
	sim.space.sync_actor(world,actor.id)
	_advance_movement(sim)
	var body_rechecked: bool = sim.space.query_counts.route_checks==checks_before+1

	var built: CommandResult = suite._command(sim,"build_facility",{"id":"route_obstruction","definition_id":"core:SE02","floor_id":1,"cell":[44,85]})
	start = actor.location.cell.duplicate()
	_advance_movement(sim)
	var movement: Dictionary = world.facts.moves.get(actor.id,{})
	var stopped: bool = built.accepted and actor.location.cell==start and movement.get("route_pending",false) and movement.get("target_cell")==goal
	for step: int in 120:
		if not world.facts.moves.has(actor.id): break
		_advance_movement(sim)
	var arrived: bool = sim.space.at(world,actor.id,1,goal) and not world.facts.moves.has(actor.id) and world.validate(suite.content).is_empty()
	sim.dispose()
	return {"unchanged_walk_uses_route":follows_route,"changed_body_rechecks_route":body_rechecked,"actual_layout_edit_requires_new_route":stopped and arrived}

func _local_recovery(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation=suite._fixture()
	suite._add_actor(sim,"recovery_walker","core:S49",[40,85])
	suite._add_actor(sim,"recovery_blocker","core:S49",[42,85])
	var space: HospitalSpace=sim.space
	var navigation: ObservedNavigation=ObservedNavigation.new(space)
	space.navigation=navigation
	var world: WorldState=sim.world
	var actor: Dictionary=world.facts.actors.recovery_walker
	var goal: Array=[48,85]
	var requested: String=space.request_move(world,actor.id,1,goal)
	var valid_input: bool=world.validate(suite.content).is_empty()
	var local_stop: bool=false
	var cold: Dictionary={}
	for tick: int in 120:
		_advance_movement(sim)
		var current: Dictionary=world.facts.moves.get(actor.id,{})
		if current.has("local_move"):
			if space.at(world,actor.id,1,current.local_move.target.cell):
				local_stop=true
				break
			if cold.is_empty(): cold=_cold_local_leg(suite,world,actor.id)
	var checks: Dictionary={"recovery_actual_local_stop":requested.is_empty() and valid_input and local_stop and world.validate(suite.content).is_empty()}
	checks.cold_local_cross_step_geometry=cold.get("ok",false)
	if not local_stop:
		sim.dispose()
		return {"checks":checks,"work":{"local_stop_reached":false}}
	# The collision and side step above are real. At this handoff, inspect the
	# normal return intention and an independent legal retreat calculation.
	var movement: Dictionary=world.facts.moves[actor.id]
	var sequence: int=int(movement.request_sequence)
	var actor_before: Dictionary=actor.duplicate(true)
	var query: RouteClearance=space.movement._route_geometry(world,actor,1)
	var before_reads: int=navigation.reads
	var returning: bool=space.movement._local_try_return(world,actor,movement)
	var return_reads: int=navigation.reads-before_reads
	before_reads=navigation.reads
	var retreat: Array=[space.movement._floor_point(actor,ConvoyTrail.point(actor.location.cell)+Vector2.LEFT)]
	var retreating: bool=space.movement._retreat_intention_clear(world,actor,movement,retreat)
	var retreat_reads: int=navigation.reads-before_reads
	checks.recovery_intentions_keep_actual_body=returning and retreating and actor==actor_before and int(movement.request_sequence)==sequence and movement.target_floor==1 and movement.target_cell==goal
	checks.recovery_reuses_prepared_geometry=return_reads==0 and retreat_reads==0 and is_same(query,space.movement._route_geometry(world,actor,1))
	var completed: bool=false
	for tick: int in 300:
		_advance_movement(sim)
		if not world.facts.moves.has(actor.id):
			completed=space.at(world,actor.id,1,goal)
			break
	checks.recovery_actual_return_completes=completed and world.validate(suite.content).is_empty()
	sim.dispose()
	return {"checks":checks,"work":{"local_stop_reached":local_stop,"return_canonical_reads":return_reads,"retreat_canonical_reads":retreat_reads,"actual_return_completed":completed,"cold_local_leg":cold}}

func _cold_local_leg(suite: RefCounted, source: WorldState, actor_id: String) -> Dictionary:
	var world: WorldState=WorldState.new(source.freeze())
	var sim: HospitalSimulation=HospitalSimulation.new(world,suite.content)
	var navigation: ObservedNavigation=ObservedNavigation.new(sim.space)
	sim.space.navigation=navigation
	var actor: Dictionary=world.facts.actors[actor_id]
	var origin: Array=actor.location.cell.duplicate()
	var valid_input: bool=world.validate(suite.content).is_empty()
	_advance_movement(sim)
	var first_reads: int=navigation.reads
	var after_first: Array=actor.location.cell.duplicate()
	var geometry_only: bool=not sim.space.movement._route_checks.get(actor_id,{}).has("sequence")
	_advance_movement(sim)
	var second_reads: int=navigation.reads-first_reads
	var progressed: bool=after_first!=origin and actor.location.cell!=after_first and world.facts.moves.get(actor_id,{}).has("local_move")
	var valid: bool=world.validate(suite.content).is_empty()
	sim.dispose()
	return {"ok":valid_input and valid and progressed and geometry_only and first_reads==1 and second_reads==0,"actual_progress":progressed,"no_route_proof":geometry_only,"first_reads":first_reads,"second_reads":second_reads}

func _advance_movement(sim: HospitalSimulation) -> void:
	sim.space.advance(sim.world,sim.world.present_actor_count())
	sim.world.facts.sim_tick+=1
	sim.world.touch(false)
	sim.space.finish_boundary(sim.world)
