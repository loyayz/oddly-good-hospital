extends RefCounted
var suite=preload("res://tests/acceptance/space.gd").new()
func run_passage(content: HospitalContent)->Dictionary:
	suite.content=content
	var cases: Array=[_wide(),_narrow(),_remodel(),_walk_widenable_door(),_visual_opening("core:S01",3.2),_visual_opening("core:S49",2.2),_visual_opening("core:S55",3.2),_edge_lane(),_crossing_lines()]
	return {"passed":not cases.any(func(r: Dictionary)->bool:return not r.ok),"cases":cases}

func _crossing_lines() -> Dictionary:
	# A sweep can straddle multiple parallel door lines. Touching the side
	# of a door leaves its resale state untouched.
	var sim: HospitalSimulation=suite._fixture()
	var rejected: String=""
	var rooms: Array[String]=[]
	for origin: Array in [[45,70],[45,78],[53,70]]:
		var id: String="lines_"+str(rooms.size())
		var command: CommandResult=suite._command(sim,"build_room",suite._room(id,origin))
		if not command.accepted:
			rejected=command.reason if not command.reason.is_empty() else command.code
			break
		rooms.append(id)
	var doors: Array=[]
	for id: String in rooms: doors.append(suite._doors(sim.world,id)[0])
	var ok: bool=false
	var untouched: bool=false
	if doors.size()==3:
		var x: float=doors[0].cell[0]
		var low:=Rect2(x-1,float(doors[0].cell[1])-2,1,1)
		var high:=Rect2(x-1,float(doors[1].cell[1])+1,1,1)
		sim.space.record_door_crossing(sim.world,1,low,high)
		untouched=doors.all(func(d: Dictionary)->bool:return not d.used)
		low.position.x=x
		high.position.x=x
		sim.space.record_door_crossing(sim.world,1,high,low)
		ok=untouched and doors[0].used and doors[1].used and not doors[2].used
	sim.dispose()
	return {"case":"parallel_door_lines_and_strict_edge","ok":ok,"build_rejection":rejected,"edge_untouched":untouched,"doors":doors}

func _setup(wide: bool, wide_id: String="core:DR04")->Dictionary:
	var sim: HospitalSimulation=suite._fixture()
	var draft: Dictionary=suite._room("passage",[45,70],[8,8])
	draft.door.definition_id=wide_id if wide else "core:DR01"
	var build: CommandResult=suite._command(sim,"build_room",draft)
	var doors: Array=suite._doors(sim.world,"passage")
	return {"sim":sim,"built":build.accepted,"door":doors[0] if not doors.is_empty() else {}}
func _touching(sim: HospitalSimulation, id: String, door: Dictionary)->bool:
	return sim.space.body_rectangle(sim.world.facts.actors[id]).intersects(sim.space._door_rect(door,int(door.span)),false)
func _wide()->Dictionary:
	var f: Dictionary=_setup(true);var sim: HospitalSimulation=f.sim;var w: WorldState=sim.world;var door: Dictionary=f.door
	if door.is_empty():sim.dispose();return {"case":"two_lanes_real_opposite_passage","ok":false,"build":f.built}
	var xx: int=int(door.cell[0]);var yy: int=int(door.cell[1])
	suite._add_actor(sim,"out","core:S49",[xx,yy-2]);suite._add_actor(sim,"in","core:S49",[xx+1,yy+3])
	var before_used: bool=bool(door.get("used",false))
	var a: String=sim.space.request_move(w,"out",1,[xx,yy+3])
	var b: String=sim.space.request_move(w,"in",1,[xx+1,yy-3])
	var no_early: bool=not before_used and not bool(door.get("used",false))
	var no_overlap: bool=true;var simultaneous: bool=false;var no_reservation: bool=true;var no_premature: bool=true;var physical_seen: bool=false;var busy_seen: bool=false
	var trace: Array=[]
	for tick: int in 100:
		var old_a: Rect2=sim.space.body_rectangle(w.facts.actors.out);var old_b: Rect2=sim.space.body_rectangle(w.facts.actors["in"])
		suite._movement_tick(sim)
		var ra: Rect2=sim.space.body_rectangle(w.facts.actors.out);var rb: Rect2=sim.space.body_rectangle(w.facts.actors["in"])
		var aperture: Rect2=sim.space._door_rect(door,int(door.span))
		physical_seen=physical_seen or old_a.merge(ra).intersects(aperture,false) or old_b.merge(rb).intersects(aperture,false)
		no_premature=no_premature and (not bool(door.get("used",false)) or physical_seen)
		no_overlap=no_overlap and not ra.intersects(rb,false)
		simultaneous=simultaneous or (_touching(sim,"out",door) and _touching(sim,"in",door))
		no_reservation=no_reservation and not w.facts.adaptations.has(door.id)
		if _touching(sim,"out",door) or _touching(sim,"in",door):
			busy_seen=busy_seen or sim.services.remodel._room_door_occupied(w,"passage")
			trace.append({"tick":tick,"out":w.facts.actors.out.location.cell.duplicate(),"in":w.facts.actors["in"].location.cell.duplicate(),"used":door.get("used",false),"adaptation":w.facts.adaptations.get(door.id,{})})
		if not w.facts.moves.has("out") and not w.facts.moves.has("in"):break
	var arrived: bool=sim.space.at(w,"out",1,[xx,yy+3]) and sim.space.at(w,"in",1,[xx+1,yy-3])
	var validation: String=w.validate(suite.content)
	var row: Dictionary={"case":"two_lanes_real_opposite_passage","ok":f.built and int(door.span)==2 and a.is_empty() and b.is_empty() and arrived and no_overlap and simultaneous and no_reservation and no_early and no_premature and bool(door.get("used",false)) and busy_seen and validation.is_empty(),"arrived":arrived,"both_bodies_in_door_same_step":simultaneous,"no_overlap":no_overlap,"no_exclusive_reservation":no_reservation,"no_early_use":no_early and no_premature,"used_after_actual_crossing":door.get("used",false),"physical_door_seen_by_remodel":busy_seen,"requests":[a,b],"trace":trace,"validation":validation}
	sim.dispose();return row
func _narrow()->Dictionary:
	var f: Dictionary=_setup(false);var sim: HospitalSimulation=f.sim;var w: WorldState=sim.world;var door: Dictionary=f.door
	if door.is_empty():sim.dispose();return {"case":"single_lane_no_passing_through_body","ok":false}
	var xx: int=int(door.cell[0]);var yy: int=int(door.cell[1])
	suite._add_actor(sim,"blocker","core:S49",[xx,yy]);suite._add_actor(sim,"walker","core:S49",[xx,yy-2])
	var reason: String=sim.space.request_move(w,"walker",1,[xx,yy+3])
	var safe: bool=true;var crossed: bool=false
	for tick: int in 80:
		suite._movement_tick(sim)
		safe=safe and not sim.space.body_rectangle(w.facts.actors.walker).intersects(sim.space.body_rectangle(w.facts.actors.blocker),false)
		crossed=crossed or float(w.facts.actors.walker.location.cell[1])>yy+1
	var row: Dictionary={"case":"single_lane_no_passing_through_body","ok":f.built and int(door.span)==1 and safe and not crossed and sim.space.at(w,"blocker",1,[xx,yy]) and w.validate(suite.content).is_empty(),"no_overlap":safe,"crossed_stationary_body":crossed,"request":reason,"walker":w.facts.actors.walker.location.duplicate(true),"movement":w.facts.moves.get("walker",{}).duplicate(true)}
	sim.dispose();return row
func _remodel()->Dictionary:
	var f: Dictionary=_setup(true);var sim: HospitalSimulation=f.sim;var w: WorldState=sim.world;var door: Dictionary=f.door
	if door.is_empty():sim.dispose();return {"case":"actual_unreserved_door_body_blocks_remodel","ok":false}
	var xx: int=int(door.cell[0]);var yy: int=int(door.cell[1])
	suite._add_actor(sim,"walker","core:S49",[xx,yy+2])
	var reason: String=sim.space.request_move(w,"walker",1,[xx,yy-3])
	var physically_inside: bool=false
	for tick: int in 50:
		suite._movement_tick(sim)
		if _touching(sim,"walker",door):physically_inside=true;break
	var unreserved: bool=not w.facts.adaptations.has(door.id)
	# Before creating any remodel order: rejection must be actual body occupancy,
	# not the later order lock or an adaptation reservation.
	var direct_busy: String=sim.services.building._busy(w,str(door.id))
	var room_busy: String=sim.services.building._busy(w,"passage")
	var prepared: CommandResult=suite._prepare(sim,["passage"],1,[35,68])
	var id: String=str(prepared.changed_ids[0]) if prepared.accepted else ""
	var plan: Dictionary=sim.services.remodel.preview(w,id) if not id.is_empty() else {}
	var row: Dictionary={"case":"actual_unreserved_door_body_blocks_remodel","ok":reason.is_empty() and physically_inside and unreserved and not direct_busy.is_empty() and not room_busy.is_empty() and prepared.accepted and not plan.get("ok",true),"physical_body_inside":physically_inside,"unreserved":unreserved,"direct_door_busy_before_remodel":direct_busy,"direct_room_busy_before_remodel":room_busy,"prepare":prepared.to_record(),"preview":plan}
	sim.dispose();return row

func _walk_widenable_door() -> Dictionary:
	var fixture: Dictionary = _setup(false)
	var sim: HospitalSimulation = fixture.sim
	var world: WorldState = sim.world
	var door: Dictionary = fixture.door
	if door.is_empty():
		sim.dispose()
		return {"case":"route_through_widenable_door","ok":false}
	var x: int = int(door.cell[0])
	var y: int = int(door.cell[1])
	var target: Array = [x,y-3]
	suite._add_actor(sim,"large_walker","core:S01",[x,y+3])
	var before: Dictionary = world.freeze()
	var path: Dictionary = sim.space.route(world,"large_walker",1,target)
	var version: String = sim.space._navigation.floor_static_version(sim.space,world,1)
	var route_readonly: bool = world.freeze()==before
	var replacement: CommandResult = suite._command(sim,"build_door",{"target_id":door.id,"definition_id":"core:DR03"})
	var next_path: Dictionary = sim.space.route(world,"large_walker",1,target)
	var same_opening: bool = path.get("ok",false) and next_path.get("ok",false) and path.path==next_path.path and version==sim.space._navigation.floor_static_version(sim.space,world,1)
	var request: String = sim.space.request_move(world,"large_walker",1,target)
	var unreserved: bool = true
	for _tick: int in 180:
		suite._movement_tick(sim)
		unreserved = unreserved and not world.facts.adaptations.has(door.id)
		if not world.facts.moves.has("large_walker"): break
	var arrived: bool = sim.space.at(world,"large_walker",1,target)
	var validation: String = world.validate(suite.content)
	var result: Dictionary = {"case":"route_through_widenable_door","ok":replacement.accepted and route_readonly and same_opening and request.is_empty() and unreserved and arrived and validation.is_empty(),
		"route_readonly":route_readonly,"replacement":replacement.to_record(),"same_opening":same_opening,
		"request":request,"unreserved":unreserved,"arrived":arrived,"validation":validation}
	sim.dispose()
	return result

func _opening_width(frame: Node3D) -> float:
	var left: MeshInstance3D = frame.get_child(0)
	var right: MeshInstance3D = frame.get_child(1)
	return (right.position.x-(right.mesh as BoxMesh).size.x*0.5)-(left.position.x+(left.mesh as BoxMesh).size.x*0.5)

func _visual_opening(species_id: String, expected_height: float) -> Dictionary:
	var fixture: Dictionary = _setup(false)
	var sim: HospitalSimulation = fixture.sim
	var door: Dictionary = fixture.door
	if door.is_empty():
		sim.dispose()
		return {"case":"visible_opening_while_crossing","species_id":species_id,"ok":false}
	var x: int = int(door.cell[0])
	var y: int = int(door.cell[1])
	suite._add_actor(sim,"walker",species_id,[x,y+3])
	var view := HospitalView.new(suite.content)
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	view.bind(sim.world)
	var frame: Node3D = view._door_frames[door.id]
	var lintel: MeshInstance3D = frame.get_child(2)
	var before_height: float = lintel.position.y-(lintel.mesh as BoxMesh).size.y*0.5
	var before_width: float = _opening_width(frame)
	var target: Array = [x,y-3]
	var request: String = sim.space.request_move(sim.world,"walker",1,target)
	view.update_facts()
	var no_early_opening: bool = is_equal_approx(_opening_width(frame),before_width)
	var maximum_height: float = before_height
	var maximum_width: float = before_width
	var widened_while_crossing: bool = false
	var unreserved: bool = true
	for _tick: int in 100:
		suite._movement_tick(sim)
		view.update_facts()
		var width: float = _opening_width(frame)
		maximum_width = maxf(maximum_width,width)
		maximum_height = maxf(maximum_height,lintel.position.y-(lintel.mesh as BoxMesh).size.y*0.5)
		var body: Rect2 = sim.space.body_rectangle(sim.world.facts.actors.walker)
		if body.position.y<y and body.end.y>y:
			widened_while_crossing = widened_while_crossing or width>before_width+0.01
		unreserved = unreserved and not sim.world.facts.adaptations.has(door.id)
		if not sim.world.facts.moves.has("walker"): break
	var restored: bool = is_equal_approx(_opening_width(frame),before_width) and is_equal_approx(lintel.position.y-(lintel.mesh as BoxMesh).size.y*0.5,before_height)
	var arrived: bool = sim.space.at(sim.world,"walker",1,target)
	var result: Dictionary = {"case":"visible_opening_while_crossing","species_id":species_id,
		"ok":request.is_empty() and arrived and unreserved and no_early_opening and widened_while_crossing and restored and is_equal_approx(before_height,2.2) and is_equal_approx(before_width,1.2) and is_equal_approx(maximum_height,expected_height) and maximum_width>before_width+0.01,
		"base_width":before_width,"peak_width":maximum_width,"peak_height":maximum_height,"no_early_opening":no_early_opening,
		"widened_while_crossing":widened_while_crossing,"restored":restored,"arrived":arrived,"unreserved":unreserved}
	view.free()
	sim.dispose()
	return result

func _edge_lane() -> Dictionary:
	var fixture: Dictionary = _setup(true,"core:DR02")
	var sim: HospitalSimulation = fixture.sim
	var door: Dictionary = fixture.door
	if door.is_empty():
		sim.dispose()
		return {"case":"edge_lane_matches_visible_opening","ok":false}
	var x: int = int(door.cell[0])
	var y: int = int(door.cell[1])
	suite._add_actor(sim,"armor","core:S62",[x,y-3])
	var actor: Dictionary=sim.world.facts.actors.armor
	var view := HospitalView.new(suite.content)
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	view.bind(sim.world)
	var frame: Node3D = view._door_frames[door.id]
	var post: MeshInstance3D = frame.get_child(0)
	var base: float = post.position.x+(post.mesh as BoxMesh).size.x*0.5
	var request: String = sim.space.request_move(sim.world,"armor",1,[x,y+3])
	var crossed: bool = false
	var fits: bool = true
	for _tick: int in 100:
		suite._movement_tick(sim)
		view.update_facts()
		var body: Rect2 = sim.space.body_rectangle(actor)
		if body.position.y<float(y) and body.end.y>float(y):
			var low: float = (body.position.x-x)*HospitalSpace.CELL_METERS
			crossed = crossed or low<base-0.001
			fits = fits and (not post.visible or post.position.x+(post.mesh as BoxMesh).size.x*0.5<=low+0.0001)
			fits = fits and not sim.world.facts.adaptations.has(door.id)
		if not sim.world.facts.moves.has("armor"): break
	var restored: bool = is_equal_approx(base,post.position.x+(post.mesh as BoxMesh).size.x*0.5)
	var arrived: bool = sim.space.at(sim.world,"armor",1,[x,y+3])
	view.free()
	sim.dispose()
	return {"case":"edge_lane_matches_visible_opening","ok":request.is_empty() and crossed and fits and restored and arrived,"crossed_nominal_post":crossed,"body_clear_of_adapted_post":fits,"base_opening_restored":restored,"arrived":arrived}
