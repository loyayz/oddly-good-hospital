extends SceneTree

const SpaceCases = preload("res://tests/acceptance/space.gd")
var suite = SpaceCases.new()

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	suite.content = HospitalContent.new()
	var started: int = Time.get_ticks_usec()
	var rows: Array = []
	var sim: HospitalSimulation = suite._fixture()
	suite._history_height(sim,2)
	suite._add_actor(sim,"leader","core:S49",[44,80])
	suite._add_actor(sim,"follower","core:S49",[42,80])
	suite._add_actor(sim,"owner","core:S49",[52,86])
	HospitalFactory._add_room(sim.world,{"id":"fixture_room","type":"core:gp","anchor":[48,84],"size":[6,6],"door":{"definition_id":"core:DR04","offset":1}},suite.content)
	HospitalFactory._add_facility(sim.world,{"id":"reserved_fixture","definition_id":"core:FUR05","anchor":[49,85],"room_id":"fixture_room","size":suite.content.facility_definition("core:FUR05").footprint},suite.content)
	var request: String = sim.space.request_group_move(sim.world,"leader",["leader","follower"],1,[48,80])
	var input: Dictionary = sim.world.freeze()
	var initial_error: String = WorldState.new(input.duplicate(true)).validate(suite.content)
	var all_ok: bool = request.is_empty() and initial_error.is_empty()
	for probe: String in ["unchanged","outsider_gap","outsider_other_floor","outsider_outside_trail","blocked_gap","facility_gap","foreign_reservation","member_reservation","crossing_convoy","wall_gap","height_only"]:
		var world: WorldState = WorldState.new(input.duplicate(true))
		var geometry: HospitalSpace = HospitalSpace.new(suite.content)
		var expected_valid: bool = probe in ["unchanged","outsider_other_floor","outsider_outside_trail","member_reservation","height_only"]
		var actual_member_overlap: bool = false
		match probe:
			"outsider_gap", "outsider_other_floor", "outsider_outside_trail":
				world.facts.actors["outsider"] = suite._actor("outsider","core:S49",[43,81] if probe=="outsider_outside_trail" else [43,80],2 if probe=="outsider_other_floor" else 1)
				for id: String in ["leader","follower"]:
					actual_member_overlap = actual_member_overlap or geometry.body_rectangle(world.facts.actors[id]).intersects(geometry.body_rectangle(world.facts.actors.outsider),false)
			"blocked_gap": world.facts.floors.overrides["1"].blocked.append([43,80])
			"facility_gap": world.facts.facilities.reserved_fixture.cell=[43,80]
			"foreign_reservation", "member_reservation":
				var reservation: Dictionary=world.facts.facilities.reserved_fixture.duplicate(true)
				var owner: String="follower" if probe=="member_reservation" else "owner"
				reservation.merge({"kind":"facility","facility_id":"reserved_fixture","owner_id":owner,"actor_id":owner,"staff_ids":[],"regions":[[43,80,1,1]]},true)
				world.facts.adaptations["reserved_fixture"]=reservation
			"crossing_convoy":
				world.facts.actors["cross_head"]=suite._actor("cross_head","core:S49",[43,81])
				world.facts.actors["cross_tail"]=suite._actor("cross_tail","core:S49",[43,79])
				var created: Dictionary=ConvoyTrail.create(geometry,world,"cross_head",["cross_head","cross_tail"])
				var crossing: Dictionary=world.facts.moves.leader.duplicate(true)
				crossing.actor_id="cross_head"
				crossing.members=["cross_head","cross_tail"]
				crossing.convoy=created.convoy
				crossing.erase("request_sequence")
				crossing.route_pending=false
				world.facts.moves["cross_head"]=crossing
			"wall_gap":
				HospitalFactory._add_room(world,{"id":"restore_wall","type":"core:gp","anchor":[43,79],"size":[4,4],"door":{"definition_id":"core:DR04","offset":1}},suite.content)
			"height_only": world.facts.actors.follower.species_id = "core:S55"
		var before: Dictionary=world.freeze()
		var error: String=world.validate(suite.content)
		var ok: bool=error.is_empty()==expected_valid and before==world.freeze()
		if not expected_valid: ok=ok and error.begins_with("保存队列尾迹")
		if probe=="outsider_gap": ok=ok and not actual_member_overlap and error.begins_with("保存队列尾迹")
		rows.append({"case":probe,"ok":ok,"expected_valid":expected_valid,"validation":error,"actual_member_overlap":actual_member_overlap,"readonly":before==world.freeze()})
		all_ok=all_ok and ok
	sim.dispose()
	var result: Dictionary={"ok":all_ok,"initial_request":request,"initial_validation":initial_error,"rows":rows,"elapsed_us":Time.get_ticks_usec()-started,"scope":"Saved ground convoy invariant, including protected trail gaps. No malformed state is advanced as a valid game."}
	var args: PackedStringArray=OS.get_cmdline_user_args()
	if not args.is_empty(): FileAccess.open(args[0],FileAccess.WRITE).store_string(JSON.stringify(result,"  "))
	print(JSON.stringify(result))
	quit(0 if all_ok else 1)
