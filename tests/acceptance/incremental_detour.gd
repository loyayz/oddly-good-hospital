extends RefCounted

# Explicit local-detour inputs followed by real movement ticks. No location,
# arrival, or service completion is written by these tests after setup.
func _point(x: float,y: float) -> Dictionary:
	return {"kind":"floor","floor_id":1,"cell":[x,y]}

func run(suite: RefCounted) -> Dictionary:
	var rows: Array=[_static_successor(suite),_fractional_target(suite),_trail_boundary(suite)]
	var retreat: Dictionary = load("res://tests/acceptance/retreat_blocker_contract.gd").new().run(suite.content)
	rows.append({"case":"retreat_contact_contract","ok":retreat.ok,"details":retreat})
	# Existing production support-exit fixture includes real departure, a newly
	# obstructed exit, bounded steps, posture handoff and original-goal completion.
	var support: Dictionary=load("res://tests/acceptance/movement_review.gd").new()._ready_support_exit(suite)
	rows.append({"case":"existing_real_support_exit","ok":support.ok,"details":support})
	var ok: bool=true
	for row: Dictionary in rows: ok=ok and bool(row.ok)
	return {"ok":ok,"cases":rows,"scope":"Incremental movement and predicate boundaries; cross-floor travelled requires a separate actual transit fixture and is not claimed covered here."}

func _static_successor(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation=suite._fixture()
	suite._add_actor(sim,"walker","core:S49",[35,70])
	var request: String=sim.space.request_move(sim.world,"walker",1,[45,70])
	suite._movement_tick(sim)
	var move: Dictionary=sim.world.facts.moves.get("walker",{})
	if move.is_empty():
		sim.dispose();return {"case":"static_nearest_successor","ok":false,"reason":"request did not produce movement"}
	var sequence: int=move.request_sequence
	var dispatch_before: int=int(sim.space.query_counts.get("route_dispatches",0))
	# Subdivide the still-unwalked straight route into equivalent floor
	# checkpoints, then declare a new static obstacle at its nearest checkpoint.
	move.path=[_point(40,70),_point(41,70),_point(45,70)];move.cursor=0
	sim.world.facts.floors.overrides["1"].blocked.append([40,70]);sim.world.touch()
	var input_validation: String=sim.world.validate(suite.content)
	sim.space.movement._local_choose(sim.world,sim.world.facts.actors.walker,move,Vector2.RIGHT)
	var helper: RefCounted=load("res://tests/acceptance/movement_detour.gd").new()
	var errors: Array=[];var side_seen: bool=false;var passed_obstacle: bool=false;var steps: int=0
	for tick: int in 250:
		var error: String=helper._tick(suite,sim,["walker"])
		if not error.is_empty(): errors.append(error);break
		steps=tick+1
		var actor: Dictionary=sim.world.facts.actors.walker
		var rect: Rect2=sim.space.body_rectangle(actor)
		if rect.intersects(Rect2(40,70,1,1),false): errors.append("crossed static obstacle");break
		side_seen=side_seen or not is_equal_approx(float(actor.location.cell[1]),70.0)
		var active: Dictionary=sim.world.facts.moves.get("walker",{})
		if not active.is_empty():
			if int(active.request_sequence)<sequence or active.target_cell!=[45,70] or int(active.target_floor)!=1: errors.append("original goal changed");break
			passed_obstacle=passed_obstacle or float(actor.location.cell[0])>=41.0
		if active.is_empty(): break
	var arrived: bool=sim.space.at(sim.world,"walker",1,[45,70]) and not sim.world.facts.moves.has("walker")
	var extra_dispatches: int=int(sim.space.query_counts.get("route_dispatches",0))-dispatch_before
	var row: Dictionary={"case":"static_nearest_successor","ok":request.is_empty() and input_validation.is_empty() and errors.is_empty() and side_seen and passed_obstacle and arrived and extra_dispatches<=1,"additional_route_dispatches":extra_dispatches,"input_validation":input_validation,"errors":errors,"side_seen":side_seen,"passed_obstacle":passed_obstacle,"arrived":arrived,"ticks":steps}
	sim.dispose();return row

func _fractional_target(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation=suite._fixture()
	suite._add_actor(sim,"walker","core:S49",[35,70])
	sim.world.facts.floors.overrides["1"].blocked.append([41,70]);sim.world.touch()
	var actor: Dictionary=sim.world.facts.actors.walker
	var query: RouteClearance=sim.space.navigation.structural_clearance(sim.world,actor,1)
	var before: Dictionary=sim.world.freeze()
	# Integer truncation at (40,70) misses the adjacent static cell. This is a
	# decision boundary only, not a fabricated arrival at the fractional goal.
	var rejected: bool=not query.position_reason(Vector2(40.25,70)).is_empty()
	var discriminates: bool=query.reason(Vector2i(40,70)).is_empty() and not query.position_reason(Vector2(40.25,70)).is_empty()
	var readonly: bool=before==sim.world.freeze()
	var request: String=sim.space.request_move(sim.world,"walker",1,[35,72.25])
	var helper: RefCounted=load("res://tests/acceptance/movement_detour.gd").new()
	var errors: Array=[]
	for tick: int in 120:
		var error: String=helper._tick(suite,sim,["walker"])
		if not error.is_empty(): errors.append(error);break
		if not sim.world.facts.moves.has("walker"): break
	var arrived: bool=sim.space.at(sim.world,"walker",1,[35,72.25]) and not sim.world.facts.moves.has("walker")
	var row: Dictionary={"case":"fractional_target_static_and_actual_safe_arrival","ok":rejected and discriminates and readonly and request.is_empty() and errors.is_empty() and arrived,"fractional_obstacle_rejected":rejected,"integer_vs_fractional_discriminates":discriminates,"readonly":readonly,"errors":errors,"safe_fractional_arrived":arrived}
	sim.dispose();return row

# Pure retained-checkpoint projection, not a claim that transit occurred here.
func _trail_boundary(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation=suite._fixture()
	var old: Dictionary=_point(10,10)
	var foreign: Dictionary=_point(20,20);foreign.floor_id=2
	var current: Dictionary=_point(30,30)
	var last: Dictionary=_point(31,30)
	var movement: Dictionary={"travelled":[old,foreign,current,last]}
	var before: Dictionary=current.duplicate(true)
	var history: Array=sim.space.movement._local_travelled(movement,1)
	var same: bool=history==[current,last]
	history[0].cell[0]=999
	var readonly: bool=current==before
	var other: Array=sim.space.movement._local_travelled(movement,2)
	sim.dispose()
	return {"case":"continuous_floor_trail_projection","ok":same and readonly and other.is_empty(),"last_visit_only":same,"deep_copy":readonly,"not_current_floor_empty":other.is_empty(),"scope":"Projection boundary only; no fabricated completed A-B-A travel."}
