extends SceneTree

const SpaceCases = preload("res://tests/acceptance/space.gd")

class ContactRecorder extends HospitalMovement:
	var contact_count: int = 0

	func _local_collision(world: WorldState, actor: Dictionary, movement: Dictionary, contact: MotionResult) -> void:
		if actor.id=="walker" and contact.blocker_actor_ids.has("waiting"):
			contact_count += 1
		super._local_collision(world,actor,movement,contact)

var suite = SpaceCases.new()

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	suite.content = HospitalContent.new()
	var rows: Array = [_case(false),_case(true),_occupied_approach()]
	var ok: bool = rows.all(func(row: Dictionary) -> bool: return row.ok)
	var report: Dictionary = {"ok":ok,"rows":rows}
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if not args.is_empty():
		FileAccess.open(args[0],FileAccess.WRITE).store_string(JSON.stringify(report,"\t"))
	print(JSON.stringify(report))
	quit(0 if ok else 1)

func _case(queued: bool) -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture() if queued else suite._fixture()
	var world: WorldState = sim.world
	var recorder := ContactRecorder.new(sim.space)
	sim.space.movement = recorder
	var wait_position := Vector2(44,82)
	var lift: Dictionary = {}
	if queued:
		lift = _hold_lift_above(sim)
		wait_position = LiftLandingQueue.queue_edge(sim.space,lift,1)+Vector2.DOWN
	suite._add_actor(sim,"waiting","core:S49",[wait_position.x,wait_position.y])
	if queued:
		var request: String = sim.space.request_move(world,"waiting",2,[46,84])
		if not request.is_empty():
			sim.dispose()
			return {"ok":false,"case":"queued","request":request}
		for tick: int in 60:
			suite._movement_tick(sim)
			if sim.space.lift_landings.queued("waiting") and HospitalTransit.waiting(world,world.facts.moves.waiting): break
		if not sim.space.lift_landings.queued("waiting") or not HospitalTransit.waiting(world,world.facts.moves.waiting):
			var movement: Dictionary = world.facts.moves.waiting.duplicate(true)
			sim.dispose()
			return {"ok":false,"case":"queued","reason":"No stationary elevator queue entry","movement":movement}

	var stationary: Dictionary = world.facts.actors.waiting.duplicate(true)
	var stationary_move: Dictionary = world.facts.moves.get("waiting",{}).duplicate(true)
	var queue_order: Dictionary = lift.get("landing_queues",{}).duplicate(true)
	var waiting_cell: Array = stationary.location.cell
	var start: Array = [float(waiting_cell[0])-0.6,waiting_cell[1]]
	var goal: Array = [floorf(start[0])-1.0,start[1]]
	suite._add_actor(sim,"walker","core:S49",start)
	var walker: Dictionary = world.facts.actors.walker
	# Legal pre-contact input for an existing one-cell retreat. The blocking
	# body and the following return to the original goal use real movement.
	var sequence: int = int(world.facts.get("move_request_next",0))+1
	world.facts["move_request_next"] = sequence
	world.facts.moves["walker"] = {
		"actor_id":"walker","path":[_point(goal)],"cursor":0,
		"travelled":[_point(start)],"blocked_since":-1,
		"request_sequence":sequence,"target_floor":1,"target_cell":goal,
		"local_move":{"origin":start.duplicate(),"target":_point([start[0]+1.0,start[1]]),"retreat":true},
	}
	var initial: String = world.validate(suite.content)
	var stationary_unchanged: bool = true
	var order_unchanged: bool = true
	var safe_steps: bool = true
	for tick: int in 100:
		var before: Vector2 = ConvoyTrail.point(walker.location.cell)
		suite._movement_tick(sim)
		var movement: Dictionary = world.facts.moves.get("walker",{})
		stationary_unchanged = stationary_unchanged and world.facts.actors.waiting==stationary and world.facts.moves.get("waiting",{})==stationary_move
		stationary_unchanged = stationary_unchanged and lift.get("landing_queues",{})==queue_order
		order_unchanged = order_unchanged and (movement.is_empty() or movement.request_sequence==sequence and movement.target_cell==goal)
		var after: Vector2 = ConvoyTrail.point(walker.location.cell)
		safe_steps = safe_steps and before.distance_to(after)<=sim.space.walking_speed(walker)*WorldState.TICK_SECONDS+0.0001
		safe_steps = safe_steps and not sim.space.body_rectangle(walker).intersects(sim.space.body_rectangle(world.facts.actors.waiting),false)
		if movement.is_empty(): break
	var arrived: bool = not world.facts.moves.has("walker") and sim.space.at(world,"walker",1,goal)
	var final: String = world.validate(suite.content)
	var checks: Dictionary = {
		"legal_input":initial.is_empty(),"actual_retreat_contact":recorder.contact_count>0,
		"stationary_body_and_journey_unchanged":stationary_unchanged,"original_goal_and_order":order_unchanged,
		"safe_steps":safe_steps,"walker_reaches_goal":arrived,"legal_final":final.is_empty(),
	}
	var result: Dictionary = {
		"ok":not checks.values().has(false),"case":"queued" if queued else "standing","checks":checks,
		"initial_validation":initial,"final_validation":final,"contacts":recorder.contact_count,
		"walker":walker.duplicate(true),"waiting_before":stationary,"waiting_after":world.facts.actors.waiting.duplicate(true),
	}
	sim.dispose()
	return result

func _occupied_approach() -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture()
	var world: WorldState = sim.world
	var recorder := ContactRecorder.new(sim.space)
	sim.space.movement = recorder
	var lift: Dictionary = _hold_lift_above(sim)
	var approach: Vector2 = ConvoyTrail.point(lift.anchor)+Vector2(8,4)
	var target: Array = [approach.x,approach.y]
	var start: Array = [approach.x-0.6,approach.y]
	suite._add_actor(sim,"waiting","core:S49",target)
	suite._add_actor(sim,"walker","core:S49",start)
	# A standing body occupies the floor leg's end. Contact must never
	# become queue arrival before the walker actually completes that leg.
	var ride: Dictionary = {"kind":"connector","connector_id":lift.id,"from":1,"to":2}
	world.facts["move_request_next"] = 1
	world.facts.moves["walker"] = {
		"actor_id":"walker","path":[_point(target),ride],"cursor":0,
		"travelled":[_point(start)],"blocked_since":-1,"request_sequence":1,
		"target_floor":2,"target_cell":[46,84],
		"local_move":{"origin":start.duplicate(),"target":_point(target),"rejoin":{"index":0,"cell":target.duplicate()}},
	}
	var stationary: Dictionary = world.facts.actors.waiting.duplicate(true)
	var initial: String = world.validate(suite.content)
	suite._movement_tick(sim)
	var made_contact: bool = recorder.contact_count==1
	var no_admission_on_contact: bool=true
	for tick: int in 15:
		no_admission_on_contact=no_admission_on_contact and not sim.space.lift_landings.queued("walker") and world.facts.actors.waiting==stationary
		suite._movement_tick(sim)
	var clears: String=sim.space.request_floor_move(world,"waiting",1,[approach.x+4.0,approach.y])
	for tick: int in 240:
		if sim.space.lift_landings.queued("walker"): break
		suite._movement_tick(sim)
	var movement: Dictionary = world.facts.moves.get("walker",{})
	var line: Array = lift.landing_queues.get("1:1",[])
	var point: Dictionary = LiftLandingQueue._queue_points(sim.space,world,lift,1,1,line).get("walker",{})
	var final: String = world.validate(suite.content)
	var checks: Dictionary = {
		"legal_input":initial.is_empty(),"actual_contact":made_contact,
		"no_admission_until_the_route_finishes":no_admission_on_contact,"blocker_walks_clear":clears.is_empty() and not world.facts.moves.has("waiting"),
		"joins_at_real_position":not point.is_empty() and sim.space.at(world,"walker",1,point.cell),
		"original_ride_and_request":HospitalTransit.journey(movement)==ride and not movement.has("local_move") and movement.get("request_sequence")==1 and movement.get("target_floor")==2 and movement.get("target_cell")==[46,84],
		"legal_final":final.is_empty(),
	}
	var result: Dictionary = {"case":"occupied_approach","ok":not checks.values().has(false),"checks":checks,
		"initial_validation":initial,"final_validation":final,"move":movement.duplicate(true),"walker":world.facts.actors.walker.location.duplicate(),"lift_floor":lift.floor_id}
	sim.dispose()
	return result

func _hold_lift_above(sim: HospitalSimulation) -> Dictionary:
	const START_FLOOR: int = 20
	var connector_id: String = suite._connection(sim)
	suite._history_height(sim,START_FLOOR)
	for floor_id: int in range(3,START_FLOOR+1):
		suite._command(sim,"connector_extend",{"connection_id":connector_id,"floor_id":floor_id})
	var lift: Dictionary = sim.world.facts.connectors[connector_id]
	lift.floor_id=START_FLOOR
	return lift

func _point(cell: Array) -> Dictionary:
	return {"kind":"floor","floor_id":1,"cell":cell.duplicate()}
