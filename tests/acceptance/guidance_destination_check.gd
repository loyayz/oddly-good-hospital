extends "res://tests/acceptance/rooms_areas_guidance.gd"

# Operation-boundary checks. No elapsed-time measurement, movement shortcut,
# completed work, successful admission or clinical reservation is injected.
class CountingGuidance extends HospitalVisitQueues:
	var validation_calls: Array = []
	var validation_readonly: bool = true
	func _target_ids(world: WorldState, visit: Dictionary, kind: String, only_id: String = "", floor_id: int = 0) -> Array:
		var before: Dictionary=world.freeze()
		var result: Array=super._target_ids(world,visit,kind,only_id,floor_id)
		validation_readonly=validation_readonly and before==world.freeze()
		validation_calls.append({"visit_id":visit.id,"kind":kind,"target_id":only_id,"result":not result.is_empty()})
		return result

func run_cases(database: HospitalContent, selected: Array = []) -> Dictionary:
	content=database
	var methods: Dictionary={
		"GUIDE-DESTINATION-ONE-CHECK":_destination,
		"GUIDE-READY-CURRENT-CHECK":_ready,
		"GUIDE-DESTINATION-INVALID-PREPARE":_invalid.bind(false),
		"GUIDE-DESTINATION-INVALID-WRAPPER":_invalid.bind(true),
		"GUIDE-ORIGINAL-PLAN-WRAPPER":_original_plan,
		"GUIDE-COMMITTED-PREPARE-BOUNDARY":_committed
	}
	var rows: Array=[]
	for id: String in (methods.keys() if selected.is_empty() else selected):
		if not methods.has(id):return {"ok":false,"error":"unknown selector "+id}
		var row: Dictionary=methods[id].call()
		row.id=id
		rows.append(row)
	return {"ok":not rows.is_empty() and rows.all(func(row:Dictionary)->bool:return row.ok),"cases":rows,"scope":"Selected current guidance operation boundaries; no performance measurement or claim of completed travel/work."}

func _input(kind: String = "gp", ready: bool = false) -> Dictionary:
	var x: Dictionary=_base()
	x.checks.clinic=_room(x,"clinic","core:gp",[34,66]) and _facility(x,"desk","core:FUR02",[38,69],"clinic")
	_staff(x,"doctor","doctor",[55,90],"clinic")
	x.visit=_patient(x,"destination_check",[38,79] if ready else [42,90],kind)
	if kind=="plan":
		# Completed GP history, immediately before asking the original doctor
		# for a currently selectable plan; diagnosis/work are not under test.
		x.visit.diagnosis=preload("res://tests/acceptance/clinical_input.gd").diagnosed("doctor","desk")
	_arranged(x,x.visit,"desk",ready)
	var previous: HospitalVisitQueues=x.sim.services.floor_guidance
	var g: CountingGuidance=CountingGuidance.new(content,x.sim.space)
	g.clinic=x.sim.clinic
	g.waiting=x.sim.services.waiting
	x.sim.services.floor_guidance=g
	x.sim.clinic.floor_guidance=g
	x.sim.services.waiting.floor_guidance=g
	var rebound: int=0
	for index: int in x.sim._step_tasks.size():
		var task: Callable=x.sim._step_tasks[index]
		if task==previous.dispatch:
			x.sim._step_tasks[index]=g.dispatch
			rebound+=1
		elif task==previous.advance:
			x.sim._step_tasks[index]=g.advance
			rebound+=1
	x.checks.guidance_stage_owner=rebound==2 and x.sim.space.guidance_queue_provider.get_ref()==g
	g.ensure(x.world)
	x.g=g
	x.current=g.state(x.world,x.visit.id)
	x.current.floor_selected=true
	if ready:x.current.destination_cell=[38,79]
	x.ticket=x.world.facts.tickets[x.visit.ticket_id]
	x.checks.legal_input=x.world.validate(content).is_empty()
	return x

func _owned(world: WorldState) -> Dictionary:
	var result: Dictionary={}
	for field: String in ["tickets","adaptations","preparations","sessions","ward_stays","attempts","ledger","inventory","rng"]:
		result[field]=world.facts[field].duplicate(true)
	return result

func _destination() -> Dictionary:
	var x: Dictionary=_input()
	var before: Dictionary=_owned(x.world)
	var ticket_id: String=x.visit.ticket_id
	var result: bool=x.g.advance_waiting(x.world,x.visit,x.ticket)
	var arrival_checks: Array=x.g.validation_calls.duplicate(true)
	x.checks.one_current_validation=x.g.validation_calls.size()==1 and x.g.validation_calls[0].result
	x.checks.validator_has_no_business_side_effect=x.g.validation_readonly
	x.checks.keeps_target_and_ticket=x.current.target_id=="desk" and x.visit.ticket_id==ticket_id and x.current.phase in ["destination","ready"]
	x.checks.no_early_commit=_owned(x.world)==before
	x.checks.closed_query_stack=x.sim.space._route_queries.is_empty()
	var move: Dictionary=x.world.facts.moves.get(x.visit.actor_id,{})
	x.g.validation_calls.clear()
	x.world.facts.facilities.desk.intake_open=false
	x.world.touch()
	x.sim.clinic.dispatch(x.world)
	x.checks.in_flight_remains_owned_by_movement=not move.is_empty() and is_same(move,x.world.facts.moves.get(x.visit.actor_id)) and x.current.phase=="destination" and x.g.validation_calls.is_empty()
	return _finish(x,{"arrival_ready":result,"arrival_checks":arrival_checks,"in_flight_checks":x.g.validation_calls.duplicate(true)})

func _ready() -> Dictionary:
	var x: Dictionary=_input("gp",true)
	var before: Dictionary=_owned(x.world)
	var result: bool=x.g.check_clinical_destination(x.world,x.visit,x.ticket)
	x.checks.ready_still_checks_current_target=result and x.current.phase=="ready" and x.g.validation_calls.size()==1 and x.g.validation_calls[0].result
	x.checks.validator_has_no_business_side_effect=x.g.validation_readonly
	x.checks.keeps_owner_facts=_owned(x.world)==before
	return _finish(x,{"validation_calls":x.g.validation_calls.duplicate(true)})

func _invalid(wrapper: bool) -> Dictionary:
	var x: Dictionary=_input()
	var warm: bool=x.g._destination_valid(x.world,x.visit,x.ticket,x.current)
	x.g.validation_calls.clear()
	# A new legal edit boundary invalidates this destination before the
	# independent operation. No checked flag or previous answer is retained.
	x.world.facts.facilities.desk.intake_open=false
	x.world.touch()
	var before: Dictionary=_owned(x.world)
	var ticket_id: String=x.visit.ticket_id
	var result: bool=x.g._approach_destination(x.world,x.visit,x.ticket,x.current) if wrapper else x.g.advance_waiting(x.world,x.visit,x.ticket)
	x.checks.previous_answer_not_reused=warm and not result and x.g.validation_calls.size()==1 and not x.g.validation_calls[0].result
	x.checks.reset_invalid_destination=x.current.phase=="seek" and x.current.target_id=="" and x.current.target_room_id=="" and int(x.current.arrived_seq)==-1 and not x.current.has("destination_cell")
	x.checks.original_ticket_preserved=x.visit.ticket_id==ticket_id and x.world.facts.tickets.has(ticket_id)
	x.checks.no_business_commit=_owned(x.world)==before
	x.checks.validator_has_no_business_side_effect=x.g.validation_readonly
	return _finish(x,{"independent_wrapper":wrapper,"validation_calls":x.g.validation_calls.duplicate(true)})

func _original_plan() -> Dictionary:
	var x: Dictionary=_input("plan")
	var before: Dictionary=_owned(x.world)
	var result: bool=x.g.advance_waiting(x.world,x.visit,x.ticket)
	x.checks.original_room_path_still_validates=x.g.validation_calls.size()==1 and x.g.validation_calls[0].kind=="plan" and x.g.validation_calls[0].target_id=="desk" and x.g.validation_calls[0].result
	x.checks.original_destination=x.current.target_id=="desk" and x.current.target_room_id=="clinic"
	x.checks.no_clinical_commit=_owned(x.world)==before
	x.checks.validator_has_no_business_side_effect=x.g.validation_readonly
	return _finish(x,{"prepare_result":result,"validation_calls":x.g.validation_calls.duplicate(true)})

func _committed() -> Dictionary:
	var x: Dictionary=_input("gp",true)
	# The actual dispatcher must create the hold. No reservation or assignment
	# fact is filled in by the fixture to bypass the production commit.
	x.sim.clinic._dispatch_service(x.world,x.visit,x.ticket)
	var held: Dictionary=x.world.facts.adaptations.get("desk",{})
	x.checks.actual_commit=x.ticket.get("service_assigned",false) and held.get("owner_id","")==x.ticket.id and held.get("actor_id","")==x.visit.actor_id
	var before: Dictionary=_owned(x.world)
	var current: Dictionary=x.current.duplicate(true)
	x.g.validation_calls.clear()
	x.sim.clinic.dispatch(x.world)
	x.checks.existing_commit_skips_destination_checks=x.g.validation_calls.is_empty()
	x.checks.keeps_frozen_ownership=_owned(x.world)==before and x.current==current and x.world.facts.moves.has(x.visit.actor_id)
	return _finish(x,{"actual_hold":held.duplicate(true),"validation_calls":x.g.validation_calls.duplicate(true)})
