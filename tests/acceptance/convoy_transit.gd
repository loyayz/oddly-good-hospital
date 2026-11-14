extends SceneTree

# Transit-boundary regression: fixtures start with a legal already-assembled
# queue at the actual landing. Every boarding/alighting step is real movement.
const SpaceCases = preload("res://tests/acceptance/space.gd")
var suite = SpaceCases.new()

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	suite.content = HospitalContent.new()
	var started: int = Time.get_ticks_usec()
	var rows: Array = []
	var selected: PackedStringArray = OS.get_cmdline_user_args()
	var cases: Array[String] = ["journey","stairs","solo_stairs","solo","current_lift","sync_stairs"]
	if selected.size()>1:
		for name: String in selected[1].split(","):
			if not name in cases: push_error("Unknown convoy transit selector: "+name);quit(2);return
	for name: String in cases:
		if selected.size()>1 and not name in selected[1].split(","): continue
		var row: Dictionary
		match name:
			"journey": row = _journey_restore()
			"stairs": row = _stairs()
			"solo_stairs": row = _solo_stairs()
			"solo": row = _solo()
			"current_lift": row = _current_lift_publication()
			"sync_stairs": row = _publication_stair_journey()
		rows.append(row)
		print(JSON.stringify(row))
	var ok: bool = not rows.is_empty()
	for row: Dictionary in rows: ok = ok and bool(row.ok)
	var result: Dictionary = {"ok":ok,"rows":rows,"seconds":float(Time.get_ticks_usec()-started)/1000000.0,"engine":Engine.get_version_info().string,"scope":"Selected convoy transit boundary tests, not full gameplay acceptance or rendering QA"}
	if not selected.is_empty(): FileAccess.open(selected[0],FileAccess.WRITE).store_string(JSON.stringify(result,"  "))
	quit(0 if ok else 1)

func _all(checks: Dictionary) -> bool:
	for value: Variant in checks.values():
		if not bool(value): return false
	return true

func _seed(sim: HospitalSimulation, connection: Dictionary, from_floor: int = 1, to_floor: int = 2, count: int = 2, direction: Vector2 = Vector2.UP) -> Dictionary:
	var world: WorldState = sim.world
	var members: Array = ["leader"] if count==1 else ["leader","follower"]
	for id: String in members: suite._add_actor(sim,id,"core:S49",connection.anchor,from_floor)
	var form: Dictionary = ConvoyTrail.formation(sim.space,world,"leader",members,direction)
	for id: String in members:
		world.facts.actors[id].location.cell = form.targets[id].duplicate()
		sim.space.sync_actor(world,id)
	var created: Dictionary = ConvoyTrail.create(sim.space,world,"leader",members)
	if not created.ok: return {"ok":false,"reason":created.reason}
	var convoy: Dictionary = created.convoy
	var plan: Dictionary = ConvoyPortal.plan(sim.space,world,connection,"leader",members,convoy)
	if not plan.ok: return {"ok":false,"reason":plan.reason}
	# Input boundary only: the test starts at the exact plan entry, with the
	# entire queue already legally present. No tested motion is skipped.
	var delta: Vector2 = ConvoyTrail.point(plan.entry)-ConvoyTrail.point(world.facts.actors.leader.location.cell)
	for id: String in members:
		var cell: Vector2 = ConvoyTrail.point(world.facts.actors[id].location.cell)+delta
		world.facts.actors[id].location.cell = [cell.x,cell.y]
		sim.space.sync_actor(world,id)
	created = ConvoyTrail.create(sim.space,world,"leader",members)
	if not created.ok: return {"ok":false,"reason":created.reason}
	var segment: Dictionary = {"kind":"connector","connector_id":connection.id,"from":from_floor,"to":to_floor}
	var movement: Dictionary = {"actor_id":"leader","members":members,"convoy":created.convoy,"path":[segment],"cursor":0,"travelled":[sim.space.movement._checkpoint(world.facts.actors.leader)],"blocked_since":-1,"target_floor":to_floor,"target_cell":plan.exit.duplicate()}
	world.facts.moves["leader"] = movement
	world.touch()
	sim.space._sync_convoys(world)
	return {"ok":true,"movement":movement,"segment":segment,"plan":plan}

func _safe_positions(sim: HospitalSimulation, movement: Dictionary) -> bool:
	var world: WorldState = sim.world
	var poses: Dictionary = ConvoyTrail.positions(movement.convoy,movement.members)
	var rects: Array[Rect2] = []
	for id: String in movement.members:
		var actor: Dictionary = world.facts.actors[id]
		if actor.location.kind=="transit" and not actor.location.has("crossing_cell"): continue
		var actual: Array = actor.location.crossing_cell if actor.location.kind=="transit" else actor.location.cell
		if ConvoyTrail.point(actual).distance_to(ConvoyTrail.point(poses[id].cell))>0.001: return false
		var body: Rect2 = sim.space._actor_rect(actor,ConvoyTrail.point(actual))
		for other: Rect2 in rects:
			if body.intersects(other,false): return false
		rects.append(body)
	return true

func _stairs() -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	suite._history_height(sim,2)
	var built: CommandResult = suite._command(sim,"connector_build",{"definition_id":"core:VC01","floor_id":1,"cell":[36,72]})
	if not built.accepted:
		sim.dispose()
		return {"ok":false,"case":"stairs_capacity","reason":"fixture"}
	var world: WorldState = sim.world
	var connection: Dictionary = world.facts.connectors[suite._connection(sim)]
	suite._add_actor(sim,"leader","core:S49",connection.anchor)
	suite._add_actor(sim,"follower","core:S49",[connection.anchor[0],connection.anchor[1]+2])
	var created: Dictionary = ConvoyTrail.create(sim.space,world,"leader",["leader","follower"])
	var m: Dictionary = {"actor_id":"leader","members":["leader","follower"],"convoy":created.convoy,"path":[],"cursor":0,"travelled":[],"target_floor":2,"target_cell":connection.anchor.duplicate(),"blocked_since":-1}
	world.facts.moves["leader"] = m
	var before: Dictionary = world.facts.actors.duplicate(true)
	var fit: Dictionary = HospitalTransit.fits(sim.space,world,connection,"leader",m.members)
	HospitalTransit.begin(sim.space,world,world.facts.actors.leader,m,{"kind":"connector","connector_id":connection.id,"from":1,"to":2})
	var checks: Dictionary = {"pair_cannot_fit":not fit.ok,"no_ticket":not m.has("transit_ticket"),"not_boarded":connection.phase=="idle","no_teleport":before==world.facts.actors}
	sim.dispose()
	return {"ok":_all(checks),"case":"stairs_capacity","checks":checks}

func _solo() -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture()
	var world: WorldState = sim.world
	var connection: Dictionary = world.facts.connectors[suite._connection(sim)]
	suite._add_actor(sim,"solo","core:S49",connection.anchor)
	var requested: String = sim.space.request_move(world,"solo",2,[44,82])
	var rode: bool = false
	var arrived: bool = false
	var first_error: String = ""
	var ticks: int = 0
	for index: int in 600:
		suite._movement_tick(sim)
		ticks += 1
		rode = rode or world.facts.actors.solo.location.kind=="transit"
		var error: String = world.validate(suite.content)
		if first_error.is_empty() and not error.is_empty(): first_error = error
		if sim.space.at(world,"solo",2,[44,82]) and not world.facts.moves.has("solo"):
			arrived = true
			break
	var result: Dictionary = {"ok":requested.is_empty() and rode and arrived and first_error.is_empty(),"case":"solo_control","request_error":requested,"rode":rode,"arrived":arrived,"first_validation_error":first_error,"ticks":ticks}
	sim.dispose()
	return result

func _solo_stairs() -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	suite._history_height(sim,2)
	var built: CommandResult = suite._command(sim,"connector_build",{"definition_id":"core:VC01","floor_id":1,"cell":[36,72]})
	if not built.accepted:
		sim.dispose()
		return {"ok":false,"case":"solo_convoy_stairs","reason":"fixture"}
	var world: WorldState = sim.world
	var connection: Dictionary = world.facts.connectors[suite._connection(sim)]
	suite._add_actor(sim,"leader","core:S49",connection.anchor)
	var created: Dictionary = ConvoyTrail.create(sim.space,world,"leader",["leader"])
	var segment: Dictionary = {"kind":"connector","connector_id":connection.id,"from":1,"to":2}
	var movement: Dictionary = {"actor_id":"leader","members":["leader"],"convoy":created.convoy,"path":[segment],"cursor":0,"travelled":[],"target_floor":2,"target_cell":connection.anchor.duplicate(),"blocked_since":-1}
	world.facts.moves["leader"] = movement
	sim.space._sync_convoys(world)
	HospitalTransit.begin(sim.space,world,world.facts.actors.leader,movement,segment)
	var boarded: bool = world.facts.actors.leader.location.kind=="transit"
	var valid: bool = true
	var ticks: int = 0
	for index: int in 100:
		suite._movement_tick(sim)
		ticks += 1
		valid = valid and world.validate(suite.content).is_empty()
		if connection.phase=="idle": break
	var checks: Dictionary = {"boarded":boarded,"valid":valid,"arrived":sim.space.at(world,"leader",2,connection.anchor),"original_stair_time":ticks==25,"no_lift_use_receipt":connection.use_receipts.is_empty(),"trail_rebound_on_target_floor":int(movement.convoy.floor_id)==2 and movement.convoy.points.size()==1 and ConvoyTrail.point(movement.convoy.points[0]).distance_to(ConvoyTrail.point(connection.anchor))<0.001}
	sim.dispose()
	return {"ok":_all(checks),"case":"solo_convoy_stairs","checks":checks,"ticks":ticks}

func _journey_restore() -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture()
	var world: WorldState = sim.world
	suite._add_actor(sim,"leader","core:S49",[36,84])
	suite._add_actor(sim,"follower","core:S49",[36,86])
	var requested: String = sim.space.request_group_move(world,"leader",["leader","follower"],2,[44,82])
	var restored: Dictionary = {}
	var valid: bool = true
	var first_error: String = ""
	var safe: bool = true
	var bounded: bool = true
	var arrived: bool = false
	var ticks: int = 0
	var last_reason: String = ""
	var last_phase: String = ""
	var last_journey: Dictionary = {}
	for index: int in 800:
		var actor: Dictionary = world.facts.actors.leader
		var previous_cell: Array = actor.location.get("crossing_cell",actor.location.get("cell",[])).duplicate()
		suite._movement_tick(sim)
		ticks += 1
		actor = world.facts.actors.leader
		var next_cell: Array = actor.location.get("crossing_cell",actor.location.get("cell",[]))
		if not previous_cell.is_empty() and not next_cell.is_empty():
			bounded = bounded and ConvoyTrail.point(previous_cell).distance_to(ConvoyTrail.point(next_cell))<=sim.space.walking_speed(actor)*WorldState.TICK_SECONDS+0.0001
		var error: String = world.validate(suite.content)
		if first_error.is_empty() and not error.is_empty(): first_error = error
		valid = valid and error.is_empty()
		var movement: Dictionary = world.facts.moves.get("leader",{})
		last_journey = movement.duplicate(true)
		last_reason = str(movement.get("waiting_reason",""))
		if movement.has("convoy"): safe = safe and _safe_positions(sim,movement)
		var connection: Dictionary = world.facts.connectors[suite._connection(sim)]
		last_phase = connection.phase
		if connection.phase in ["boarding","riding","alighting"] and not restored.has(connection.phase):
			var phase: String = connection.phase
			var frozen: Dictionary = world.freeze()
			var replacement: WorldState = WorldState.new(frozen)
			var restore_error: String = replacement.validate(suite.content)
			if first_error.is_empty() and not restore_error.is_empty(): first_error = restore_error
			valid = valid and restore_error.is_empty()
			sim.dispose()
			sim = HospitalSimulation.new(replacement,suite.content)
			world = sim.world
			restored[phase] = true
		if sim.space.at(world,"leader",2,[44,82]) and not world.facts.moves.has("leader"):
			arrived = true
			break
	var checks: Dictionary = {"request_accepted":requested.is_empty(),"real_final_goal":arrived,"all_transit_stages_restored":restored.size()==3,"world_valid":valid,"no_member_overlap":safe,"every_step_within_leader_budget":bounded}
	var result: Dictionary = {"ok":_all(checks),"case":"cross_floor_journey_restore","checks":checks,"ticks":ticks,"first_error":first_error,"request_error":requested,"restored":restored,"last_phase":last_phase,"last_waiting_reason":last_reason,"leader":world.facts.actors.leader.location.duplicate(true),"follower":world.facts.actors.follower.location.duplicate(true),"remaining":last_journey}
	sim.dispose()
	return result

# Observe actual production index writes, including empty-region removal. Stack
# provenance attributes the write; the delegated record mutation is the evidence.
class PublicationIndex:
	extends BodyIndex
	var events: Array = []
	func update_compound(id: String, floor_id: int, regions: Array[Rect2]) -> void:
		var former: Array[Rect2] = []
		if _records.has(id): former = (_records[id] as Record).regions
		var before: Array = _rectangles(former)
		var from_transit: bool = false
		var from_boundary: bool = false
		var from_world_sync: bool = false
		var stack: Array = get_stack()
		for frame: Dictionary in stack:
			from_transit = from_transit or str(frame.source) in ["res://game/building/hospital_transit.gd","res://game/building/lift_controller.gd"]
			from_boundary = from_boundary or (str(frame.source)=="res://game/building/hospital_movement.gd" and str(frame.function)=="advance")
			from_world_sync = from_world_sync or (str(frame.source)=="res://game/building/hospital_space.gd" and str(frame.function)=="_sync_convoys")
		super.update_compound(id,floor_id,regions)
		var after: Array = _rectangles((_records[id] as Record).regions) if _records.has(id) else []
		events.append({"owner":id,"floor_id":floor_id,"from_transit":from_transit,"from_movement_boundary":from_boundary and from_world_sync,"before":before,"after":after,"republished_regions":_records.has(id) and not is_same(former,(_records[id] as Record).regions),"stack":stack})
	func _rectangles(regions: Array[Rect2]) -> Array:
		var result: Array = []
		for region: Rect2 in regions: result.append([region.position.x,region.position.y,region.size.x,region.size.y])
		return result

func _publication_capture(label: String, data: Variant) -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size()>2: FileAccess.open(args[2]+"."+label+".json",FileAccess.WRITE).store_string(JSON.stringify(data,"  "))

func _publication_projection(sim: HospitalSimulation, tracker: PublicationIndex, movement: Dictionary) -> bool:
	var world: WorldState = sim.world
	var owner: String = movement.actor_id
	if not world.facts.moves.has(owner):
		for id: String in movement.members:
			if sim.space._convoy_owner.has(id) or not tracker._records.has(id): return false
			var record: BodyIndex.Record = tracker.record(id)
			if record.floor_id!=int(world.facts.actors[id].location.floor_id) or record.rect!=sim.space.body_rectangle(world.facts.actors[id]): return false
		return not sim.space._convoy_members.has(owner)
	var actor: Dictionary = world.facts.actors[owner]
	var expected: Array[Rect2] = ConvoyTrail.regions(movement.convoy)
	if actor.location.kind=="transit": expected = ConvoyTrail.ground_regions(world,actor,movement.convoy)
	if expected.is_empty(): return not tracker._records.has(owner)
	if not tracker._records.has(owner): return false
	var record: BodyIndex.Record = tracker.record(owner)
	if record.floor_id!=int(movement.convoy.floor_id) or record.regions!=expected: return false
	for id: String in movement.members:
		if sim.space._convoy_owner.get(id,"")!=owner or (id!=owner and tracker._records.has(id)): return false
	return true

func _publication_stair_journey() -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	suite._history_height(sim,2)
	var built: CommandResult = suite._command(sim,"connector_build",{"definition_id":"core:VC01","floor_id":1,"cell":[36,72]})
	if not built.accepted:
		sim.dispose()
		return {"ok":false,"case":"publication_stairs","invalid_input":"stair build rejected"}
	var world: WorldState = sim.world
	var connection: Dictionary = world.facts.connectors[suite._connection(sim)]
	# A separate actual journey stays live beyond the 25 stair ticks.
	suite._add_actor(sim,"other","core:S49",[46,84])
	suite._add_actor(sim,"other_f","core:S49",[44,84])
	var requested: String = sim.space.request_group_move(world,"other",["other","other_f"],1,[62,84])
	var previous: Array = world.facts.actors.other.location.cell.duplicate()
	suite._movement_tick(sim)
	var other_moved: bool = previous!=world.facts.actors.other.location.cell and world.facts.moves.get("other",{}).has("convoy")
	suite._add_actor(sim,"leader","core:S49",connection.anchor)
	var leader_requested: String=sim.space.request_group_move(world,"leader",["leader"],2,connection.anchor)
	if not leader_requested.is_empty():
		sim.dispose()
		return {"ok":false,"case":"publication_stairs","request_error":leader_requested}
	var movement: Dictionary=world.facts.moves.leader
	var segment: Dictionary={}
	# Prepare the actual planner's connector boundary. Any preceding floor
	# checkpoints are completed by real movement, including a zero-motion one.
	for preparation_step: int in 120:
		sim.space.movement._dispatch_routes(world,world.present_actor_count())
		if not movement.get("route_pending",false) and int(movement.cursor)<movement.path.size():
			var current: Dictionary=movement.path[int(movement.cursor)]
			if current.kind=="connector":
				segment=current
				break
		suite._movement_tick(sim)
	if segment.is_empty():
		sim.dispose()
		return {"ok":false,"case":"publication_stairs","invalid_input":"actual stair journey did not reach its connector boundary"}
	var other: Dictionary = world.facts.moves.get("other",{})
	var tracker: PublicationIndex = PublicationIndex.new()
	sim.space._actor_index = tracker
	sim.space._indexed_revision = -1
	sim.space._ensure_actor_index(world)
	var initial_builds: int = int(sim.space.query_counts.actor_index_builds)
	var built_owners: Dictionary = {}
	for event: Dictionary in tracker.events: built_owners[event.owner] = true
	var checks: Dictionary = {"legal_input":world.validate(suite.content).is_empty(),"current_requested":leader_requested.is_empty(),"current_at_actual_entry":sim.space.at(world,"leader",1,connection.anchor),"other_requested":requested.is_empty(),"other_really_moved":other_moved,"cold_index_rebuilds_both":built_owners.has("leader") and built_owners.has("other"),"current_projection":_publication_projection(sim,tracker,movement),"other_projection":_publication_projection(sim,tracker,other),"no_unrelated_transit_publication":true,"no_incidental_rebuild":true,"live_other_at_every_transit_transition":true,"boundary_reconciliation_retained":true,"valid_each_tick":true,"safe_member_positions":true}
	_publication_capture("stairs.input",{"boundary":"Other convoy already moved one real fixed step; current unit legally assembled at its connector entrance; cold body index fully built before begin","world":world.freeze(),"checks":checks.duplicate(true),"cold_index_events":tracker.events.duplicate(true)})
	if not _all(checks):
		sim.dispose()
		return {"ok":false,"case":"publication_stairs","invalid_input":checks}
	var unrelated_before: Dictionary = {"movement":other.duplicate(true),"leader":world.facts.actors.other.duplicate(true),"follower":world.facts.actors.other_f.duplicate(true)}
	tracker.events.clear()
	HospitalTransit.begin(sim.space,world,world.facts.actors.leader,movement,segment)
	var unrelated_after: Dictionary = {"movement":other.duplicate(true),"leader":world.facts.actors.other.duplicate(true),"follower":world.facts.actors.other_f.duplicate(true)}
	checks.begin_preserves_other_facts = unrelated_before==unrelated_after
	checks.current_started = world.facts.actors.leader.location.kind=="transit"
	var trace: Array = []
	var transitions: Dictionary = {"begin":true}
	var transit_publications: int = 0
	var unrelated_publications: int = 0
	var ticks: int = 0
	for index: int in 240:
		for event: Dictionary in tracker.events:
			if event.from_transit:
				transit_publications += 1
				if event.owner!="leader": unrelated_publications += 1
		checks.no_unrelated_transit_publication = unrelated_publications==0
		checks.no_incidental_rebuild = checks.no_incidental_rebuild and initial_builds==int(sim.space.query_counts.actor_index_builds)
		checks.current_projection = checks.current_projection and _publication_projection(sim,tracker,movement)
		checks.other_projection = checks.other_projection and _publication_projection(sim,tracker,other)
		checks.valid_each_tick = checks.valid_each_tick and world.validate(suite.content).is_empty()
		if world.facts.moves.has("other"): checks.safe_member_positions = checks.safe_member_positions and _safe_positions(sim,other)
		trace.append({"tick":world.sim_tick,"phase":connection.phase,"actors":world.facts.actors.duplicate(true),"moves":world.facts.moves.duplicate(true),"connection":connection.duplicate(true),"events":tracker.events.duplicate(true),"checks":checks.duplicate(true)})
		if not _all(checks) or (not world.facts.moves.has("leader") and not world.facts.moves.has("other")): break
		var old_phase: String = connection.phase
		var other_live: bool = world.facts.moves.has("other")
		tracker.events.clear()
		suite._movement_tick(sim)
		ticks += 1
		if connection.phase!=old_phase:
			transitions[old_phase+"_to_"+str(connection.phase)] = true
			checks.live_other_at_every_transit_transition = checks.live_other_at_every_transit_transition and other_live
		if other_live:
			var boundary_published: bool = false
			for event: Dictionary in tracker.events:
				if event.owner=="other" and event.from_movement_boundary and not event.from_transit: boundary_published = true
			checks.boundary_reconciliation_retained = checks.boundary_reconciliation_retained and boundary_published
	checks.current_completed = not world.facts.moves.has("leader") and sim.space.at(world,"leader",2,movement.target_cell)
	checks.other_completed = not world.facts.moves.has("other") and sim.space.at(world,"other",1,[62,84])
	checks.current_transit_publications_observed = transit_publications>0
	checks.actual_transition_coverage = transitions.has("riding_to_idle")
	checks.membership_released = not sim.space._convoy_members.has("leader") and not sim.space._convoy_members.has("other") and _publication_projection(sim,tracker,movement) and _publication_projection(sim,tracker,other)
	_publication_capture("stairs.trace",trace)
	_publication_capture("stairs.final",world.freeze())
	var result: Dictionary = {"ok":_all(checks),"case":"publication_stairs","checks":checks,"ticks":ticks,"transitions":transitions,"transit_publications":transit_publications,"unrelated_transit_publications":unrelated_publications,"step_seconds":WorldState.TICK_SECONDS}
	sim.dispose()
	return result

func _current_lift_publication() -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture()
	var world: WorldState = sim.world
	var connection: Dictionary = world.facts.connectors[suite._connection(sim)]
	# An empty car on the other floor requires a real wait at the tail.
	connection.floor_id = 2
	# Legal assembled starting queues. Both requests own real journeys; no
	# transport invitation, ticket, portal cursor or completed leg is supplied.
	suite._add_actor(sim,"leader","core:S49",[36,76])
	suite._add_actor(sim,"follower","core:S49",[36,78])
	suite._add_actor(sim,"other","core:S49",[60,92])
	suite._add_actor(sim,"other_f","core:S49",[62,92])
	var requested: String = sim.space.request_group_move(world,"leader",["leader","follower"],2,[44,82])
	var other_requested: String = sim.space.request_group_move(world,"other",["other","other_f"],1,[34,66])
	if not requested.is_empty() or not other_requested.is_empty():
		sim.dispose()
		return {"ok":false,"case":"current_lift_publication","request_error":requested,"other_request_error":other_requested}
	var movement: Dictionary = world.facts.moves.leader
	var other: Dictionary = world.facts.moves.other
	var tracker: PublicationIndex = PublicationIndex.new()
	sim.space._actor_index = tracker
	sim.space._indexed_revision = -1
	sim.space._ensure_actor_index(world)
	var checks: Dictionary = {"legal_input":world.validate(suite.content).is_empty(),"current_projection":_publication_projection(sim,tracker,movement),"other_projection":_publication_projection(sim,tracker,other),"other_really_moved":false,"real_queue_observed":false,"real_boarding_observed":false,"real_riding_observed":false,"real_alighting_observed":false,"valid_each_tick":true,"safe_member_positions":true,"leader_step_budget":true,"unrelated_transit_publication_absent":true,"boundary_reconciliation_retained":true}
	_publication_capture("current_lift.input",{"boundary":"Two legal assembled groups before real route requests advance; lift has no accepted passengers or supplied boarding invitation","world":world.freeze(),"checks":checks.duplicate(true),"cold_index_events":tracker.events.duplicate(true)})
	if not checks.legal_input or not checks.current_projection or not checks.other_projection:
		sim.dispose()
		return {"ok":false,"case":"current_lift_publication","invalid_input":checks}
	var trace: Array = []
	var phases: Dictionary = {}
	var phase_first_ticks: Dictionary = {}
	var transitions: Array = []
	var first_error: String = ""
	var transit_publications: int = 0
	var unrelated_publications: int = 0
	var max_leader_step: float = 0.0
	var ticks: int = 0
	for index: int in 2000:
		var before: Dictionary = {}
		for owner: String in ["leader","other"]:
			var actor: Dictionary = world.facts.actors[owner]
			before[owner] = actor.location.get("crossing_cell",actor.location.get("cell",[])).duplicate()
		var old_phase: String = str(connection.phase)
		var other_live: bool = world.facts.moves.has("other")
		tracker.events.clear()
		suite._movement_tick(sim)
		ticks += 1
		var phase: String = str(connection.phase)
		phases[phase] = int(phases.get(phase,0))+1
		if not phase_first_ticks.has(phase): phase_first_ticks[phase] = world.sim_tick
		if phase!=old_phase: transitions.append({"tick":world.sim_tick,"from":old_phase,"to":phase})
		for owner: String in before:
			var actor: Dictionary = world.facts.actors[owner]
			var after: Array = actor.location.get("crossing_cell",actor.location.get("cell",[]))
			if before[owner].is_empty() or after.is_empty(): continue
			var distance: float = ConvoyTrail.point(before[owner]).distance_to(ConvoyTrail.point(after))
			max_leader_step = maxf(max_leader_step,distance)
			checks.leader_step_budget = checks.leader_step_budget and distance<=sim.space.walking_speed(actor)*WorldState.TICK_SECONDS+0.0001
			if owner=="other" and distance>0.0: checks.other_really_moved = true
		var queue_rows: Array = []
		for line: Array in connection.landing_queues.values():
			for entry: Dictionary in line:
				queue_rows.append(entry.duplicate(true))
				if entry.actor_id=="leader" and entry.members==movement.members: checks.real_queue_observed = true
		checks.real_boarding_observed = checks.real_boarding_observed or phase=="boarding"
		checks.real_riding_observed = checks.real_riding_observed or phase=="riding"
		checks.real_alighting_observed = checks.real_alighting_observed or phase=="alighting"
		var boundary_published: bool = false
		for event: Dictionary in tracker.events:
			if event.from_transit:
				if event.owner=="leader": transit_publications += 1
				elif not event.from_movement_boundary: unrelated_publications += 1
			if event.owner=="other" and event.from_movement_boundary and not event.from_transit: boundary_published = true
		if other_live: checks.boundary_reconciliation_retained = checks.boundary_reconciliation_retained and boundary_published
		checks.unrelated_transit_publication_absent = unrelated_publications==0
		checks.current_projection = checks.current_projection and _publication_projection(sim,tracker,movement)
		checks.other_projection = checks.other_projection and _publication_projection(sim,tracker,other)
		if world.facts.moves.has("leader"): checks.safe_member_positions = checks.safe_member_positions and _safe_positions(sim,movement)
		if world.facts.moves.has("other"): checks.safe_member_positions = checks.safe_member_positions and _safe_positions(sim,other)
		var validation: String = world.validate(suite.content)
		if first_error.is_empty() and not validation.is_empty(): first_error = validation
		checks.valid_each_tick = checks.valid_each_tick and validation.is_empty()
		trace.append({"tick":world.sim_tick,"phase":phase,"queues":queue_rows,"actors":world.facts.actors.duplicate(true),"moves":world.facts.moves.duplicate(true),"events":tracker.events.duplicate(true),"checks":checks.duplicate(true)})
		# Stage observations accumulate; only invariant failures stop early.
		if not checks.current_projection or not checks.other_projection or not checks.valid_each_tick or not checks.safe_member_positions or not checks.leader_step_budget or not checks.unrelated_transit_publication_absent or not checks.boundary_reconciliation_retained: break
		if not world.facts.moves.has("leader") and not world.facts.moves.has("other"): break
	checks.current_completed = not world.facts.moves.has("leader") and sim.space.at(world,"leader",2,[44,82])
	checks.other_completed = not world.facts.moves.has("other") and sim.space.at(world,"other",1,[34,66])
	checks.current_transit_publications_observed = transit_publications>0
	checks.membership_released = not sim.space._convoy_members.has("leader") and not sim.space._convoy_members.has("other") and _publication_projection(sim,tracker,movement) and _publication_projection(sim,tracker,other)
	checks.lift_released = connection.passenger_groups.is_empty() and connection.riders.is_empty() and connection.active_group.is_empty() and str(connection.phase)=="idle"
	_publication_capture("current_lift.trace",trace)
	_publication_capture("current_lift.final",world.freeze())
	var result: Dictionary = {"ok":_all(checks),"case":"current_lift_publication","checks":checks,"ticks":ticks,"step_seconds":WorldState.TICK_SECONDS,"phases":phases,"phase_first_ticks":phase_first_ticks,"transitions":transitions,"max_leader_step_cells":max_leader_step,"transit_publications":transit_publications,"unrelated_transit_publications":unrelated_publications,"first_error":first_error,"remaining_moves":world.facts.moves.duplicate(true)}
	sim.dispose()
	return result
