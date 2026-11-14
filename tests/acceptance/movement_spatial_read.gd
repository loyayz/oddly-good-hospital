extends RefCounted

class ObservedSpace extends HospitalSpace:
	var reads: int = 0
	func _reservation_regions(world: WorldState, floor_id: int, rect: Rect2) -> Array:
		reads+=1
		return super._reservation_regions(world,floor_id,rect)

func run(suite: RefCounted) -> Dictionary:
	var checks: Dictionary={}
	var sim: HospitalSimulation=suite._fixture()
	suite._add_actor(sim,"spatial_walker","core:S49",[40,85])
	var space: ObservedSpace=ObservedSpace.new(suite.content)
	var world: WorldState=sim.world
	var actor: Dictionary=world.facts.actors.spatial_walker
	var requested: String=space.request_move(world,actor.id,1,[44,85])
	# Prepare the actual route, then measure one ordinary real step.
	space.advance(world,world.present_actor_count())
	world.facts.sim_tick+=1;world.touch();space.finish_boundary(world)
	space.reads=0
	var before: Array=actor.location.cell.duplicate()
	space.advance(world,world.present_actor_count())
	checks.no_reservation_read=requested.is_empty() and space.reads==0 and actor.location.cell!=before
	# A proposed heading computes its real body without changing actor facts.
	var original: Dictionary=actor.duplicate(true)
	for heading: float in [0.0,PI*0.5,0.37]:
		var expected_actor: Dictionary=actor.duplicate(true)
		expected_actor.facing=heading
		var expected: Rect2=sim.space._actor_rect(expected_actor,Vector2(42.125,85.25))
		checks["heading_"+str(heading)]=space._actor_rect(actor,Vector2(42.125,85.25),heading)==expected and actor==original
	var ordinary_reads: int=space.reads
	HospitalFactory._add_facility(world,{"id":"claimed_machine","definition_id":"core:M37","anchor":[44,76],"size":suite.content.facility_definition("core:M37").footprint.duplicate(),"room_id":null},suite.content)
	var machine: Dictionary = world.facts.facilities.claimed_machine
	world.put("actors","service_owner",suite._actor("service_owner","core:S49",machine.repair_cell.duplicate()))
	var claimed: String = space.reserve_facility(world,machine.id,"service_owner","service_owner")
	var post: Array = space.facility_layout(world,machine.id).patient_cell.duplicate()
	var legal: bool = world.validate(suite.content).is_empty()
	var walking: String = space.request_move(world,actor.id,1,post)
	for _step: int in 140:
		space.advance(world,world.present_actor_count())
		world.facts.sim_tick+=1;world.touch(false);space.finish_boundary(world)
		if space.at(world,actor.id,1,post): break
	checks.reached_empty_claimed_post = claimed.is_empty() and legal and walking.is_empty() and space.at(world,actor.id,1,post)
	checks.only_service_owner_can_use_it = world.facts.adaptations.has(machine.id) and not space.facility_reservation_reason(world,machine.id,actor.id).is_empty()
	sim.dispose()

	return {"ok":checks.values().all(func(ok: bool)->bool:return ok),"details":{"checks":checks,"reservation_reads_during_step":ordinary_reads,"claim_error":claimed,"move_error":walking,"legal_input":legal}}
