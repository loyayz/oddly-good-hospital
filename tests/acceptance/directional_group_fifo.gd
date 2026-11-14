extends SceneTree

const Cases = preload("res://tests/acceptance/space.gd")
const PhysicalQueue = preload("res://game/building/physical_queue.gd")
var suite = Cases.new()

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	suite.content = HospitalContent.new()
	var output: String = OS.get_cmdline_user_args()[0]
	var sim: HospitalSimulation = suite._fixture()
	const START_FLOOR: int = 32
	suite._history_height(sim,START_FLOOR)
	var built: CommandResult = suite._command(sim,"connector_build",{"definition_id":"core:VC03","floor_id":1,"cell":[36,69]})
	var connector_id: String = suite._connection(sim)
	var extended: bool = true
	for floor_id: int in range(2,START_FLOOR+1):
		extended = suite._command(sim,"connector_extend",{"connection_id":connector_id,"floor_id":floor_id}).accepted and extended
	var car: Dictionary = sim.world.facts.connectors[connector_id]
	car.floor_id=START_FLOOR
	var visit: Dictionary = suite._waiting_visit(sim,"fifo_patient",[44,81])
	var patient: String = visit.actor_id
	var family: String = "fifo_companion"
	suite._add_actor(sim,family,"core:S49",[45,81])
	sim.world.facts.actors[family].relative_of = patient
	sim.world.facts.visitors = {"next_scan_tick":0,"requests":{},"stays":{"fifo_family":{"id":"fifo_family","visit_id":visit.id,"actor_id":family,"purpose":"companion","phase":"walking","remaining_ticks":0,"life_task":{},"return_ward_first":false,"yielding":false}}}
	var ahead: Array[String] = []
	var goals: Dictionary = {}
	for i: int in 5:
		var key: String = "a_%d"%i
		ahead.append(key)
		suite._add_actor(sim,key,"core:S49",[40.8,81.2] if i==4 else [39+i,80])
		goals[key]=[40+i,83]
	goals[patient]=[47,83]
	goals[family]=[48,83]
	suite._add_actor(sim,"z_follower","core:S49",[48,78])
	goals.z_follower=[49,83]
	var party: Array = ahead.slice(0,3)
	var door: Rect2 = LiftLandingQueue.door_area(sim.space,car)
	var up: Dictionary = LiftLandingQueue._queue_points(sim.space,sim.world,car,1,1,[],party)
	var down: Dictionary = LiftLandingQueue._queue_points(sim.space,sim.world,car,1,-1,[],party)
	var down_layout: Dictionary = LiftLandingQueue.queue_layout(sim.space,car,1,-1)
	var area: Dictionary = PhysicalQueue.area_destination(down_layout)
	var edge := Vector2(door.position.x,door.end.y)
	var near: Vector2 = edge+Vector2(-0.2,0.0)
	var clear: Vector2 = edge+Vector2.LEFT
	var body: Dictionary = sim.world.facts.actors[ahead[0]].duplicate()
	body.location={"kind":"floor","floor_id":1,"cell":[near.x,near.y]}
	var origin_only_inside: bool = PhysicalQueue.reached_area(sim.space,body,area)
	body.location.cell=[clear.x,clear.y]
	var body_outside_lane: bool = PhysicalQueue.reached_area(sim.space,body,area)
	var mirrored: bool = true
	for id: String in party:
		mirrored = mirrored and up[id].rect.position.y>=door.end.y and down[id].rect.position.y>=door.end.y
	for index: int in range(1,party.size()):
		mirrored = mirrored and up[party[index]].rect.position.x>up[party[index-1]].rect.position.x
		mirrored = mirrored and down[party[index]].rect.position.x<down[party[index-1]].rect.position.x
	var errors: Array = []
	for id: String in ahead.slice(0,4):
		var reason: String = sim.space.request_move(sim.world,id,2,goals[id])
		if not reason.is_empty(): errors.append({"actor":id,"reason":reason})
	var input_validation: String = sim.world.validate(suite.content)
	if not input_validation.is_empty(): errors.append(input_validation)
	FileAccess.open(output+"-input.bin",FileAccess.WRITE).store_var(sim.world.freeze(),false)
	var board_ticks: Dictionary = {}
	var blocked_head: bool = false
	var never_split: bool = true
	var no_overtake: bool = true
	var within_capacity: bool = true
	var complete: bool = false
	var arrived: Array = []
	var off_center_arrival: bool = false
	var all_at_tail: bool = true
	var last_solo_called: bool = false
	var family_called: bool = false
	var follower_called: bool = false
	var saw_handoff: bool = false
	for step: int in 1800:
		if not errors.is_empty(): break
		var previous: Array = car.landing_queues.get("1:1",[]).duplicate()
		suite._movement_tick(sim)
		var line: Array = car.landing_queues.get("1:1",[])
		var walking: Dictionary = car.get("door_approach",{})
		if previous.size()>1 and is_same(previous.front(),walking):
			var successor: Dictionary = previous[1]
			saw_handoff=true
			if line.is_empty() or not is_same(line.front(),successor) or sim.world.facts.moves[successor.actor_id].has("lift_boarding_call") or walking.actor_id in car.riders:
				errors.append("The walking party must leave the line before crossing; its successor waits for its own call")
		for entry: Dictionary in line:
			if entry.actor_id in arrived: continue
			arrived.append(entry.actor_id)
			var placements: Dictionary=LiftLandingQueue._queue_points(sim.space,sim.world,car,1,1,line)
			for owner: String in entry.leader_ids:
				var actor: Dictionary=sim.world.facts.actors[owner]
				var place: Dictionary=placements[owner]
				all_at_tail=all_at_tail and actor.location.get("floor_id")==1 and place.rect.has_point(sim.space.body_rectangle(actor).get_center())
				off_center_arrival=off_center_arrival or not sim.space.at(sim.world,owner,1,place.cell)
		if not last_solo_called and arrived.size()==4:
			last_solo_called = true
			var reason: String = sim.space.request_move(sim.world,ahead[4],2,goals[ahead[4]])
			if not reason.is_empty(): errors.append({"actor":ahead[4],"reason":reason})
		if not family_called and ahead.all(func(id: String) -> bool: return id in arrived):
			family_called = true
			for id: String in [patient,family]:
				var reason: String = sim.space.request_move(sim.world,id,2,goals[id])
				if not reason.is_empty(): errors.append({"actor":id,"reason":reason})
		if not follower_called and patient in arrived:
			follower_called = true
			var reason: String = sim.space.request_move(sim.world,"z_follower",2,goals.z_follower)
			if not reason.is_empty(): errors.append({"actor":"z_follower","reason":reason})
		if not blocked_head and car.phase=="riding" and car.from==1 and car.to==2 and car.riders.size()==ahead.size():
			if ahead.all(func(id: String) -> bool: return id in car.riders) and not line.is_empty() and line[0].members==[patient,family]:
				blocked_head = not LiftController._fits(sim.space,car,line[0]) and LiftController.capacity(sim.space,car)-car.riders.size()==1
		for id: String in car.riders:
			if not board_ticks.has(id): board_ticks[id]=sim.world.sim_tick
		never_split = never_split and ((patient in car.riders)==(family in car.riders))
		no_overtake = no_overtake and (not "z_follower" in car.riders or board_ticks.has(patient))
		within_capacity = within_capacity and car.riders.size()<=6
		var validation: String = sim.world.validate(suite.content)
		if not validation.is_empty(): errors.append({"tick":sim.world.sim_tick,"reason":validation})
		complete = goals.keys().all(func(id: String) -> bool: return sim.space.at(sim.world,id,2,goals[id]) and not sim.world.facts.moves.has(id))
		if complete: break
		if step%100==99: await process_frame
	var joined_in_order: bool = arrived.size()==7
	for index: int in range(1,arrived.size()):
		joined_in_order = joined_in_order and board_ticks.get(arrived[index-1],-1)<board_ticks.get(arrived[index],-1)
	var checks: Dictionary = {"complete":complete,"input_valid":input_validation.is_empty() and built.accepted and extended,"mirrored":mirrored,"approach_leaves_lane_clear":not origin_only_inside and body_outside_lane,"observed_insufficient_remainder":blocked_head,"never_split":never_split,"within_capacity":within_capacity,"no_overtake":no_overtake and joined_in_order,"same_board_tick":board_ticks.has(patient) and board_ticks.get(patient)==board_ticks.get(family),"follower_after_group":board_ticks.get("z_follower",-1)>board_ticks.get(patient,0),"valid":errors.is_empty()}
	checks.actual_tail_at_admission=all_at_tail
	checks.successor_while_previous_walks=saw_handoff
	checks.natural_standing_position=off_center_arrival
	var result: Dictionary = {"ok":not checks.values().has(false),"checks":checks,"errors":errors,"arrival_order":arrived,"board_ticks":board_ticks,"steps":sim.world.sim_tick,"connector":car,"moves":sim.world.facts.moves}
	FileAccess.open(output+".json",FileAccess.WRITE).store_string(JSON.stringify(result,"\t"))
	FileAccess.open(output+"-final.bin",FileAccess.WRITE).store_var(sim.world.freeze(),false)
	print(JSON.stringify({"ok":result.ok,"checks":checks,"errors":errors,"board_ticks":board_ticks,"steps":result.steps}))
	sim.dispose()
	quit(0 if result.ok else 1)
