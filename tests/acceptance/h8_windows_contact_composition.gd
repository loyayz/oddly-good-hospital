extends RefCounted
func run(content: HospitalContent) -> Dictionary:
	var suite: RefCounted=load("res://tests/acceptance/space.gd").new();suite.content=content
	var sim: HospitalSimulation=suite._fixture()
	suite._add_actor(sim,"walker","core:S49",[35,70]);suite._add_actor(sim,"owner","core:S49",[50,85])
	HospitalFactory._add_facility(sim.world,{"id":"composition_facility","definition_id":"core:M37","anchor":[44,76],"size":content.facility_definition("core:M37").footprint.duplicate(),"room_id":null},content)
	var reason: String=sim.space.reserve_facility(sim.world,"composition_facility","owner","owner")
	if not reason.is_empty():sim.dispose();return {"passed":false,"reason":reason}
	var raw: Array=sim.world.facts.adaptations.composition_facility.regions[0]
	var box: Rect2=Rect2(float(raw[0]),float(raw[1]),float(raw[2]),float(raw[3]))
	sim.space._ensure_actor_index(sim.world);sim.space._actor_index.clear()
	# Explicit collision-kernel inputs, not fabricated completed travel.
	sim.space._actor_index.update("alpha",1,box);sim.space._actor_index.update("beta",1,box)
	var sweep: BodyIndex.Record=BodyIndex.Record.new();sweep.sweep_from=box;sweep.sweep_to=box
	var sweeps: Array[BodyIndex.Record]=[sweep]
	var queries: Dictionary={"regions":{}}
	var first: HospitalMovement.MotionResult=HospitalMovement.MotionResult.new();first.first_contact_only=true
	var full: HospitalMovement.MotionResult=HospitalMovement.MotionResult.new()
	var uncached: HospitalMovement.MotionResult=HospitalMovement.MotionResult.new()
	var before: Dictionary=sim.world.freeze()
	sim.space.movement._movement_contacts(sim.world,"walker",1,box,sweeps,["walker"],first,queries)
	sim.space.movement._movement_contacts(sim.world,"walker",1,box,sweeps,["walker"],full,queries)
	sim.space.movement._movement_contacts(sim.world,"walker",1,box,sweeps,["walker"],uncached)
	var checks: Dictionary={"first_true_witness":first.blocked and first.blocker_actor_ids==["alpha"],"cache_not_truncated":full.blocker_actor_ids==["alpha","beta"],"full_same_uncached":full.blocked==uncached.blocked and full.blocker_actor_ids==uncached.blocker_actor_ids,"mode_default_and_owner":not full.first_contact_only and HospitalMovement.ReturnContactScratch.new().result.first_contact_only,"readonly":before==sim.world.freeze()}
	var ok: bool=true
	for value: bool in checks.values():ok=ok and value
	sim.dispose();return {"passed":ok,"checks":checks}
