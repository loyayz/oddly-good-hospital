extends "res://tests/acceptance/floor_guidance.gd"

func run_current_schema(database: HospitalContent) -> Dictionary:
	_content = database
	var rows: Array = [_new_world_schema(),_unadmitted_seek_and_reset()]
	return {"ok":rows.all(func(row: Dictionary)->bool:return row.ok),"cases":rows,"scope":"Current guidance schema creation, read-only rejection and legitimate pre-admission states. Real queue ownership, service progress and exactly-once completion reuse GUIDE-DESK-SAVE-OWNERSHIP."}

func _new_world_schema() -> Dictionary:
	var world: WorldState = HospitalFactory.create(HospitalSnapshots.uuid(),"Current guidance schema",false,_content)
	var guidance: HospitalVisitQueues = HospitalVisitQueues.new(_content,HospitalSpace.new(_content))
	var absent_before_initialization: bool = not world.facts.has("floor_guidance")
	guidance.ensure(world)
	var created: Dictionary = world.freeze()
	var checks: Dictionary = {"new_world_initialization_retained":absent_before_initialization and world.facts.floor_guidance=={"visits":{},"desks":{},"releases":{},"clinic_queues":{},"next_arrival":0},"complete_current_schema_valid":HospitalVisitQueues.validate_state(world).is_empty()}
	guidance.ensure(world)
	checks.repeated_prepare_is_idempotent = created==world.freeze()
	var rejections: Array = []
	for field: String in ["releases","clinic_queues"]:
		for kind: String in ["missing","array"]:
			var invalid: WorldState = WorldState.new(created.duplicate(true))
			if kind=="missing": invalid.facts.floor_guidance.erase(field)
			else: invalid.facts.floor_guidance[field] = []
			var before: Dictionary = invalid.freeze()
			var reason: String = HospitalVisitQueues.validate_state(invalid)
			guidance.ensure(invalid)
			var rejected: bool = not reason.is_empty() and before==invalid.freeze()
			rejections.append({"field":field,"kind":kind,"rejected_without_repair":rejected,"reason":reason})
	checks.partial_current_structures_are_rejected_not_migrated = rejections.all(func(row: Dictionary)->bool:return row.rejected_without_repair)
	return {"ok":not checks.values().has(false),"case":"GUIDANCE-CURRENT-INITIALIZATION","checks":checks,"rejections":rejections}

func _unadmitted_seek_and_reset() -> Dictionary:
	var x: Dictionary = _base(true)
	var visit: Dictionary = _known_gp_visit(x,"schema_seek",[40,88])
	var ticket: Dictionary = x.world.facts.tickets[visit.ticket_id]
	# Before dispatch/movement, no nurse has actually reached this desk and
	# the patient has not received queue admission or a queue sequence.
	x.g.advance_waiting(x.world,visit,ticket)
	var row: Dictionary = x.g.state(x.world,visit.id)
	var checks: Dictionary = {"new_request_has_current_target_room_field":not row.is_empty() and row.get("target_room_id") is String,"seek_without_queue_fields_is_legal":row.get("phase","")=="seek" and not row.has("queue_seq") and not row.has("queue_desk_id") and HospitalVisitQueues.validate_state(x.world).is_empty()}
	if row.is_empty():
		_dispose(x)
		return {"ok":false,"case":"GUIDANCE-CURRENT-SEEK-RESET","checks":checks}
	x.g._change_desk(x.world,visit,row,"guide")
	checks.selected_unadmitted_desk_needs_no_queue_owner = row.phase=="seek" and not row.has("queue_seq") and not row.has("queue_desk_id") and HospitalVisitQueues.validate_state(x.world).is_empty()
	x.g._reset_destination(x.world,visit,row)
	checks.reset_clears_admission_without_new_identity = row.phase=="seek" and row.desk_id.is_empty() and row.target_room_id.is_empty() and not row.has("queue_seq") and not row.has("queue_desk_id") and row.ticket_id==visit.ticket_id and row.receipts.is_empty() and HospitalVisitQueues.validate_state(x.world).is_empty()
	var result: Dictionary = {"ok":not checks.values().has(false),"case":"GUIDANCE-CURRENT-SEEK-RESET","checks":checks,"state":row.duplicate(true)}
	_dispose(x)
	return result
