extends RefCounted

# Observe actual movement and the real local-route handoff; all collision,
# courtesy, search, FIFO and motion decisions still run in production code.
class ObservingMovement extends HospitalMovement:
	var contacts: Dictionary = {}
	var contact_attempts: Dictionary = {}
	var attempts: Dictionary = {}
	var local_requests: int = 0
	var safety_failures: Array = []
	var body_index_drift: Array = []
	func _init(geometry: HospitalSpace) -> void:
		super(geometry)
	func _move_step(world: WorldState, actor: Dictionary, movement: Dictionary, segment: Dictionary) -> HospitalMovement.MotionResult:
		attempts[actor.id] = int(attempts.get(actor.id,0))+1
		var before: Vector2 = ConvoyTrail.point(actor.location.cell)
		var result: HospitalMovement.MotionResult = super._move_step(world,actor,movement,segment)
		contacts[actor.id] = {"blocked":result!=null and result.blocked,
			"actors":result.blocker_actor_ids.duplicate() if result!=null else [],
			"actual":ConvoyTrail.point(actor.location.cell)-before}
		return result
	func _start_detour(world: WorldState, actor: Dictionary, movement: Dictionary) -> void:
		local_requests += 1
		super._start_detour(world,actor,movement)
	func _local_choose_options(world: WorldState, actor: Dictionary, movement: Dictionary, motion: Vector2, fixed: Array, allow_retreat: bool = true) -> bool:
		var chosen: bool=super._local_choose_options(world,actor,movement,motion,fixed,allow_retreat)
		if chosen: local_requests+=1
		return chosen
	func _movement_contacts(world: WorldState, actor_id: String, floor_id: int, broad: Rect2, sweeps: Array[BodyIndex.Record], members: Array, result: HospitalMovement.MotionResult, queries: Dictionary = {}, parting: bool = false) -> void:
		# Copy numeric envelopes before committing this attempt. Records are
		# shared runtime scratch; retaining their references would lose evidence.
		var proposed: Dictionary = {}
		for sweep: BodyIndex.Record in sweeps:
			proposed[sweep.id] = {"from":_rectangle(sweep.sweep_from),"to":_rectangle(sweep.sweep_to)}
		var accepted: Dictionary = {}
		for id: String in space._actor_index._sweeps:
			var sweep: BodyIndex.Record = space._actor_index._sweeps[id]
			accepted[id] = {"from":_rectangle(sweep.sweep_from),"to":_rectangle(sweep.sweep_to)}
		super._movement_contacts(world,actor_id,floor_id,broad,sweeps,members,result,queries,parting)
		contact_attempts[actor_id] = {"proposed":proposed,"accepted_earlier":accepted,"actual_contact_ids":result.blocker_actor_ids.duplicate()}
	func _rectangle(rectangle: Rect2) -> Array:
		return [rectangle.position.x,rectangle.position.y,rectangle.size.x,rectangle.size.y]

func run(suite: RefCounted) -> Dictionary:
	var single: Dictionary = _occupied_goal(suite,false)
	var follower: Dictionary = _occupied_goal(suite,true)
	var gap: Dictionary = _protected_trail(suite)
	var facing: Dictionary = _alternative_facing(suite)
	var sweep: Dictionary = _accepted_sweep_boundary(suite)
	var different: Dictionary = _different_goal_occupant(suite)
	var departing: Dictionary = _blocker_starts_walking(suite)
	var departed: Dictionary = _blocker_leaves_index(suite)
	return {"ok":single.ok and follower.ok and gap.ok and facing.ok and sweep.ok and different.ok and departing.ok and departed.ok,"actual_occupied_destination":single,"actual_convoy_leader_destination":follower,"actual_protected_trail_crossing":gap,"rectangular_body_alternative_arrival_facing":facing,"accepted_sweep_with_current_goal_clear":sweep,"different_actual_body_occupies_destination":different,"stationary_contact_starts_moving":departing,"stationary_contact_leaves_index":departed}

func _blocker_leaves_index(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var world: WorldState = sim.world
	var observer := ObservingMovement.new(sim.space)
	sim.space.movement = observer
	var goal: Array = [44,82]
	suite._add_actor(sim,"walker","core:S49",[40,82])
	suite._add_actor(sim,"departing","core:S49",goal)
	var request: String = sim.space.request_move(world,"walker",1,goal)
	var sequence: int = int(world.facts.moves.get("walker",{}).get("request_sequence",-1))
	var safe: bool = true
	for _tick: int in 40: safe = _physical_tick(sim) and safe
	var held: bool = observer._route_checks.get("walker",{}).get("goal_wait",{}).get("blocker","")=="departing"
	# Publish a completed departure at the indexing boundary. The waiting
	# walker must continue its existing request from its actual position.
	world.facts.actors.departing.location={"kind":"outside"}
	var forgotten: bool = sim.space.forget_actor(world,"departing")
	world.erase("actors","departing")
	var position: Array = world.facts.actors.walker.location.cell.duplicate()
	safe = _physical_tick(sim) and safe
	var resumed: bool = world.facts.actors.walker.location.cell!=position and int(world.facts.moves.get("walker",{}).get("request_sequence",-2))==sequence
	for _tick: int in 60:
		if not world.facts.moves.has("walker"): break
		safe = _physical_tick(sim) and safe
	var arrived: bool = sim.space.at(world,"walker",1,goal) and not world.facts.moves.has("walker")
	var validation: String = world.validate(suite.content)
	sim.dispose()
	return {"ok":request.is_empty() and safe and held and forgotten and resumed and arrived and validation.is_empty(),
		"held_by_departing_body":held,"removed_derived_body":forgotten,"kept_request_and_resumed_next_step":resumed,"arrived":arrived,"safe_steps":safe,"validation":validation}

func _blocker_starts_walking(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var observer: ObservingMovement = ObservingMovement.new(sim.space)
	sim.space.movement = observer
	suite._add_actor(sim,"a_walker","core:S49",[40,82])
	suite._add_actor(sim,"z_blocker","core:S49",[42,82])
	suite._add_actor(sim,"goal_body","core:S49",[46,82])
	var request: String = sim.space.request_move(sim.world,"a_walker",1,[46,82])
	var sequence: int = int(sim.world.facts.moves.get("a_walker",{}).get("request_sequence",-1))
	var safe: bool = true
	for _tick: int in 40: safe = _physical_tick(sim) and safe
	var held: bool = int(sim.space.query_counts.get("local_goal_occupied_waits",0))>1 and observer.local_requests==0
	# The first obstruction now owns a real journey. The other person stays
	# at the goal, so only the current encounter changes.
	var departure: String = sim.space.request_move(sim.world,"z_blocker",1,[42,85])
	safe = _physical_tick(sim) and safe
	var encounter: bool = observer.contacts.get("a_walker",{}).get("actors",[])==["z_blocker"]
	var goal_still_occupied: bool = sim.space.at(sim.world,"goal_body",1,[46,82])
	var move: Dictionary = sim.world.facts.moves.get("a_walker",{})
	var responds: bool = observer.local_requests>0 and int(move.get("request_sequence",-2))==sequence and move.get("target_cell",[])==[46,82]
	var validation: String = sim.world.validate(suite.content)
	var result: Dictionary = {"ok":request.is_empty() and departure.is_empty() and held and safe and encounter and goal_still_occupied and responds and validation.is_empty(),
		"request_error":request,"departure_error":departure,"previously_waited":held,"still_has_actual_contact":encounter,"goal_body_stays":goal_still_occupied,
		"encounter_uses_local_action_and_keeps_request":responds,"safe_steps":safe,"validation":validation}
	sim.dispose()
	return result

func _different_goal_occupant(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var observer: ObservingMovement = ObservingMovement.new(sim.space)
	sim.space.movement = observer
	suite._add_actor(sim,"z_walker","core:S49",[40,82])
	suite._add_actor(sim,"middle_body","core:S49",[42,82])
	suite._add_actor(sim,"a_goal_body","core:S49",[46,82])
	var requested: String = sim.space.request_move(sim.world,"z_walker",1,[46,82])
	var sequence: int = int(sim.world.facts.moves.get("z_walker",{}).get("request_sequence",-1))
	var safe: bool = true
	var original: bool = true
	var middle_contact_only: bool = false
	for _tick: int in 100:
		safe = _physical_tick(sim) and safe
		var move: Dictionary = sim.world.facts.moves.get("z_walker",{})
		original = original and move.get("target_cell",[])==[46,82] and int(move.get("request_sequence",-2))==sequence
		var contact: Array = observer.contacts.get("z_walker",{}).get("actors",[])
		middle_contact_only = middle_contact_only or "middle_body" in contact and not "a_goal_body" in contact
	var held: Array = sim.world.facts.actors.z_walker.location.cell.duplicate()
	var path: Array = sim.world.facts.moves.get("z_walker",{}).get("path",[]).duplicate(true)
	var waits: int = int(sim.space.query_counts.get("local_goal_occupied_waits",0))
	var attempts: int = int(observer.attempts.get("z_walker",0))
	for _tick: int in 40: safe = _physical_tick(sim) and safe
	var no_retry: bool = int(observer.attempts.get("z_walker",0))==attempts
	var stable: bool = waits>0 and int(sim.space.query_counts.get("local_goal_occupied_waits",0))>waits and int(sim.space.query_counts.get("route_dispatches",0))==1 and observer.local_requests==0 and sim.world.facts.actors.z_walker.location.cell==held and sim.world.facts.moves.get("z_walker",{}).get("path",[])==path and int(sim.world.facts.moves.get("z_walker",{}).get("request_sequence",-2))==sequence
	# Only the distant destination body leaves. The encountered middle body
	# stays put, so a newly allowed local route must really detour around it.
	var leave: String = sim.space.request_move(sim.world,"a_goal_body",1,[46,85])
	var clear_tick: int = -1
	var local_tick: int = -1
	var middle_stayed: bool = true
	var arrived: bool = false
	for tick: int in 240:
		safe = _physical_tick(sim) and safe
		middle_stayed = middle_stayed and sim.world.facts.actors.middle_body.location.cell==[42,82]
		var goal: Rect2 = sim.space._actor_rect(sim.world.facts.actors.z_walker,Vector2(46,82))
		if clear_tick<0 and not goal.intersects(sim.space.body_rectangle(sim.world.facts.actors.a_goal_body),false): clear_tick = tick
		if local_tick<0 and observer.local_requests>0: local_tick = tick
		if not sim.world.facts.moves.has("z_walker"):
			arrived = sim.space.at(sim.world,"z_walker",1,[46,82])
			break
	var promptly: bool = clear_tick>=0 and local_tick>=clear_tick and local_tick-clear_tick<=1
	var validation: String = sim.world.validate(suite.content)
	var result: Dictionary = {"ok":requested.is_empty() and original and middle_contact_only and stable and no_retry and leave.is_empty() and promptly and middle_stayed and arrived and safe and validation.is_empty(),"request_error":requested,"actual_contact_is_only_middle_body":middle_contact_only,"original_target_and_fifo_preserved":original,"no_useless_redispatch_while_other_body_at_goal":stable,"no_new_attempt_while_both_bodies_stay_put":no_retry,"held_location":held,"goal_occupied_waits":waits,"goal_body_departure_error":leave,"actual_goal_body_clear_tick":clear_tick,"local_detour_requested_tick":local_tick,"local_detour_by_next_boundary":promptly,"middle_body_stayed":middle_stayed,"local_route_requests":observer.local_requests,"actual_original_goal_arrival":arrived,"safe_real_steps":safe,"safety_failures":observer.safety_failures,"validation":validation,"remaining":sim.world.facts.moves.duplicate(true)}
	sim.dispose()
	return result

func _occupied_goal(suite: RefCounted, group: bool) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var observer: ObservingMovement = ObservingMovement.new(sim.space)
	sim.space.movement = observer
	suite._add_actor(sim,"z_walker","core:S49",[40,82])
	if group: suite._add_actor(sim,"z_follower","core:S49",[38,82])
	var blocker_cell: Array = [44,82]
	suite._add_actor(sim,"a_blocker","core:S49",blocker_cell)
	var requested: String = sim.space.request_group_move(sim.world,"z_walker",["z_walker","z_follower"],1,[44,82]) if group else sim.space.request_move(sim.world,"z_walker",1,[44,82])
	var sequence: int = int(sim.world.facts.moves.get("z_walker",{}).get("request_sequence",-1))
	var original_target: bool = true
	var safe: bool = true
	for _tick: int in 100:
		safe = _physical_tick(sim) and safe
		var move: Dictionary = sim.world.facts.moves.get("z_walker",{})
		original_target = original_target and move.get("target_cell",[])==[44,82] and int(move.get("request_sequence",-2))==sequence
	var occupied_waits: int = int(sim.space.query_counts.get("local_goal_occupied_waits",0))
	var dispatches: int = int(sim.space.query_counts.get("route_dispatches",0))
	var held_position: Array = sim.world.facts.actors.z_walker.location.cell.duplicate()
	var held_path: Array = sim.world.facts.moves.get("z_walker",{}).get("path",[]).duplicate(true)
	for _tick: int in 40: safe = _physical_tick(sim) and safe
	var stable: bool = occupied_waits>0 and int(sim.space.query_counts.get("local_goal_occupied_waits",0))>occupied_waits and observer.local_requests==0 and int(sim.space.query_counts.get("route_dispatches",0))==dispatches and dispatches==1 and sim.world.facts.actors.z_walker.location.cell==held_position and sim.world.facts.moves.get("z_walker",{}).get("path",[])==held_path and int(sim.world.facts.moves.get("z_walker",{}).get("request_sequence",-2))==sequence
	# The blocking body leaves through real movement. A separate calculation
	# boundary below supplies an accepted sweep that really crosses this step.
	var leave: String = sim.space.request_move(sim.world,"a_blocker",1,[44,85])
	var accepted_old_sweep: bool = false
	var old_sweep_allowed_detour: bool = false
	var clear_tick: int = -1
	var resume_tick: int = -1
	var arrived: bool = false
	for tick: int in 240:
		var previous: Array = sim.world.facts.actors.z_walker.location.cell.duplicate()
		var previous_requests: int = observer.local_requests
		var previous_waits: int = int(sim.space.query_counts.get("local_goal_occupied_waits",0))
		safe = _physical_tick(sim) and safe
		var goal_actor: Dictionary = sim.world.facts.actors.z_walker
		var goal_rect: Rect2 = Rect2(44,82,1,1) if group else sim.space._actor_rect(goal_actor,Vector2(blocker_cell[0],blocker_cell[1]))
		var current_clear: bool = not goal_rect.intersects(sim.space.body_rectangle(sim.world.facts.actors.a_blocker),false)
		if current_clear and clear_tick<0: clear_tick = tick
		if current_clear and sim.world.facts.actors.z_walker.location.cell!=previous and resume_tick<0: resume_tick = tick
		var contact: Dictionary = observer.contacts.get("z_walker",{})
		if not group and current_clear and contact.get("blocked",false) and "a_blocker" in contact.get("actors",[]):
			accepted_old_sweep = true
			old_sweep_allowed_detour = observer.local_requests>previous_requests and int(sim.space.query_counts.get("local_goal_occupied_waits",0))==previous_waits
		if not sim.world.facts.moves.has("z_walker"):
			arrived = sim.space.at(sim.world,"z_walker",1,[44,82])
			if group:
				var follower: Dictionary = sim.world.facts.actors.z_follower
				var gap: float = ConvoyTrail.point(follower.location.cell).distance_to(ConvoyTrail.point(goal_actor.location.cell))
				arrived = arrived and follower.location.floor_id==1 and gap<=2.0+HospitalMovement.POSITION_ROUNDING
			break
	var promptly: bool = clear_tick>=0 and resume_tick>=clear_tick and resume_tick-clear_tick<=1
	var validation: String = sim.world.validate(suite.content)
	var result: Dictionary = {"ok":requested.is_empty() and original_target and stable and safe and leave.is_empty() and promptly and arrived and validation.is_empty(),"group":group,"request_error":requested,"target_and_fifo_sequence_preserved":original_target,"repeated_current_goal_occupancy_did_not_redispatch":stable,"initial_dispatches":dispatches,"goal_waits_before_hold":occupied_waits,"safe_real_steps":safe,"safety_failures":observer.safety_failures,"blocker_departure_error":leave,"actual_goal_body_cleared_tick":clear_tick,"actual_motion_resumed_tick":resume_tick,"resumed_by_next_boundary":promptly,"accepted_past_sweep_observed_after_current_body_left":accepted_old_sweep if not group else null,"past_sweep_did_not_gate_local_route":old_sweep_allowed_detour if not group else null,"actual_original_goal_arrival":arrived,"local_route_requests_after_release":observer.local_requests,"validation":validation,"remaining":sim.world.facts.moves.duplicate(true)}
	sim.dispose()
	return result

func _protected_trail(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var observer: ObservingMovement = ObservingMovement.new(sim.space)
	sim.space.movement = observer
	# The physical bodies leave a visible gap, but this is occupied convoy
	# trail, not a free crossing. Start all actors outside each other's bodies.
	suite._add_actor(sim,"leader","core:S49",[44,82])
	suite._add_actor(sim,"follower","core:S49",[40,82])
	suite._add_actor(sim,"crossing","core:S49",[42,80])
	var requested: String = sim.space.request_group_move(sim.world,"leader",["leader","follower"],1,[50,82])
	var crossing: String = sim.space.request_move(sim.world,"crossing",1,[42,85])
	var gap: Rect2 = Rect2(42,82.3,0.2,0.2)
	var gap_has_no_member: bool = not gap.intersects(sim.space.body_rectangle(sim.world.facts.actors.leader),false) and not gap.intersects(sim.space.body_rectangle(sim.world.facts.actors.follower),false)
	var protected_before: bool = not sim.space._dynamic_clear(sim.world,"crossing",1,gap,[])
	var safe: bool = true
	var protected_steps: bool = true
	var encountered: bool = false
	var crossed: bool = false
	var arrived: bool = false
	for _tick: int in 300:
		safe = _physical_tick(sim) and safe
		encountered = encountered or "leader" in observer.contacts.get("crossing",{}).get("actors",[])
		var move: Dictionary = sim.world.facts.moves.get("leader",{})
		if move.has("convoy"):
			for region: Rect2 in ConvoyTrail.regions(move.convoy):
				protected_steps = protected_steps and not region.intersects(sim.space.body_rectangle(sim.world.facts.actors.crossing),false)
		arrived = not sim.world.facts.moves.has("leader") and sim.space.at(sim.world,"leader",1,[50,82]) and sim.space.at(sim.world,"follower",1,[46,82])
		crossed = not sim.world.facts.moves.has("crossing") and sim.space.at(sim.world,"crossing",1,[42,85])
		if arrived and crossed: break
	var validation: String = sim.world.validate(suite.content)
	var result: Dictionary = {"ok":requested.is_empty() and crossing.is_empty() and gap_has_no_member and protected_before and encountered and protected_steps and safe and arrived and crossed and validation.is_empty(),"request_error":requested,"crossing_request_error":crossing,"gap_between_actual_member_bodies":gap_has_no_member,"gap_reserved_before_first_step":protected_before,"crossing_encounters_convoy_owner":encountered,"outsider_never_enters_live_tail":protected_steps,"safe_real_steps":safe,"both_members_actually_arrived":arrived,"outsider_actually_crossed_after_clearance":crossed,"validation":validation,"safety_failures":observer.safety_failures,"remaining":sim.world.facts.moves.duplicate(true)}
	sim.dispose()
	return result

func _alternative_facing(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var observer: ObservingMovement = ObservingMovement.new(sim.space)
	sim.space.movement = observer
	# S52 is 1.2m wide by 1.8m deep. This actual obstacle intersects the south
	# edge of its current-facing destination AABB; an east/west arrival is clear.
	suite._add_actor(sim,"rectangle","core:S52",[44,78])
	suite._add_actor(sim,"edge_blocker","core:S49",[44.5,83.23])
	var actor: Dictionary = sim.world.facts.actors.rectangle
	var current_goal: Rect2 = sim.space._actor_rect(actor,Vector2(44,82))
	var turned: Dictionary = actor.duplicate(true)
	turned.facing = PI*0.5
	var alternative_goal: Rect2 = sim.space._actor_rect(turned,Vector2(44,82))
	var obstacle: Rect2 = sim.space.body_rectangle(sim.world.facts.actors.edge_blocker)
	var geometry: bool = current_goal.intersects(obstacle,false) and not alternative_goal.intersects(obstacle,false)
	var requested: String = sim.space.request_move(sim.world,"rectangle",1,[44,82])
	var actual_contact: bool = false
	var safe: bool = true
	for _tick: int in 150:
		safe = _physical_tick(sim) and safe
		actual_contact = actual_contact or "edge_blocker" in observer.contacts.get("rectangle",{}).get("actors",[])
		if observer.local_requests>0: break
	var waits: int = int(sim.space.query_counts.get("local_goal_occupied_waits",0))
	# The gate must permit a current local-route decision here. This is not an
	# acceptance of the route planner's handling of all orientation changes.
	var result: Dictionary = {"ok":requested.is_empty() and geometry and actual_contact and observer.local_requests>0 and waits==0 and safe,"request_error":requested,"current_facing_goal_intersects":current_goal.intersects(obstacle,false),"alternative_arrival_facing_goal_clear":not alternative_goal.intersects(obstacle,false),"actual_motion_collision":actual_contact,"local_route_decision_allowed":observer.local_requests>0,"false_unavoidable_goal_waits":waits,"safe_real_steps":safe,"actor":actor.location.duplicate(true),"remaining":sim.world.facts.moves.duplicate(true)}
	sim.dispose()
	return result

func _physical_tick(sim: HospitalSimulation) -> bool:
	var before: Dictionary = {}
	var positions: Dictionary={}
	for id: String in sim.world.ids("actors"):
		before[id] = sim.space.body_rectangle(sim.world.facts.actors[id])
		positions[id]=ConvoyTrail.point(sim.world.facts.actors[id].location.cell)
	(sim.space.movement as ObservingMovement).contacts.clear()
	(sim.space.movement as ObservingMovement).contact_attempts.clear()
	sim.space.advance(sim.world,sim.world.present_actor_count())
	sim.world.facts.sim_tick += 1
	sim.world.touch(false)
	sim.space.finish_boundary(sim.world)
	var ids: Array = sim.world.ids("actors")
	var canonical: Dictionary = {}
	var indexed: Dictionary = {}
	var observer: ObservingMovement = sim.space.movement
	var owners: Dictionary = {}
	for owner: String in sim.world.facts.moves:
		var move: Dictionary = sim.world.facts.moves[owner]
		if move.has("convoy"):
			for member: String in move.members: owners[member] = owner
	var index_valid: bool = true
	for id: String in ids:
		canonical[id] = sim.space.body_rectangle(sim.world.facts.actors[id])
		var owner: String = str(owners.get(id,id))
		var record: BodyIndex.Record = sim.space._actor_index._records.get(owner)
		var valid: bool = record!=null
		if owners.has(id):
			var expected: Array[Rect2] = ConvoyTrail.regions(sim.world.facts.moves[owner].convoy)
			valid = valid and record.regions==expected and (id==owner or not sim.space._actor_index._records.has(id))
		else:
			valid = valid and record.rect==canonical[id]
		indexed[id] = owner
		index_valid = index_valid and valid
		if not valid and observer.body_index_drift.size()<4:
			observer.body_index_drift.append({"tick":sim.world.sim_tick,"actor_id":id,"index_owner":owner,"canonical":_rect_fields(canonical[id]),"owner_missing":record==null,"indexed":_rect_fields(record.rect) if record!=null else []})
	if not index_valid:
		_record_safety_failure(sim,{"kind":"body_index_ownership"})
		return false
	for first: int in ids.size():
		var a: Rect2 = canonical[ids[first]]
		# A rectangular body's AABB corner moves when it turns. Walking budget
		# constrains the actor's real origin; complete changing-body sweeps
		# remain checked independently below.
		var distance: float=positions[ids[first]].distance_to(ConvoyTrail.point(sim.world.facts.actors[ids[first]].location.cell))
		if distance>0.2+0.0001:
			_record_safety_failure(sim,{"kind":"displacement","actor":ids[first],"distance":distance,"from":_rect_fields(before[ids[first]]),"to":_rect_fields(a)})
			return false
		for second: int in range(first+1,ids.size()):
			var b: Rect2 = canonical[ids[second]]
			if a.intersects(b,false) or BodySweep.intersects(before[ids[first]],a,before[ids[second]],b):
				_record_safety_failure(sim,{"kind":"body_or_sweep","first":ids[first],"second":ids[second],"endpoint_overlap":a.intersects(b,false),"sweep_intersects":BodySweep.intersects(before[ids[first]],a,before[ids[second]],b),"first_from":_rect_fields(before[ids[first]]),"first_to":_rect_fields(a),"second_from":_rect_fields(before[ids[second]]),"second_to":_rect_fields(b)})
				return false
	return true

func _rect_fields(rectangle: Rect2) -> Array:
	return [rectangle.position.x,rectangle.position.y,rectangle.size.x,rectangle.size.y]

func _record_safety_failure(sim: HospitalSimulation, detail: Dictionary) -> void:
	var observer: ObservingMovement = sim.space.movement
	if observer.safety_failures.size()>=4: return
	detail.tick = sim.world.sim_tick
	detail.actors = sim.world.facts.actors.duplicate(true)
	detail.moves = sim.world.facts.moves.duplicate(true)
	detail.contact_attempts = observer.contact_attempts.duplicate(true)
	detail.body_index_drift = observer.body_index_drift.duplicate(true)
	detail.indexed_bodies = {}
	for id: String in sim.space._actor_index._records: detail.indexed_bodies[id] = _rect_fields(sim.space._actor_index._records[id].rect)
	observer.safety_failures.append(detail)

# Legal collision-calculation input: an earlier accepted 0.2-cell step left
# the destination clear, but its timed sweep intersects this proposed step.
# No actor, route, arrival or work completion is synthesized by this query.
func _accepted_sweep_boundary(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	suite._add_actor(sim,"sweep_subject","core:S49",[43.5,82])
	suite._add_actor(sim,"past_blocker","core:S49",[44.1,82.5])
	var request: String = sim.space.request_move(sim.world,"sweep_subject",1,[44,82])
	sim.space.movement._dispatch_routes(sim.world,sim.world.present_actor_count())
	var movement: Dictionary = sim.world.facts.moves.get("sweep_subject",{})
	var actor: Dictionary = sim.world.facts.actors.sweep_subject
	var obstacle: Dictionary = sim.world.facts.actors.past_blocker
	var accepted: BodyIndex.Record = BodyIndex.Record.new()
	accepted.id = obstacle.id
	accepted.floor_id = 1
	accepted.sweep_from = sim.space._actor_rect(obstacle,Vector2(44.1,82.3))
	accepted.sweep_to = sim.space.body_rectangle(obstacle)
	var proposed: BodyIndex.Record = BodyIndex.Record.new()
	proposed.id = actor.id
	proposed.floor_id = 1
	proposed.sweep_from = sim.space.body_rectangle(actor)
	proposed.sweep_to = sim.space._actor_rect(actor,Vector2(43.7,82))
	var legal: bool = accepted.sweep_from.position.distance_to(accepted.sweep_to.position)<=0.2001 and proposed.sweep_from.position.distance_to(proposed.sweep_to.position)<=0.2001 and not accepted.sweep_from.intersects(proposed.sweep_from,false) and not accepted.sweep_to.intersects(proposed.sweep_from,false)
	sim.space._actor_index.commit_sweep(accepted,1)
	var before: Dictionary = sim.world.freeze()
	var contact: HospitalMovement.MotionResult = HospitalMovement.MotionResult.new()
	sim.space.movement._movement_contacts(sim.world,actor.id,1,proposed.sweep_from.merge(proposed.sweep_to),[proposed],[actor.id],contact)
	var current_goal_clear: bool = not sim.space._actor_rect(actor,Vector2(44,82)).intersects(accepted.sweep_to,false)
	var observed: bool = contact.blocked and contact.blocker_actor_ids==[obstacle.id] and BodySweep.intersects(proposed.sweep_from,proposed.sweep_to,accepted.sweep_from,accepted.sweep_to)
	var gate: bool = sim.space.movement._local_goal_occupied(sim.world,actor,movement,contact)
	var readonly: bool = before==sim.world.freeze()
	var result: Dictionary = {"ok":request.is_empty() and legal and observed and current_goal_clear and not gate and readonly,"request_error":request,"legal_fixed_step_collision_input":legal,"timed_accepted_sweep_really_hits":observed,"current_body_no_longer_at_goal":current_goal_clear,"does_not_gate_local_route":not gate,"world_unchanged":readonly,"actual_contacts":contact.blocker_actor_ids.duplicate()}
	sim.dispose()
	return result
