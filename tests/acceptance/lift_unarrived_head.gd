extends RefCounted

# Spatial integration only. Fixtures declare ground bodies before the first
# movement; every queue arrival, invitation, boarding and exit runs for real.
const SELECTORS: Array = ["uninvited_loaded_head","invited_safe_entry","empty_invitation"]
const MAX_STEPS: int = 2400

func run_case(suite, selector: String, checkpoint: Dictionary = {}) -> Dictionary:
	if not selector in SELECTORS: return {"ok":false,"reason":"Unknown selected lift boundary","selector":selector}
	if selector=="uninvited_loaded_head": return preload("res://tests/acceptance/lift_loaded_checkpoint.gd").new().run_case(suite,self,selector,checkpoint)
	return _empty(suite) if selector=="empty_invitation" else _crowd(suite,selector)

func _same(left: Variant, right: Variant) -> bool:
	return var_to_bytes(left)==var_to_bytes(right)

func _entry(car: Dictionary, actor_id: String) -> Dictionary:
	for line: Array in car.get("landing_queues",{}).values():
		for entry: Dictionary in line:
			if entry.actor_id==actor_id: return entry
	return {}

func _identity(entry: Dictionary) -> Array:
	return [entry.get("actor_id",""),entry.get("leader_ids",[]),entry.get("members",[]),entry.get("floor_id",-1),entry.get("destination",-1),entry.get("direction",0),entry.get("arrived_tick",-1),entry.get("request_identity",[])]

func _facts(sim: HospitalSimulation) -> Dictionary:
	return {"tick":sim.world.sim_tick,"connector":sim.world.facts.connectors.values()[0].duplicate(true),"actors":sim.world.facts.actors.duplicate(true),"moves":sim.world.facts.moves.duplicate(true)}

func _manifest_complete(world: WorldState, car: Dictionary) -> bool:
	if car.passenger_groups.is_empty() or car.riders.is_empty(): return false
	for group: Dictionary in car.passenger_groups:
		for id: String in group.members:
			var actor: Dictionary = world.facts.actors[id]
			if actor.location.kind!="transit" or actor.location.connector_id!=car.id or actor.location.has("crossing_cell") or not id in car.riders: return false
	return true

func _uninvited(sim: HospitalSimulation, car: Dictionary) -> Dictionary:
	if car.phase!="idle" or not _manifest_complete(sim.world,car): return {}
	var line: Array = car.get("landing_queues",{}).get("%d:%d"%[int(car.floor_id),int(car.direction)],[])
	if line.is_empty(): return {}
	var head: Dictionary = line[0]
	if not head.get("entry_cells",{}).is_empty(): return {}
	var moving: bool = false
	for owner: String in head.get("leader_ids",[head.actor_id]):
		var movement: Dictionary = sim.world.facts.moves.get(owner,{})
		var actor: Dictionary = sim.world.facts.actors[owner]
		if movement.has("lift_boarding_call") or actor.location.kind!="floor": return {}
		if movement.has("local_move") or movement.has("detour"): moving=true
		if HospitalTransit.waiting(sim.world,movement): return {}
	if not moving: return {}
	if not LiftController._fits(sim.space,car,head): return {}
	return {"head":head.duplicate(true),"line_ids":line.map(func(row: Dictionary)->String:return row.actor_id)}

func _invited(sim: HospitalSimulation, car: Dictionary) -> Dictionary:
	if car.phase!="idle" or car.passenger_groups.is_empty(): return {}
	var walking: Dictionary = car.get("door_approach",{})
	for owner: String in walking.get("leader_ids",[]):
		var movement: Dictionary = sim.world.facts.moves[owner]
		var actor: Dictionary = sim.world.facts.actors[owner]
		var call: Dictionary = movement.get("lift_boarding_call",{})
		var target: Array = walking.entry_cells[owner]
		var trip: Dictionary = HospitalTransit.journey(movement)
		if actor.location.kind=="floor" and not sim.space.at(sim.world,owner,int(walking.floor_id),target) and call.get("connector_id","")==car.id and call.get("entry_cell",[])==target and trip.get("to",-1)==walking.destination:
			return {"head":walking.duplicate(true),"owner":owner,"entry_cell":target.duplicate(),"call":call.duplicate(true),"move":movement.duplicate(true),"location":actor.location.duplicate(true),"floor":int(car.floor_id)}
	return {}

func _initial(suite, crowd: bool, query_cell: Array = [58,90]) -> Dictionary:
	var sim: HospitalSimulation = suite._transit_fixture()
	var connector_id: String = suite._connection(sim)
	if connector_id.is_empty(): return {"ok":false,"sim":sim,"reason":"Formal lift construction failed"}
	var car: Dictionary = sim.world.facts.connectors[connector_id]
	var goals: Dictionary = {}
	var requests: Array = []
	var obligations: Dictionary = {}
	for index: int in (10 if crowd else 1):
		var id: String = "boundary_rider_%02d"%index
		var cell: Array = [42+2*(index%5),80+2*(index/5)]
		goals[id]=[42+2*(index%5),84+2*(index/5)]
		suite._add_actor(sim,id,"core:S49",cell,1)
	# An unrequested query body is declared before any actual transport.
	suite._add_actor(sim,"quote_only","core:S49",query_cell,1)
	for id: String in goals:
		var reason: String = sim.space.request_move(sim.world,id,2,goals[id])
		requests.append({"actor":id,"reason":reason})
		var movement: Dictionary = sim.world.facts.moves.get(id,{})
		if not movement.is_empty(): obligations[id]=[movement.target_floor,movement.target_cell.duplicate(),movement.request_sequence]
	var validation: String = sim.world.validate(suite.content)
	var ok: bool = car.get("lift_control_version",0)==1 and car.get("first_floor",0)==1 and car.get("last_floor",0)==2 and requests.all(func(row: Dictionary)->bool:return row.reason.is_empty()) and obligations.size()==goals.size() and validation.is_empty()
	return {"ok":ok,"sim":sim,"connector_id":connector_id,"goals":goals,"requests":requests,"obligations":obligations,"validation":validation}

func _complete(sim: HospitalSimulation, goals: Dictionary) -> bool:
	for id: String in goals:
		if sim.world.facts.moves.has(id) or not sim.space.at(sim.world,id,2,goals[id]): return false
	return true

func _obligations(sim: HospitalSimulation, initial: Dictionary) -> bool:
	for id: String in initial.goals:
		var movement: Dictionary = sim.world.facts.moves.get(id,{})
		if movement.is_empty():
			if not sim.space.at(sim.world,id,2,initial.goals[id]): return false
		elif [movement.target_floor,movement.target_cell,movement.request_sequence]!=initial.obligations[id]: return false
	return true

func _crowd(suite, selector: String) -> Dictionary:
	var initial: Dictionary = _initial(suite,true,[58,90])
	var sim: HospitalSimulation = initial.sim
	if not initial.ok: sim.dispose();return {"ok":false,"setup":initial.get("validation",initial.get("reason","")),"requests":initial.get("requests",[])}
	var car: Dictionary = sim.world.facts.connectors[initial.connector_id]
	var errors: Array = []
	var witness: Dictionary = {}
	var invitation_seen: bool = false
	var accepted_safety_seen: bool = false
	var all_arrived: bool = false
	var steps: int = 0
	for index: int in MAX_STEPS:
		var candidate: Dictionary = _invited(sim,car)
		if witness.is_empty() and not candidate.is_empty():
			witness={"boundary":candidate,"facts":_facts(sim)}
		var invitation: Dictionary = _invited(sim,car)
		var crossing: String = str(car.active_group) if car.phase=="boarding" else ""
		var prior_floor: int = int(car.floor_id)
		suite._movement_tick(sim)
		steps=index+1
		var validation: String = sim.world.validate(suite.content)
		if not validation.is_empty(): errors.append({"tick":sim.world.sim_tick,"validation":validation});break
		if not _obligations(sim,initial): errors.append({"tick":sim.world.sim_tick,"changed_original_move_obligation":true});break
		if not invitation.is_empty():
			invitation_seen=true
			if int(car.floor_id)!=int(invitation.floor) or car.phase in ["riding","empty_riding"]: errors.append({"tick":sim.world.sim_tick,"skipped_live_invited_entry":invitation})
		if not crossing.is_empty():
			if int(car.floor_id)!=prior_floor or not crossing in car.riders: errors.append({"tick":sim.world.sim_tick,"skipped_actual_boarding":true})
			if car.phase=="idle" and not sim.world.facts.actors[crossing].location.has("crossing_cell"): accepted_safety_seen=true
		all_arrived=_complete(sim,initial.goals)
		if not errors.is_empty() or all_arrived: break
	var checks: Dictionary = {"legal_input":initial.validation.is_empty(),"requested_boundary_actually_reached":not witness.is_empty(),"original_move_obligations_preserved":_obligations(sim,initial),"current_validation":errors.is_empty()}
	checks.live_invitation_not_bypassed=invitation_seen
	checks.accepted_boarding_phase_actually_completed=accepted_safety_seen
	checks.all_original_riders_really_arrived=all_arrived
	var result: Dictionary = {"ok":not checks.values().has(false),"selector":selector,"checks":checks,"errors":errors,"steps":steps,"requests":initial.requests,"witness":witness,"final":_facts(sim),"scope":"Actual current-lift physical integration from declared ground input; no boarding/local path/queue entry/cabin state is fabricated; no timing or full-clinical claim"}
	if witness.is_empty(): result.failure_kind="precondition_not_reached"
	sim.dispose()
	return result

func _empty(suite) -> Dictionary:
	var initial: Dictionary = _initial(suite,false)
	var sim: HospitalSimulation = initial.sim
	if not initial.ok: sim.dispose();return {"ok":false,"setup":initial.get("validation",initial.get("reason",""))}
	var car: Dictionary = sim.world.facts.connectors[initial.connector_id]
	var invited: bool = false
	var boarded: bool = false
	var arrived: bool = false
	var errors: Array = []
	var witness: Dictionary = {}
	var steps: int = 0
	for index: int in MAX_STEPS:
		suite._movement_tick(sim)
		steps=index+1
		var validation: String = sim.world.validate(suite.content)
		if not validation.is_empty(): errors.append(validation);break
		var movement: Dictionary = sim.world.facts.moves.get("boundary_rider_00",{})
		if movement.has("lift_boarding_call"):
			invited=true
			if witness.is_empty(): witness=_facts(sim)
		boarded=boarded or sim.world.facts.actors.boundary_rider_00.location.kind=="transit"
		if car.phase=="empty_riding" and int(car.get("to",0))==2 and not boarded: errors.append("Empty car left its only actual waiting group without invitation/boarding")
		arrived=_complete(sim,initial.goals)
		if not errors.is_empty() or arrived: break
	var checks: Dictionary = {"legal_input":initial.validation.is_empty(),"real_invitation":invited,"real_boarding":boarded,"actual_arrival":arrived,"original_obligation":_obligations(sim,initial),"current_validation":errors.is_empty()}
	var result: Dictionary = {"ok":not checks.values().has(false),"selector":"empty_invitation","checks":checks,"errors":errors,"steps":steps,"witness":witness,"final":_facts(sim)}
	sim.dispose()
	return result
