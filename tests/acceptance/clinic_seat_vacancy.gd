extends "res://tests/acceptance/floor_guidance.gd"

func run_cases(database: HospitalContent, selected: Array = []) -> Dictionary:
	_content = database
	var modes: Dictionary = {"GUIDE-SEAT-VACANCY":_vacated_chair}
	var rows: Array = []
	for id: String in (modes.keys() if selected.is_empty() else selected):
		if not modes.has(id): return {"ok":false,"error":"unknown selector "+id}
		var row: Dictionary = modes[id].call()
		row["case"] = id
		rows.append(row)
	return {"ok":rows.all(func(row: Dictionary)->bool:return row.get("ok",false)),"cases":rows}

func _vacated_chair() -> Dictionary:
	var x: Dictionary = _base(true)
	var chair_id: String = "clinic_chair"
	_facility(x,chair_id,"core:FUR09",[41,80])
	var holder: Dictionary = _known_gp_visit(x,"holder",[40,88])
	for tick: int in 600:
		step(x,holder)
		if HospitalWaitingLife.is_seated(x.world,holder.id): break
	if not HospitalWaitingLife.is_seated(x.world,holder.id):
		_dispose(x)
		return {"ok":false,"error":"第一位候诊患者未实际入座"}
	var first: Dictionary = _known_gp_visit(x,"first",[40,88])
	var second: Dictionary = _known_gp_visit(x,"second",[43,90])
	var patients: Array = [first,second]
	x.world.touch()
	var stood: bool = false
	for tick: int in 600:
		step(x,first,second)
		if HospitalWaitingLife.is_seated(x.world,holder.id) and patients.all(func(patient: Dictionary)->bool:
				return x.g.state(x.world,patient.id).get("phase","")=="ready" and x.world.facts.waiting_life.seats.get(patient.id,{}).get("phase","")=="local_wait" and not x.world.facts.moves.has(patient.actor_id)):
			stood = true
			break
	var locations: Dictionary = {}
	for patient: Dictionary in patients: locations[patient.id] = x.world.facts.actors[patient.actor_id].location.duplicate(true)
	var still_waiting: bool = stood
	for tick: int in 101:
		step(x,first,second)
		still_waiting = still_waiting and HospitalWaitingLife.is_seated(x.world,holder.id) and patients.all(func(patient: Dictionary)->bool:
				return x.world.facts.actors[patient.actor_id].location==locations[patient.id] and not x.world.facts.moves.has(patient.actor_id))
	if not still_waiting:
		_dispose(x)
		return {"ok":false,"stood_while_occupied":stood,"stayed_during_old_scans":still_waiting}
	var stream: Dictionary = x.world.facts.rng.community_activity
	var random := RandomNumberGenerator.new()
	random.seed = str(stream.seed_decimal).to_int()
	random.state = str(stream.state_decimal).to_int()
	var expected: Dictionary = patients[random.randi_range(0,patients.size()-1)]
	var expected_state: String = str(random.state)
	var before_draw: String = str(stream.state_decimal)
	var vacancy: Dictionary = {"seen":false,"deferred":false}
	x.space.facility_vacated.connect(func(world: WorldState, id: String) -> void:
		if id!=chair_id or vacancy.seen: return
		vacancy.seen = true
		vacancy.deferred = not world.facts.adaptations.has(id) and str(stream.state_decimal)==before_draw and patients.all(func(patient: Dictionary)->bool:
			return not world.facts.moves.has(patient.actor_id)))
	x.c.dispatch(x.world)
	var holder_called: bool = x.world.facts.tickets[holder.ticket_id].called_tick==x.world.sim_tick and x.world.facts.moves.has(holder.actor_id)
	var held_after_standing: bool = x.world.facts.adaptations.has(chair_id)
	var invitations: Dictionary = {}
	var arrived: bool = false
	var walked: bool = false
	var safe_handoff: bool = true
	for tick: int in 240:
		step(x,first,second)
		var owner: String = x.world.facts.adaptations.get(chair_id,{}).get("actor_id","")
		for patient: Dictionary in patients:
			var intent: Dictionary = x.world.facts.waiting_life.seats[patient.id]
			if intent.facility_id!=chair_id: continue
			invitations[patient.id] = true
			var move: Dictionary = x.world.facts.moves.get(patient.actor_id,{})
			walked = walked or (patient.id==expected.id and move.get("waiting_seat_id","")==intent.id)
			safe_handoff = safe_handoff and owner!=holder.actor_id and (owner.is_empty() or HospitalWaitingLife.is_seated(x.world,patient.id))
		arrived = HospitalWaitingLife.is_seated(x.world,expected.id) and x.space.at(x.world,expected.actor_id,1,x.space.facility_layout(x.world,chair_id).patient_cell)
		if arrived: break
	var other: Dictionary = second if expected.id==first.id else first
	var same_standing: bool = x.world.facts.actors[other.actor_id].location==locations[other.id] and not x.world.facts.moves.has(other.actor_id)
	var ticket: String = expected.ticket_id
	var called: bool = arrived and x.l.call_patient(x.world,expected.id) and expected.ticket_id==ticket and x.world.facts.tickets[ticket].called_tick==x.world.sim_tick and not HospitalWaitingLife.is_seated(x.world,expected.id)
	var validation: String = x.world.validate(_content)
	var checks: Dictionary = {"stayed_during_old_scans":still_waiting,"first_patient_called":holder_called,"held_when_called_patient_stood":held_after_standing,"vacancy_does_not_dispatch":vacancy.seen and vacancy.deferred,"one_random_invitation":invitations.keys()==[expected.id] and stream.state_decimal==expected_state,"no_claim_before_real_arrival":safe_handoff,"sit_after_real_walk":walked and arrived,"other_patient_stays":same_standing,"called_patient_left_chair":called,"world_valid":validation.is_empty()}
	_dispose(x)
	return {"ok":not false in checks.values(),"checks":checks,"invited":invitations.keys(),"expected":expected.id,"validation":validation}

func step(x: Dictionary, visit: Dictionary, second: Dictionary = {}) -> void:
	# Guide and optional seat dispatch run around exactly one movement step.
	x.g.dispatch(x.world)
	x.l.dispatch(x.world)
	for patient: Dictionary in ([visit] if second.is_empty() else [visit,second]):
		var ticket: Dictionary = x.world.facts.tickets[patient.ticket_id]
		if x.g.waiting_handoff_due(x.world,patient,ticket,x.world.facts.floor_guidance.visits,x.world.facts.waiting_life.needs): x.g.advance_waiting(x.world,patient,ticket)
	x.space.advance(x.world)
	x.g.advance(x.world)
	x.l.advance(x.world)
	x.world.facts.sim_tick += 1
	x.world.touch(false)
