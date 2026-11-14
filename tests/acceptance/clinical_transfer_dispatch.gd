extends RefCounted

func run_case(t, suite: RefCounted) -> void:
	var c: Dictionary = suite._copy("ward_after_care")
	# Observe the production boundary: the specialist driver calls touch()
	# after every step, which invalidates all geometry.
	# This case needs an unchanged geometry interval, so run every real stage.
	c.clinical_scenario = false
	var ready: bool = await suite._until(t,c,func() -> bool:
		var stay: Dictionary = suite._stay(c)
		return not c.sim.clinic.staff_busy(c.world,str(stay.nurse_id)) and not c.world.facts.moves.has(stay.nurse_id),180)
	# The ward boundary may already leave the nurse at the next gathering
	# cell. Establish a different legal position by real walking before issuing
	# the transfer, so the tested gathering has an actual in-flight interval.
	var escort_id: String = str(suite._stay(c).nurse_id)
	var nurse: Dictionary = c.world.facts.actors[escort_id]
	var origin: Vector2 = ConvoyTrail.point(nurse.location.cell)
	var waiting_cell: Array = [origin.x,origin.y+2.0]
	var walking_reason: String = c.sim.space.request_move(c.world,escort_id,int(nurse.location.floor_id),waiting_cell)
	var repositioned: bool = ready and await suite._until(t,c,func() -> bool:
		return c.sim.space.at(c.world,escort_id,int(nurse.location.floor_id),waiting_cell) and not c.world.facts.moves.has(escort_id),180)
	var original: Dictionary = suite._stay(c)
	var attempt_id: String = str(original.attempt_id)
	var remaining: int = int(original.remaining_ticks)
	var command: CommandResult = suite._command(c,"clinical_transfer_bed",{"visit_id":c.visit_id,"bed_id":"clin_ward_1"})
	var observed: Dictionary = {"world_valid":true,"pending_seen":false,"query_readonly":true,"no_new_route_query":true,"issued_request_kept":true}
	var gathered: bool = repositioned and command.accepted and await suite._until(t,c,func() -> bool:
		var stay: Dictionary = suite._stay(c)
		if stay.get("phase","")!="transfer" or c.world.facts.moves.has(suite._visit(c).actor_id): return false
		var patient: Dictionary = c.world.facts.actors[suite._visit(c).actor_id]
		var bed: Dictionary = c.sim.space.facility_layout(c.world,stay.bed_id)
		if not c.sim.clinic._escort_gathering_pending(c.world,stay,patient,bed): return false
		observed.pending_seen = true
		observed.world_valid = c.world.validate(suite._content).is_empty()
		return true,240)
	if not gathered:
		t.check("CLIN-39",false,{"ready":ready,"nurse_walked_before_transfer":repositioned,"preparation_move_reason":walking_reason,"preparation_target":waiting_cell,"command":command.to_record(),"gathering_observed":observed,"state":suite._state(c)})
		return
	var stay: Dictionary = suite._stay(c)
	var patient: Dictionary = c.world.facts.actors[suite._visit(c).actor_id]
	var bed: Dictionary = c.sim.space.facility_layout(c.world,stay.bed_id)
	var move: Dictionary = c.world.facts.moves[stay.escort_id]
	var sequence: int = int(move.request_sequence)
	var target: Array = move.target_cell.duplicate()
	var before: Dictionary = c.world.freeze()
	var routes: int = int(c.sim.space.query_counts.routes)
	for repeat: int in 5:
		observed.pending_seen = observed.pending_seen and c.sim.clinic._escort_gathering_pending(c.world,stay,patient,bed)
	observed.query_readonly = before==c.world.freeze()
	observed.no_new_route_query = routes==int(c.sim.space.query_counts.routes)
	observed.issued_request_kept = is_same(move,c.world.facts.moves[stay.escort_id]) and int(move.request_sequence)==sequence and move.target_cell==target
	# Exercise the real dispatcher with the nurse still in the issued leg.
	# A helper-only observation cannot prove that dispatch avoids replanning.
	for repeat: int in 2:
		c.sim.clinic.dispatch(c.world)
		var retained: Dictionary = c.world.facts.moves.get(stay.escort_id,{})
		observed.no_new_route_query = observed.no_new_route_query and routes==int(c.sim.space.query_counts.routes)
		observed.issued_request_kept = observed.issued_request_kept and is_same(move,retained) and int(retained.get("request_sequence",-1))==sequence and retained.get("target_cell",[])==target
	var boundary: Dictionary = c.world.freeze()
	var dependency_checks: Dictionary = {}
	for change: String in ["geometry","reservation","patient_body","nurse_body","task","cancel","request","world"]:
		dependency_checks[change] = _invalidated(suite,c,boundary,change)
	var restored: Dictionary = _copy_boundary(suite,c,boundary)
	var no_runtime_copy: bool = restored.sim.clinic._escort_gatherings.is_empty() and restored.world.freeze()==boundary
	var first: bool = await suite._until(t,c,func() -> bool: return suite._stay(c).get("phase","")=="recovery",800)
	var second: bool = await suite._until(t,restored,func() -> bool: return suite._stay(restored).get("phase","")=="recovery",800)
	var outcomes: bool = true
	for current: Dictionary in [c,restored]:
		var final_stay: Dictionary = suite._stay(current)
		outcomes = outcomes and final_stay.get("attempt_id","")==attempt_id and final_stay.care_completed and int(final_stay.remaining_ticks)>=remaining-1 and current.world.validate(suite._content).is_empty() and not current.sim.clinic._escort_gatherings.has(final_stay.id)
	var ok: bool = first and second and no_runtime_copy and outcomes
	for passed: bool in observed.values(): ok = ok and passed
	for result: Dictionary in dependency_checks.values(): ok = ok and result.ok
	t.check("CLIN-39",ok,{"observed":observed,"nurse_walked_before_transfer":repositioned,"dependencies":dependency_checks,"cold_restore_has_no_runtime_preparation":no_runtime_copy,"actual_handoffs":[first,second],"same_attempt_and_care":outcomes})

func _copy_boundary(suite: RefCounted, context: Dictionary, facts: Dictionary) -> Dictionary:
	var copy: Dictionary = context.duplicate(true)
	copy.world = WorldState.new(facts.duplicate(true))
	copy.sim = HospitalSimulation.new(copy.world,suite._content)
	suite._simulations.append(copy.sim)
	copy.errors = []
	return copy

# These dependency checks end at invalidation. They neither copy runtime
# caches into another simulation nor use a changed body to bypass real travel.
func _invalidated(suite: RefCounted, source: Dictionary, facts: Dictionary, change: String) -> Dictionary:
	var c: Dictionary = _copy_boundary(suite,source,facts)
	c.sim.clinic.dispatch(c.world)
	var stay: Dictionary = suite._stay(c)
	var patient: Dictionary = c.world.facts.actors[suite._visit(c).actor_id]
	var nurse: Dictionary = c.world.facts.actors[stay.escort_id]
	var bed: Dictionary = c.sim.space.facility_layout(c.world,stay.bed_id)
	var initial: bool = c.sim.clinic._escort_gathering_pending(c.world,stay,patient,bed)
	match change:
		"geometry": c.world.invalidate_geometry()
		"reservation": c.sim.space.reservation_changed(c.world,stay.bed_id)
		"patient_body": patient.erase("body_binding_id")
		"nurse_body": nurse.species_id = "core:S48" if nurse.species_id!="core:S48" else "core:S49"
		"task": c.world.facts.staff[stay.escort_id].on_shift = not c.world.facts.staff[stay.escort_id].on_shift
		"cancel": c.sim.space.cancel_ground_move(c.world,stay.escort_id)
		"request": c.sim.space.request_move(c.world,stay.escort_id,int(nurse.location.floor_id),nurse.location.cell)
		"world": c.sim.clinic.ensure(WorldState.new(facts.duplicate(true)))
	var before: Dictionary = c.world.freeze()
	var expired: bool = not c.sim.clinic._escort_gathering_pending(c.world,stay,patient,bed) and not c.sim.clinic._escort_gatherings.has(stay.id)
	return {"ok":initial and expired and before==c.world.freeze(),"initial_valid_intent":initial,"expired":expired,"query_readonly":before==c.world.freeze()}
