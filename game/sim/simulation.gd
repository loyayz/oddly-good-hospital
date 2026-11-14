class_name HospitalSimulation
extends RefCounted

const PHASES: Array[String] = ["commands","boundaries","arrivals","dispatch","movement","work","needs","interactions","settlement","snapshot"]
const STEP_SLICE_USEC: int = 8000

var world: WorldState
var content: HospitalContent
var space: HospitalSpace
var clinic: HospitalClinic
var services: Dictionary = {}
var _business_handlers: Dictionary = {}
var _commands: Array[GameCommand] = []
var _rejected: Dictionary = {}
var _command_events: Array[SimEvent] = []
var _command_boundary: Array[GameCommand] = []
var _step_context: Dictionary = {}
var _step_tasks: Array[Callable] = []
var _save_boundary: bool = false
var _save_commands: Array[GameCommand] = []

func _init(state: WorldState, database: HospitalContent) -> void:
	world = state
	content = database
	space = HospitalSpace.new(database)
	clinic = HospitalClinic.new(database,space)
	services.building = BuildService.new(database,space)
	for kind: String in BuildService.KINDS:
		_business_handlers[kind] = services.building
	for kind: String in ["clinical_arrive","clinical_refer","clinical_select_plan","clinical_confirm_plan","clinical_auto_plan","clinical_transfer_bed","clinical_ward_refer","clinical_visit_consent"]:
		_business_handlers[kind] = clinic
	_register_service("development",HospitalClinicalDevelopment.new(database,space),["train_staff","promote_staff","cancel_training","set_growth_direction"])
	_register_service("scheduler",HospitalShiftScheduler.new(database,space),["apply_schedule","set_schedule_lock","plan_leave","cancel_leave"])
	_register_service("wellbeing",HospitalStaffWellbeing.new(database,space),["staff_recreation","set_staff_recreation","interrupt_staff_rest","staff_pressure_event","staff_dismiss"])
	_register_service("floor_guidance",HospitalVisitQueues.new(database,space),[])
	_register_service("waiting",HospitalWaitingLife.new(database,space),["waiting_select_seat","waiting_release_seat"])
	_register_service("supplies",HospitalSupplies.new(database,space),["supply_auto","supply_purchase","supply_aid"])
	_register_service("environment",HospitalEnvironment.new(database,space),["renovation_order","renovation_pause","renovation_resume","renovation_cancel","cleanup_pin","assign_cleaning_floor"])
	_register_service("maintenance",HospitalMaintenance.new(database,space),["maintenance_policy","maintenance_order","maintenance_pin","maintenance_pause","maintenance_resume","maintenance_cancel","machine_upgrade","upgrade_pause","upgrade_resume","upgrade_cancel","upgrade_abandon"])
	_register_service("experience",HospitalExperience.new(database),[])
	_register_service("finance",FinanceService.new(database,space),["finance_note","finance_rescue","finance_return_rescue"])
	_register_service("recruitment",RecruitmentService.new(database,space),["recruitment_search","recruitment_cancel_search","recruitment_hire","recruitment_bookmark","recruitment_dismiss"])
	_register_service("arrivals",HospitalArrivalService.new(database,space),["arrivals_intake","arrivals_preset","arrivals_scale","arrivals_weight","resident_remember","resident_forget","tutorial_skip_request","tutorial_set_enabled"])
	_register_service("research",HospitalResearch.new(database,space),["research_request_mail","research_todo_add","research_todo_remove","research_todo_move","research_start","research_pause","research_resume","research_assign","research_cancel"])
	_register_service("floors",HospitalFloors.new(database,space),HospitalFloors.KINDS)
	_register_service("connectors",HospitalConnectors.new(database,space),HospitalConnectors.KINDS)
	_register_service("remodel",HospitalRemodel.new(database,space),HospitalRemodel.KINDS)
	_register_service("blueprints",HospitalBlueprints.new(database,space),["blueprint_place"])
	services.floors.environment = services.environment
	services.remodel.services = services
	services.remodel.clinic = clinic
	services.blueprints.services = services
	services.development.research = services.research
	services.development.scheduler = services.scheduler
	services.research.recruitment = services.recruitment
	services.research.scheduler = services.scheduler
	services.research.clinic = clinic
	clinic.research = services.research
	clinic.scheduler = services.scheduler
	clinic.waiting_life = services.waiting
	clinic.floor_guidance = services.floor_guidance
	services.floor_guidance.clinic = clinic
	services.floor_guidance.waiting = services.waiting
	services.waiting.floor_guidance = services.floor_guidance
	services.supplies.clinic = clinic
	clinic.environment = services.environment
	services.waiting.environment = services.environment
	services.wellbeing.waiting_life = services.waiting
	services.wellbeing.scheduler = services.scheduler
	services.wellbeing.finance = services.finance
	services.wellbeing.development = services.development
	services.environment.waiting_life = services.waiting
	clinic.experience = services.experience
	services.experience.clinic = clinic
	services.experience.waiting_life = services.waiting
	services.experience.environment = services.environment
	services.finance.supplies = services.supplies
	services.finance.maintenance = services.maintenance
	services.supplies.finance = services.finance
	services.maintenance.finance = services.finance
	services.maintenance.remodel = services.remodel
	clinic.recruitment = services.recruitment
	services.environment.recruitment = services.recruitment
	services.arrivals.clinic = clinic
	services.arrivals.experience = services.experience
	_ensure_services()
	_step_tasks.assign([
		services.building.finish_structure_handoffs,services.supplies.boundaries,services.research.boundaries,
		services.scheduler.boundaries,services.wellbeing.boundaries,services.maintenance.boundaries,services.recruitment.boundaries,
		services.arrivals.boundaries,services.arrivals.arrivals,clinic.arrivals,
		services.remodel.dispatch,services.scheduler.dispatch,services.development.dispatch,services.floor_guidance.dispatch,
		services.waiting.dispatch,services.environment.dispatch,services.maintenance.dispatch,services.floors.dispatch,clinic.dispatch,
		_prepare_idle_dispatch,services.wellbeing.dispatch,_capture_staff_movement,_advance_movement,
		clinic.advance,services.development.advance,services.research.advance,services.scheduler.advance,
		services.environment.advance,services.maintenance.advance,services.floor_guidance.advance,services.recruitment.advance,services.floors.advance,
		_advance_wellbeing,services.waiting.advance,services.supplies.advance,
		services.environment.begin_query,services.arrivals.advance_wait,services.experience.sample,services.arrivals.needs,services.environment.end_query.unbind(1),
		clinic.release_departed,clinic.settle_practice,services.research.settle,services.development.settle,
		services.experience.settle,services.finance.settle,services.recruitment.settle,services.arrivals.settle])

# App loading and observation changes prepare the complete selected floor.
# Background floors remain accessible through the same lazy cache entry point.
func prepare_floor_static(floor_id: int) -> Dictionary:
	var preparation_started: int=Time.get_ticks_usec()
	var result: Dictionary=space._navigation.prepare_floor(space,world,floor_id)
	if services.has("floor_guidance"):
		result.guidance_routes=services.floor_guidance.prepare_static_routes(world,floor_id)
	result.total_elapsed_usec=Time.get_ticks_usec()-preparation_started
	return result

func _ensure_services() -> void:
	clinic.ensure(world)
	for service: RefCounted in services.values():
		service.call("ensure",world)

func _register_service(id: String, service: RefCounted, kinds: Array[String]) -> void:
	services[id] = service
	for kind: String in kinds:
		_business_handlers[kind] = service

func dispose() -> void:
	_step_tasks.clear()
	if services.has("floor_guidance"):
		services.floor_guidance.clinic = null
		services.floor_guidance.waiting = null
	if clinic!=null: clinic.floor_guidance = null
	if services.has("waiting"): services.waiting.floor_guidance = null
	if services.has("wellbeing"): services.wellbeing.waiting_life = null
	if services.has("wellbeing"): services.wellbeing.scheduler = null
	if services.has("wellbeing"):
		services.wellbeing.finance = null
		services.wellbeing.development = null
	if services.has("floors"): services.floors.environment = null
	if services.has("remodel"):
		services.remodel.services = {}
		services.remodel.clinic = null
	if services.has("blueprints"): services.blueprints.services = {}
	if services.has("development"):
		services.development.research = null
		services.development.scheduler = null
	if services.has("research"):
		services.research.recruitment = null
		services.research.scheduler = null
		services.research.clinic = null
	if clinic!=null:
		clinic.research = null
	if clinic!=null:
		clinic.scheduler = null
	if clinic!=null:
		clinic.waiting_life = null
	if services.has("supplies"):
		services.supplies.clinic = null
	if clinic!=null:
		clinic.environment = null
	if services.has("waiting"):
		services.waiting.environment = null
	if services.has("environment"):
		services.environment.waiting_life = null
	if clinic!=null:
		clinic.experience = null
	if services.has("experience"):
		services.experience.clinic = null
	if services.has("experience"):
		services.experience.waiting_life = null
	if services.has("experience"):
		services.experience.environment = null
	if services.has("finance"):
		services.finance.supplies = null
	if services.has("finance"):
		services.finance.maintenance = null
	if services.has("supplies"):
		services.supplies.finance = null
	if services.has("maintenance"):
		services.maintenance.finance = null
		services.maintenance.remodel = null
	if clinic!=null:
		clinic.recruitment = null
	if services.has("environment"):
		services.environment.recruitment = null
	if services.has("arrivals"):
		services.arrivals.clinic = null
	if services.has("arrivals"):
		services.arrivals.experience = null
	_business_handlers.clear()
	services.clear()

func enqueue(command: Variant) -> void:
	_commands.append(command.capture() if command is GameCommand else GameCommand.from_record(command))

func drain_commands(budget_usec: int = 0) -> Array[CommandResult]:
	var results: Array[CommandResult] = []
	var started: int = Time.get_ticks_usec() if budget_usec>0 else 0
	if not _step_context.is_empty() and _step_context.phase!="commands": return results
	if _command_boundary.is_empty():
		_command_boundary = _save_commands if _save_boundary else _commands
		if _save_boundary: _save_commands = []
		else: _commands = []
	while not _command_boundary.is_empty():
		var command: GameCommand = _command_boundary[0]
		_command_boundary.pop_front()
		results.append(_apply_command(command))
		if budget_usec>0 and Time.get_ticks_usec()-started>=budget_usec: break
	return results

func pending() -> bool:
	return not _step_context.is_empty() or not _command_boundary.is_empty()

func waiting_for_worker() -> bool:
	return bool(_step_context.get("waiting",false))

func step_in_progress() -> bool:
	return not _step_context.is_empty()

func hold_save_boundary() -> void:
	_save_boundary = true
	_save_commands.append_array(_commands)
	_commands = []

func save_boundary_ready() -> bool:
	if not _step_context.is_empty(): return false
	drain_commands(STEP_SLICE_USEC)
	return _command_boundary.is_empty() and _save_commands.is_empty()

func release_save_boundary() -> void:
	_save_boundary = false

func saving_boundary() -> bool:
	return _save_boundary

func receipt(command_id: String) -> Dictionary:
	return world.facts.command_receipts.get(command_id,_rejected.get(command_id,{})).duplicate(true)

func apply(command: GameCommand) -> CommandResult:
	if pending() or saving_boundary():
		var previous: CommandResult = _existing_result(command)
		if previous!=null: return previous
		enqueue(command)
		return CommandResult.new(true,"queued","已接收，等待命令边界",[],world.revision)
	return _apply_command(command)

func _existing_result(command: GameCommand) -> CommandResult:
	if command.hospital_id!=world.hospital_id:
		return CommandResult.new(false,"hospital_mismatch","命令属于另一座医院",[],world.revision)
	if command.id.is_empty():
		return CommandResult.new(false,"invalid_command","命令缺少稳定身份",[],world.revision)
	var original: Dictionary = world.facts.command_receipts.get(command.id,_rejected.get(command.id,{}))
	if not original.is_empty():
		if original.command!=command.identity():
			return CommandResult.new(false,"command_id_conflict","同一命令ID的已确认内容不同",[],world.revision)
		return CommandResult.from_record(original)
	return null

func _apply_command(command: GameCommand) -> CommandResult:
	var previous: CommandResult = _existing_result(command)
	if previous!=null: return previous
	var result: CommandResult = _execute(command)
	var record: Dictionary = result.to_record()
	record.tick = world.sim_tick
	record.command = command.identity()
	if result.accepted:
		_initialize_created_entities(command.kind,result.changed_ids)
		world.touch(false)
		world.safety_changed()
		result.new_revision = world.revision
		record.new_revision = world.revision
		world.facts.command_receipts[command.id] = record
		_command_events.append(SimEvent.new(world.sim_tick,"command_applied",result.changed_ids,{"command_id":command.id,"command":command.record_view()}))
	else:
		_rejected[command.id] = record
		_command_events.append(SimEvent.new(world.sim_tick,"command_rejected",[],{"command_id":command.id,"result":record}))
	return result

func _initialize_created_entities(kind: String, changed_ids: Array) -> void:
	if kind in ["recruitment_hire","finance_rescue"]:
		var staff_ids: Array = changed_ids.filter(func(id: String)->bool:return world.facts.staff.has(id))
		if not staff_ids.is_empty():
			for name: String in ["recruitment","scheduler","development","wellbeing","finance"]: services[name].ensure(world,staff_ids)
	var equipment: Dictionary = {}
	for id: String in changed_ids:
		var item: Dictionary = world.facts.facilities.get(id,world.facts.connectors.get(id,{}))
		if not item.is_empty() and services.maintenance._maintained_ids.has(str(item.definition_id)): equipment[id] = item
	if kind=="finance_rescue":
		for id: String in world.facts.inventory.build_items:
			var item: Dictionary = world.facts.inventory.build_items[id]
			if services.maintenance._maintained_ids.has(str(item.definition_id)): equipment[id] = item
	if not equipment.is_empty(): services.maintenance.ensure(world,equipment)

func _execute(command: GameCommand) -> CommandResult:
	if command.kind!="move_actor":
		if _business_handlers.has(command.kind):
			if not command.typed_payload is BusinessPayload:
				return CommandResult.new(false,"invalid_payload","操作缺少完整的确认内容",[],world.revision)
			var data: Dictionary = command.typed_payload.to_record()
			data.command_id = command.id
			return _business_handlers[command.kind].execute(world,command.kind,data)
		return CommandResult.new(false,"unknown_command","未知命令类型",[],world.revision)
	if not command.typed_payload is MoveActorPayload:
		return CommandResult.new(false,"invalid_payload","移动命令缺少有效的已确认目标",[],world.revision)
	var payload: MoveActorPayload = command.typed_payload
	if not MoveActorPayload._valid_confirmation(payload.confirmed_location):
		return CommandResult.new(false,"invalid_payload","移动命令缺少有效的已确认位置",[],world.revision)
	if not world.facts.actors.has(payload.actor_id):
		return CommandResult.new(false,"actor_missing","原人物已不存在",[],world.revision)
	var actor: Dictionary = world.facts.actors[payload.actor_id]
	if actor.location!=payload.confirmed_location:
		return CommandResult.new(false,"material_change","人物位置已改变，原目标保留供刷新",[],world.revision)
	if world.facts.staff.has(payload.actor_id) or _is_patient(payload.actor_id):
		return CommandResult.new(false,"clinical_occupancy","当前临床人物按实际工作路线移动",[],world.revision)
	if world.facts.moves.has(payload.actor_id):
		return CommandResult.new(false,"movement_in_progress","当前通行尚未完成，原移动请求保留",[],world.revision)
	if payload.floor_id<1 or HospitalSpace.floor_plots(world,payload.floor_id).is_empty():
		return CommandResult.new(false,"floor_unavailable","目标楼层没有可用通行布局",[],world.revision)
	var quote: Dictionary = space.route_cost(world,payload.actor_id,payload.floor_id,[payload.cell.x,payload.cell.y])
	if not quote.ok:
		return CommandResult.new(false,"route_unavailable",quote.reason,[],world.revision)
	var reason: String = space.request_move(world,payload.actor_id,payload.floor_id,[payload.cell.x,payload.cell.y])
	return CommandResult.new(reason.is_empty(),"applied" if reason.is_empty() else "route_unavailable",reason,[payload.actor_id] if reason.is_empty() else [],world.revision)

func step(state: WorldState = null, commands: Array[GameCommand] = []) -> TickResult:
	if state!=null:
		world = state
	for command: GameCommand in commands:
		_commands.append(command.capture())
	var result: TickResult = step_nonblocking(0)
	while result==null:
		OS.delay_usec(1000)
		result = step_nonblocking(0)
	return result

func step_nonblocking(budget_usec: int = STEP_SLICE_USEC) -> TickResult:
	var main_started: int = Time.get_ticks_usec()
	if _step_context.is_empty():
		_step_context = {"phase":"commands","cursor":0,"present":world.present_actor_count(),"started_us":main_started,"main_us":0}
	_step_context.waiting = false
	if _step_context.phase=="commands":
		drain_commands(budget_usec)
		if not _command_boundary.is_empty():
			_step_context.main_us += Time.get_ticks_usec()-main_started
			return null
		_step_context.phase = "work"
		if budget_usec>0 and Time.get_ticks_usec()-main_started>=budget_usec:
			_step_context.main_us += Time.get_ticks_usec()-main_started
			return null
	while int(_step_context.cursor)<_step_tasks.size():
		var completed: Variant = _step_tasks[int(_step_context.cursor)].call(world)
		if completed is bool and not completed:
			_step_context.waiting = true
			_step_context.main_us += Time.get_ticks_usec()-main_started
			return null
		_step_context.cursor += 1
		if budget_usec>0 and Time.get_ticks_usec()-main_started>=budget_usec:
			_step_context.main_us += Time.get_ticks_usec()-main_started
			return null
	var events: Array[SimEvent] = _command_events
	_command_events = []
	events.append_array(clinic.take_events())
	events.append_array(services.arrivals.take_events())
	events.append_array(services.research.take_events())
	events.append_array(HospitalLedger.settle(world))
	world.finish_visits()
	world.facts.sim_tick += 1
	world.touch(false) # 10: complete immutable snapshot boundary; movement/work do not edit floor geometry.
	space.finish_boundary(world)
	events.append(SimEvent.new(world.sim_tick,"tick_completed",[],{"revision":world.revision}))
	var result: TickResult = TickResult.new(world.sim_tick,world.revision,events)
	var finished: int = Time.get_ticks_usec()
	result.started_engine_us = int(_step_context.started_us)
	result.completed_engine_us = finished
	result.elapsed_us = finished-result.started_engine_us
	result.main_elapsed_us = int(_step_context.main_us)+finished-main_started
	_step_context = {}
	world.safety_changed()
	return result

func _prepare_idle_dispatch(world: WorldState) -> void:
	var busy: Dictionary = HospitalClinicalDevelopment.busy_view(world)
	for staff_id: String in world.ids("staff"):
		var staff: Dictionary = world.facts.staff[staff_id]
		staff.dispatch_idle = not HospitalClinicalDevelopment.safe_busy(world,staff_id,busy) and not world.facts.moves.has(staff_id) and str(staff.get("training_job_id","")).is_empty()
		staff.dispatch_idle_tick = world.sim_tick

func _capture_staff_movement(world: WorldState) -> void:
	_step_context.before_movement = {}
	for staff_id: String in world.ids("staff"):
		# Movement publishes a new cell array or location; scalar fields and the
		# old cell owner survive this synchronous boundary without a deep copy.
		_step_context.before_movement[staff_id] = world.facts.actors[staff_id].location.duplicate()

func _advance_movement(world: WorldState) -> void:
	space.advance(world,int(_step_context.present))

func _advance_wellbeing(world: WorldState) -> void:
	var worked: Dictionary = clinic.worked_staff()
	worked.merge(services.development.worked_staff(),true)
	worked.merge(services.research.worked_staff(),true)
	worked.merge(services.scheduler.worked_staff(),true)
	worked.merge(services.environment.worked_staff(),true)
	worked.merge(services.maintenance.worked_staff(),true)
	worked.merge(services.floor_guidance.worked_staff(),true)
	worked.merge(services.floors.worked_staff(),true)
	services.wellbeing.advance(world,worked,_step_context.before_movement)

func take_command_events() -> Array[SimEvent]:
	var events: Array[SimEvent] = _command_events
	_command_events = []
	return events

func _is_patient(actor_id: String) -> bool:
	for visit: Dictionary in world.facts.visits.values():
		if visit.actor_id == actor_id:
			return true
	return false
