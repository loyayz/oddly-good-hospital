extends RefCounted

# Current-world spatial narrowing must retain the exact irregular room and
# destination-body contracts. Full enumeration is a test oracle only.
func run(suite) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var draft: Dictionary = suite._room("irregular_source",[35,68],[6,6])
	draft.cells = []
	for y: int in range(68,74):
		for x: int in range(35,41):
			if x<38 or y<71: draft.cells.append([x,y])
	draft.erase("origin")
	draft.erase("size")
	var built: CommandResult = suite._command(sim,"build_room",draft)
	if not built.accepted: return suite._done(sim,false,{"build":built.to_record()})
	suite._add_actor(sim,"inside","core:S49",[36,69])
	suite._add_actor(sim,"notch","core:S49",[39,72])
	suite._add_actor(sim,"target","core:S49",[49,69])
	var prepared: CommandResult = suite._prepare(sim,["irregular_source"],1,[48,68])
	if not prepared.accepted: return suite._done(sim,false,{"prepare":prepared.to_record()})
	var world: WorldState = sim.world
	var remodel: HospitalRemodel = sim.services.remodel
	var order: Dictionary = world.facts.remodels[prepared.changed_ids[0]]
	var affected: Dictionary = remodel._affected_view(world,order)
	var before: Dictionary = world.freeze()
	var checks: Dictionary = {}
	var found: Array[String] = remodel._affected_actor_ids(world,order,affected)
	checks.source_and_target_bodies_only = found==["inside","target"]
	checks.remaining_source_order = remodel._affected_actor_ids(world,order,affected,"inside")==["target"]
	checks.indexed_rooms_exact = true
	for floor_id: int in [1,2]:
		for rect: Rect2 in [Rect2(35.5,68.5,1,1),Rect2(39,72,1,1),Rect2(37.5,72,1,1),Rect2(41,69,1,1)]:
			var expected: bool = false
			for room: Dictionary in world.facts.rooms.values():
				if int(room.floor_id)==floor_id and BuildGeometry.intersects_room(rect,room): expected = true
			checks.indexed_rooms_exact = checks.indexed_rooms_exact and sim.space.room_use.intersects_any_room(world,floor_id,rect)==expected
	checks.readonly_geometry = before==world.freeze()
	var request: String = sim.space.request_move(world,"notch",1,[45,79])
	var target_rect: Rect2 = sim.space._actor_rect(world.facts.actors.notch,Vector2(45,79))
	var target_view: Dictionary = {}
	checks.existing_target_blocks_other = request.is_empty() and not remodel._movement_targets_clear(world,"inside",1,target_rect,target_view)
	checks.own_target_and_other_floor_clear = remodel._movement_targets_clear(world,"notch",1,target_rect,target_view) and remodel._movement_targets_clear(world,"inside",2,target_rect,target_view)
	var touching: Rect2 = Rect2(Vector2(target_rect.end.x,target_rect.position.y),target_rect.size)
	checks.target_edge_touch_allowed = remodel._movement_targets_clear(world,"inside",1,touching,target_view)
	remodel.dispatch(world)
	checks.affected_bodies_get_real_requests = world.facts.moves.has("inside") and world.facts.moves.has("target")
	checks.target_not_reassigned = world.facts.moves.get("notch",{}).get("target_cell",[])==[45,79]
	checks.complete_targets_disjoint = true
	var targets: Array[Rect2] = []
	for movement: Dictionary in world.facts.moves.values():
		var rect: Rect2 = sim.space._actor_rect(world.facts.actors[movement.actor_id],Vector2(float(movement.target_cell[0]),float(movement.target_cell[1])))
		for other: Rect2 in targets:
			checks.complete_targets_disjoint = checks.complete_targets_disjoint and not rect.intersects(other,false)
		targets.append(rect)
	checks.current_world_valid = world.validate(suite.content).is_empty()
	return suite._done(sim,not checks.values().has(false),{"checks":checks,"affected_ids":found,"moves":world.facts.moves.duplicate(true)})
