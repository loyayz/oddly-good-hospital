extends RefCounted

const CheckpointIdentity = preload("res://tests/acceptance/checkpoint_identity.gd")
const AmenityInput = preload("res://tests/acceptance/amenity_input.gd")

var _cache: RefCounted
var _recorder: Object

# Fixed observations isolate the published seat-scoring example. Geometry,
# body fit, paths, reservations, personalities and selection remain production code.
class SeatObservations extends RefCounted:
	var cells: Dictionary = {}
	var fallback: Dictionary = {"value":50.0,"noise":0.0,"clean":true,"water":false}
	func begin_query(_world: WorldState) -> void:
		pass
	func end_query() -> void:
		pass
	func sample_at(_world: WorldState, _floor: int, cell: Array, _actor: String = "") -> Dictionary:
		return cells.get("%d:%d" % [roundi(cell[0]),roundi(cell[1])],fallback).duplicate(true)

var _content: HospitalContent
var _next: int = 0

func _checkpoint_dependencies(key: String) -> Dictionary:
	if not key.begins_with("training_") or not key.trim_prefix("training_").is_valid_int(): return {"error":"Unknown training boundary: "+key}
	return CheckpointIdentity.describe("res://tests/acceptance/staff_fixtures.gd",{key:{"methods":["_training_checkpoint"],"ticks":int(key.trim_prefix("training_"))}},key)

func _fixture(roles: Dictionary = {}) -> Dictionary:
	_next += 1
	var world: WorldState = HospitalFactory.create(HospitalSnapshots.uuid(),"员工专项%d" % _next,false,_content)
	var index: int = 0
	for id: String in roles:
		HospitalFactory._add_staff(world,id,id,str(roles[id]),[36+index*3,92],_content)
		index += 1
	return _bind(world)

func _bind(world: WorldState) -> Dictionary:
	var space: HospitalSpace = HospitalSpace.new(_content)
	var x: Dictionary = {"world":world,"space":space,
		"d":HospitalClinicalDevelopment.new(_content,space),"s":HospitalShiftScheduler.new(_content,space),
		"w":HospitalStaffWellbeing.new(_content,space),"l":HospitalWaitingLife.new(_content,space),
		"r":RecruitmentService.new(_content,space),"c":HospitalClinic.new(_content,space),
		"f":FinanceService.new(_content,space),"e":HospitalEnvironment.new(_content,space),
		"p":HospitalExperience.new(_content),"m":HospitalMaintenance.new(_content,space),
		"a":HospitalArrivalService.new(_content,space)}
	for key: String in ["r","d","s","w","l","c","f","e","p","m","a"]:
		x[key].ensure(world)
	x.c.recruitment = x.r
	x.l.environment = x.e
	x.p.environment = x.e
	x.p.waiting_life = x.l
	return x

func _restore(x: Dictionary) -> Dictionary:
	return _bind(WorldState.new(x.world.freeze()))

func _room(x: Dictionary, kind: String = "core:rest") -> String:
	var id: String = "support_room"
	HospitalFactory._add_room(x.world,{"id":id,"type":kind,"anchor":[34,66],"size":[26,24],
		"door":{"definition_id":"core:DR06","offset":12}},_content)
	return id

func _facility(x: Dictionary, id: String, definition_id: String, cell: Array, room_id: String = "") -> void:
	var definition: Dictionary = _content.facility_definition(definition_id)
	HospitalFactory._add_facility(x.world,{"id":id,"definition_id":definition_id,"anchor":cell,
		"size":definition.get("footprint",[1,1]),"room_id":room_id if not room_id.is_empty() else null},_content)

func _position(x: Dictionary, id: String, cell: Array) -> void:
	x.world.facts.actors[id].location = {"kind":"floor","floor_id":1,"cell":cell.duplicate(),"height_m":0.0}
	x.space.sync_actor(x.world,id)

func _add_lift_fixture(world: WorldState, failed: bool = false) -> void:
	var lift: Dictionary = {"id":"lift","definition_id":"core:VC03","first_floor":1,"last_floor":2,
		"cell":[54,81],"footprint":[7,7],"rotation":0,"anchor":[54,88],"repair_cell":[61,88],
		"floor_id":1,"phase":"idle","riders":[],"remaining_ticks":0,"condition":100.0,
		"failed":failed,"pending_failure":false,"use_receipts":{},"paid_cost":3200,"used":false}
	LiftController.initialize(lift)
	world.put("connectors","lift",lift)

func _cash(x: Dictionary, amount: int) -> void:
	x.world.facts.ledger.opening_balance += amount-HospitalLedger.balance(x.world)

func _near(a: float, b: float, epsilon: float = 0.00001) -> bool:
	return absf(a-b)<=epsilon

func _training_fixture() -> Dictionary:
	var x: Dictionary = _fixture({"doctor":"doctor","nurse":"nurse"})
	var room: String = _room(x,"core:research")
	_facility(x,"desk","core:FUR05",[43,74],room)
	x.world.facts.research = ["core:R11","core:R34"]
	for id: String in ["doctor","nurse"]:
		x.world.facts.staff[id].scheduled_kind = "training"
		x.world.facts.staff[id].on_shift = true
	_position(x,"doctor",x.space.facility_layout(x.world,"desk").operator_cells[0])
	_position(x,"nurse",[50,80])
	return x

func _enroll(x: Dictionary, id: String = "doctor", track: String = "treatment", mentor: String = "") -> Dictionary:
	var result: CommandResult = x.d.execute(x.world,"train_staff",{"staff_id":id,"track":track,"mentor_id":mentor,"desk_id":"desk"})
	if not result.accepted:
		return {}
	return x.world.facts.training_jobs[x.world.facts.staff[id].training_job_id]

func _training_checkpoint(ticks: int) -> Dictionary:
	var started: int = Time.get_ticks_msec()
	var key: String = "training_"+str(ticks)
	var state: Dictionary = _cache.read(key)
	if state.is_empty():
		var input: Dictionary = _training_fixture()
		_enroll(input)
		input.d.dispatch(input.world)
		_training_ticks(input,ticks)
		state = {"facts":input.world.freeze()}
		if not _cache.publish(key,state): push_error("Cannot publish legal training checkpoint: "+key)
	var copy: Dictionary = _bind(WorldState.new(state.facts.duplicate(true)))
	_recorder.preparation_elapsed(started)
	return copy

func _training_ticks(x: Dictionary, ticks: int) -> void:
	for _tick: int in ticks:
		x.world.facts.sim_tick += 1
		x.d.advance(x.world)
		x.d.settle(x.world)

func _life_ticks(x: Dictionary, ticks: int, move: bool = false) -> void:
	for _tick: int in ticks:
		x.world.facts.sim_tick += 1
		var previous: Dictionary = {}
		if move:
			for id: String in x.world.ids("staff"):
				previous[id] = x.world.facts.actors[id].location.duplicate(true)
			x.space.advance(x.world)
		x.w.advance(x.world,{},previous)

func _reach_life_phase(x: Dictionary, id: String, phase: String, maximum_ticks: int = 600) -> bool:
	for _tick: int in maximum_ticks:
		if x.world.facts.staff[id].life_task.phase==phase:
			return true
		x.w.dispatch(x.world)
		if x.world.facts.staff[id].life_task.phase==phase:
			return true
		_life_ticks(x,1,true)
	return x.world.facts.staff[id].life_task.phase==phase

func _visit(x: Dictionary, id: String = "visit", cell: Array = [38,76], personality: String = "core:PP01") -> Dictionary:
	var binding: Dictionary = {}
	for candidate: Dictionary in _content.catalog.treatment_bindings:
		if candidate.species_id=="core:S49":
			binding = candidate
			break
	var actor_id: String = "patient_"+id
	x.world.facts.actors[actor_id] = {"id":actor_id,"name":"候诊患者","species_id":binding.species_id,"body_binding_id":binding.id,
		"location":{"kind":"floor","floor_id":1,"cell":cell.duplicate(),"height_m":0.0},"facing":0.0,"posture":"standing"}
	var visit: Dictionary = {"id":id,"actor_id":actor_id,"disease_id":binding.disease_id,"binding_id":binding.id,
		"requested_plan_id":"core:P_"+str(binding.disease_id).get_slice(":",1)+"_COMMON","expression":"clear","personality_id":personality,"anger":50.0,
		"phase":"arrival","diagnosis":{},"attempt_ids":[],"plan_decision":{},"complex":false,"final_result":"",
		"waiting_reason":"","ticket_id":"","doctor_fee_quote":-1,"arrived_tick":0,
		"last_progress_tick":0,"last_service_tick":0,"arrival_key":"arrival_"+id}
	x.world.facts.visits[id] = visit
	x.c._queue(x.world,visit,"gp")
	var ticket: Dictionary = x.world.facts.tickets[visit.ticket_id]
	ticket.waited_ticks = 900
	ticket.pause_reasons = {}
	ticket.service_assigned = false
	ticket.called_tick = -1
	x.l.ensure(x.world)
	x.p.ensure(x.world)
	return visit

func _seat_checkpoint(x: Dictionary, visit: Dictionary, facility_id: String) -> bool:
	var reason: String = x.space.reserve_facility(x.world,facility_id,visit.actor_id,visit.actor_id)
	if not reason.is_empty():
		return false
	var layout: Dictionary = x.space.facility_layout(x.world,facility_id)
	_position(x,visit.actor_id,layout.patient_cell)
	x.world.facts.actors[visit.actor_id].posture = "seated"
	x.world.facts.actors[visit.actor_id].support_facility_id = facility_id
	x.world.facts.waiting_life.seats[visit.id] = {"facility_id":facility_id,"actor_id":visit.actor_id,"ticket_id":visit.ticket_id,
		"phase":"seated","continuous_ticks":0,"id":"seat_"+visit.id,"public_purpose":"seat","mode":"manual","manual_facility_id":facility_id,"area":x.space.public_areas.for_facility(x.world,facility_id),"arrived_tick":x.world.sim_tick,"started_tick":x.world.sim_tick,"area_travel_ticks":0}
	x.space.sync_actor(x.world,visit.actor_id)
	return true

func _hire_payload(card: Dictionary, filter: Dictionary) -> Dictionary:
	return {"standard_key":card.standard_key,"ordinal":card.ordinal,"quote_hash":card.quote_hash,"filter":filter.duplicate(true)}

func _schedule(kinds: Array) -> Array:
	var result: Array = []
	for kind: String in kinds:
		result.append({"kind":kind,"pools":[],"locked":false})
	return result

func _sleep_fixture(role: String) -> Dictionary:
	var x: Dictionary = _fixture({"sleeper":role})
	var room: String = _room(x,"core:dormitory")
	_facility(x,"bed","core:SE04",[43,75],room)
	_position(x,"sleeper",x.space.facility_layout(x.world,"bed").patient_cell)
	var staff: Dictionary = x.world.facts.staff.sleeper
	staff.awake_ticks = 13500
	staff.energy = 50.0
	staff.stress_milli = 50000
	staff.fatigue = 10.0 if role=="doctor" else 0.0
	x.w.dispatch(x.world)
	x.w.dispatch(x.world)
	return x
