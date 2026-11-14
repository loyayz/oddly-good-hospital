extends RefCounted

class ObservedMovement extends HospitalMovement:
	var plans: Array[Dictionary] = []
	var contacts: Array[Dictionary] = []

	func _plan_half_pass(world: WorldState, actor: Dictionary, movement: Dictionary, forward: Vector2, sensor: Rect2, contacts: Array) -> bool:
		if not super._plan_half_pass(world,actor,movement,forward,sensor,contacts): return false
		var east: Dictionary = world.facts.actors.east
		var west: Dictionary = world.facts.actors.west
		var left: Rect2 = space.body_rectangle(east)
		var right: Rect2 = space.body_rectangle(west)
		var east_sensor := Rect2(left.end.x,left.position.y,1.0,left.size.y)
		var west_sensor := Rect2(right.position.x-1.0,right.position.y,1.0,right.size.y)
		plans.append({"east":world.facts.moves.east.local_move.duplicate(true),
			"west":world.facts.moves.west.local_move.duplicate(true),
			"partial":east_sensor.intersects(west_sensor,false) and east_sensor!=west_sensor,
			"exact_contacts":contacts==["west" if actor.id=="east" else "east"],
			"only_sensors_touch":not east_sensor.intersects(right,false) and not west_sensor.intersects(left,false)})
		return true

	func _local_collision(world: WorldState, actor: Dictionary, movement: Dictionary, contact: MotionResult) -> void:
		contacts.append({"actor":actor.id,"people":contact.blocker_actor_ids.duplicate(),"actual_motion":contact.actual_motion,
			"static_reason":contact.static_reason})
		super._local_collision(world,actor,movement,contact)

func run(suite: RefCounted) -> Dictionary:
	var open: Dictionary = _encounter(suite,false)
	var both_hits: Dictionary = _encounter(suite,false,true)
	var blocked: Dictionary = _encounter(suite,true)
	var narrow: Dictionary = _narrow_encounter(suite)
	var edges: Dictionary = _indexed_objects()
	var passage := _parked_encounter(suite,true)
	var alcove := _parked_encounter(suite,true,48)
	var shoulder := _parked_encounter(suite,false)
	var wide := _wide_encounter(suite)
	return {"ok":open.ok and both_hits.ok and blocked.ok and narrow.ok and edges.ok and passage.ok and alcove.ok and shoulder.ok and wide.ok,
		"details":{"open":open,"both_hits":both_hits,"blocked":blocked,"narrow":narrow,"edges":edges,"passage":passage,"alcove":alcove,"shoulder":shoulder,"wide":wide}}

func _wide_encounter(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var observed := ObservedMovement.new(sim.space)
	sim.space.movement = observed
	suite._add_actor(sim,"east","core:S56",[39,82])
	suite._add_actor(sim,"west","core:S56",[49,82])
	var east: Dictionary = sim.world.facts.actors.east
	var west: Dictionary = sim.world.facts.actors.west
	var requests := [sim.space.request_move(sim.world,"east",1,[52,82]),sim.space.request_move(sim.world,"west",1,[35,82])]
	var brushed := false
	for tick: int in 240:
		suite._movement_tick(sim)
		var overlap := sim.space.body_rectangle(east).intersection(sim.space.body_rectangle(west))
		if east.location.cell[1]==82.5 and west.location.cell[1]==81.5 and overlap.has_area(): brushed = true
		if sim.world.facts.moves.is_empty(): break
	var arrived := sim.space.at(sim.world,"east",1,[52,82]) and sim.space.at(sim.world,"west",1,[35,82])
	var result := {"ok":requests==["",""] and brushed and arrived,"brushed":brushed,"arrived":arrived,"plans":observed.plans,"contacts":observed.contacts.slice(0,2)}
	sim.dispose()
	return result

func _parked_encounter(suite: RefCounted, single_passage: bool, alcove_x: int = 45) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	if single_passage:
		for x: int in range(38,53):
			suite._block_cell(sim,[x,81])
			if x!=alcove_x: suite._block_cell(sim,[x,83])
		suite._block_cell(sim,[alcove_x,84])
		for y: int in FloorNavigation.SIDE:
			if y!=82 and y!=83: suite._block_cell(sim,[45,y])
		sim.world.touch()
	suite._add_actor(sim,"walker","core:S49",[40,82])
	var actor: Dictionary = sim.world.facts.actors.walker
	var east := sim.space._actor_rect(actor,Vector2(45,82),PI/2.0)
	var standing := sim.space._actor_rect(actor,Vector2(45,82))
	var parked_y := 82.0 if single_passage else 82.0+east.end.y-standing.position.y-0.06
	suite._add_actor(sim,"parked","core:S49",[45,parked_y])
	var parked: Dictionary = sim.world.facts.actors.parked
	var accepted := sim.space.request_move(sim.world,"walker",1,[50,82]).is_empty()
	var brushed := false
	var stayed_in_lane := true
	var walked := true
	var stepped_aside := false
	var parting: Dictionary = {}
	for tick: int in 220:
		var previous := ConvoyTrail.point(parked.location.cell)
		suite._movement_tick(sim)
		var point := ConvoyTrail.point(parked.location.cell)
		walked = walked and point.distance_to(previous)<=sim.space.walking_speed(parked)*WorldState.TICK_SECONDS+0.0001
		stepped_aside = stepped_aside or point!=Vector2(45,parked_y)
		brushed = brushed or sim.space.body_rectangle(actor).intersects(sim.space.body_rectangle(parked),false)
		if not single_passage and parting.is_empty() and absf(actor.location.cell[0]-45.0)<0.15 and sim.space.body_rectangle(actor).intersects(sim.space.body_rectangle(parked),false):
			parting = _depart_after_brushing(suite,sim.world.freeze())
		stayed_in_lane = stayed_in_lane and actor.location.cell[1]==82
		if sim.world.facts.moves.is_empty(): break
	var arrived := sim.space.at(sim.world,"walker",1,[50,82])
	var result := {"ok":accepted and walked and arrived and (stepped_aside if single_passage else brushed and stayed_in_lane and not stepped_aside and parting.get("ok",false)),
		"arrived":arrived,"walked":walked,"brushed":brushed,"parked":parked.location.cell,"walker":actor.location.cell,"parting":parting}
	sim.dispose()
	return result

func _depart_after_brushing(suite: RefCounted, facts: Dictionary) -> Dictionary:
	var sim := HospitalSimulation.new(WorldState.new(facts),suite.content)
	var parked: Dictionary = sim.world.facts.actors.parked
	var start := ConvoyTrail.point(parked.location.cell)
	var target := {"kind":"floor","floor_id":1,"cell":[start.x,87.0]}
	var request := sim.space.movement.request_floor_path(sim.world,"parked",[target])
	suite._movement_tick(sim)
	var offset := ConvoyTrail.point(parked.location.cell)-start
	var stepped_away := offset.y>0 and is_zero_approx(offset.x) and offset.length()<=sim.space.walking_speed(parked)*WorldState.TICK_SECONDS+0.0001
	for tick: int in 180:
		if sim.world.facts.moves.is_empty(): break
		suite._movement_tick(sim)
	var arrived := sim.space.at(sim.world,"parked",1,target.cell) and sim.space.at(sim.world,"walker",1,[50,82])
	sim.dispose()
	return {"ok":request.is_empty() and stepped_away and arrived,"first_offset":[offset.x,offset.y],"arrived":arrived}

func _encounter(suite: RefCounted, occupied_shoulder: bool, body_in_sensor: bool = false) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var observed := ObservedMovement.new(sim.space)
	sim.space.movement = observed
	suite._add_actor(sim,"east","core:S49",[40,82])
	suite._add_actor(sim,"west","core:S49",[41.2 if body_in_sensor else 42,82])
	if occupied_shoulder: suite._add_actor(sim,"parked","core:S49",[40,82.6])
	var accepted: bool = sim.space.request_move(sim.world,"east",1,[52,82]).is_empty()
	accepted = sim.space.request_move(sim.world,"west",1,[35,82]).is_empty() and accepted
	var east: Dictionary = sim.world.facts.actors.east
	var west: Dictionary = sim.world.facts.actors.west
	var sequence: Array = [sim.world.facts.moves.east.request_sequence,sim.world.facts.moves.west.request_sequence]
	var real_steps: bool = true
	var safe_sweeps: bool = true
	var restored: HospitalSimulation
	var restore_valid: bool = false
	var same_progress: bool = true
	var shifted: Array[bool] = [false,false]
	var original_intents: bool = true
	for _tick: int in (20 if occupied_shoulder else 180):
		var before_east: Rect2 = sim.space.body_rectangle(east)
		var before_west: Rect2 = sim.space.body_rectangle(west)
		var had_plan: bool = not observed.plans.is_empty()
		suite._movement_tick(sim)
		var after_east: Rect2 = sim.space.body_rectangle(east)
		var after_west: Rect2 = sim.space.body_rectangle(west)
		var step_limit: float = sim.space.walking_speed(east)*WorldState.TICK_SECONDS+0.0001
		real_steps = (real_steps and before_east.position.distance_to(after_east.position)<=step_limit
			and before_west.position.distance_to(after_west.position)<=step_limit)
		safe_sweeps = safe_sweeps and not BodySweep.intersects(before_east,after_east,before_west,after_west)
		if observed.plans.is_empty(): continue
		var plan: Dictionary = observed.plans[0]
		shifted[0] = shifted[0] or east.location.cell[1]==plan.east.target.cell[1]
		shifted[1] = shifted[1] or west.location.cell[1]==plan.west.target.cell[1]
		for id: String in ["east","west"]:
			var move: Variant = sim.world.facts.moves.get(id)
			if move!=null: original_intents = original_intents and move.request_sequence==sequence[0 if id=="east" else 1]
		if occupied_shoulder:
			if not observed.contacts.is_empty(): break
			continue
		if not had_plan:
			var snapshot: Dictionary = sim.world.freeze()
			restored = HospitalSimulation.new(WorldState.new(snapshot),suite.content)
			restore_valid = restored.world.validate(suite.content).is_empty()
		elif restored!=null:
			suite._movement_tick(restored)
			same_progress = same_progress and restored.world.freeze()==sim.world.freeze()
		if sim.world.facts.moves.is_empty(): break
	var first: Dictionary = observed.plans[0] if observed.plans.size()==1 else {}
	var half: bool = (not first.is_empty() and ConvoyTrail.point(first.east.target.cell)-ConvoyTrail.point(first.east.origin)==Vector2(0.0,0.5)
		and ConvoyTrail.point(first.west.target.cell)-ConvoyTrail.point(first.west.origin)==Vector2(0.0,-0.5))
	var checks: Dictionary = {"requests":accepted,"half":half,"partial_intersection":first.get("partial",false),"exact_contacts":first.get("exact_contacts",false),
		"expected_body_hit":first.get("only_sensors_touch",body_in_sensor)!=body_in_sensor,"real_steps":real_steps,"safe_sweeps":safe_sweeps,
		"original_intents":original_intents,"valid":sim.world.validate(suite.content).is_empty()}
	if occupied_shoulder:
		checks.ordinary_collision = observed.contacts.any(func(row: Dictionary) -> bool:
			return row.actor=="east" and "parked" in row.people and row.actual_motion==Vector2.ZERO)
		checks.parked_unchanged = sim.world.facts.actors.parked.location.cell==[40,82.6]
	else:
		checks.both_shifted = shifted==[true,true]
		checks.restore = restore_valid and same_progress
		checks.arrived = sim.world.facts.moves.is_empty() and sim.space.at(sim.world,"east",1,[52,82]) and sim.space.at(sim.world,"west",1,[35,82])
		checks.departed_cells_removed = not observed._sensing_directions.has("east") and not observed._sensing_directions.has("west")
	if restored!=null: restored.dispose()
	sim.dispose()
	return {"ok":checks.values().all(func(value: bool) -> bool: return value),"checks":checks,"plans":observed.plans,"contacts":observed.contacts}

func _indexed_objects() -> Dictionary:
	var index := BodyIndex.new()
	index.sensing_directions["peer"] = Vector2.LEFT
	index.update("peer",1,Rect2(94.75,82,0.5,0.5))
	var edge := Rect2(92.75,82,1,0.5)
	var sensor_only := Rect2(93,82.25,1,0.5)
	var both := Rect2(94,82.25,1,0.5)
	var checks: Dictionary = {
		"strict_edge":not index.sensing_overlaps("peer",1,edge,Vector2.LEFT),
		"separate_sensor":index._query(1,sensor_only)==["peer"] and index.sensing_overlaps("peer",1,sensor_only,Vector2.LEFT)
			and index.contact_candidates(1,sensor_only).is_empty(),
		"same_owner_two_shapes":index._query(1,both)==["peer"] and index.sensing_overlaps("peer",1,both,Vector2.LEFT)
			and index.contact_candidates(1,both)==["peer"],
		"opposing_and_same_floor_only":not index.sensing_overlaps("peer",1,both,Vector2.RIGHT)
			and not index.sensing_overlaps("peer",2,both,Vector2.LEFT)}
	var near := Rect2(1.0,1.0,0.5,0.5)
	var peer := Rect2(1.0,1.45,0.5,0.5)
	checks.turn_out_after_brushing = BodySweep.parting_shoulders(near,Rect2(near.position+Vector2.UP*0.1,near.size),peer,peer)
	checks.turn_in_remains_blocked = not BodySweep.parting_shoulders(near,Rect2(near.position+Vector2.DOWN*0.1,near.size),peer,peer)
	return {"ok":checks.values().all(func(value: bool) -> bool: return value),"checks":checks}

func _narrow_encounter(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var observed := ObservedMovement.new(sim.space)
	sim.space.movement = observed
	for x: int in range(38,51):
		sim.world.facts.floors.overrides["1"].blocked.append([x,81])
		sim.world.facts.floors.overrides["1"].blocked.append([x,83])
	sim.world.touch()
	suite._add_actor(sim,"east","core:S49",[40,82])
	suite._add_actor(sim,"west","core:S49",[46,82])
	var requests: Array = [sim.space.request_move(sim.world,"east",1,[52,82]),sim.space.request_move(sim.world,"west",1,[35,82])]
	for _tick: int in 220:
		suite._movement_tick(sim)
		if sim.world.facts.moves.is_empty(): break
	var wall_contact: bool = observed.contacts.any(func(row: Dictionary) -> bool:
		return not row.static_reason.is_empty() and row.actual_motion==Vector2.ZERO)
	var arrived: bool = sim.world.facts.moves.is_empty() and sim.space.at(sim.world,"east",1,[52,82]) and sim.space.at(sim.world,"west",1,[35,82])
	var valid: bool = sim.world.validate(suite.content).is_empty()
	sim.dispose()
	return {"ok":requests==["",""] and observed.plans.size()==1 and wall_contact and arrived and valid,
		"requests":requests,"plans":observed.plans.size(),"wall_contact":wall_contact,"arrived":arrived,"valid":valid}
