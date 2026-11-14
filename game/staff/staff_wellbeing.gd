class_name HospitalStaffWellbeing
extends RefCounted

const Development = preload("res://game/staff/clinical_development.gd")
const DoctorVisits = preload("res://game/staff/doctor_visits.gd")
const REST_SEATS: Array[String] = ["core:FUR06","core:FUR09","core:FUR10","core:FUR11","core:FUR49","core:FUR50","core:FUR51","core:FUR52"]

const STAFF_DEFAULTS: Dictionary = {"awake_ticks":0,"sleep_remaining_ticks":0,"recreation_count":0,"recreation_cooldown_tick":0,"life_reason":"","stress_credit":0.0,"dispatch_idle":false,"rest_obligation":false}

var content: HospitalContent
var _facility_navigation: NavigationCache = NavigationCache.new()
var space: HospitalSpace
var _dispatch_view: Dictionary = {}
var personal_beds: HospitalPersonalBeds
var waiting_life: HospitalWaitingLife
var scheduler: HospitalShiftScheduler
var finance: FinanceService
var development: HospitalClinicalDevelopment
var doctor_visits: RefCounted
var _failed_sleep: Dictionary = {}
var _failed_rest: Dictionary = {}
var _sleep_basis_world: int = -1
var _sleep_basis_facts: Dictionary = {}
var _sleep_basis_revisions: Array = []
var _sleep_basis_value: Array = []
var _rest_energy_rates: Dictionary = {}
var _rest_stress_rates: Dictionary = {}

func _init(database: HospitalContent, geometry: HospitalSpace) -> void:
	content = database
	space = geometry
	personal_beds = HospitalPersonalBeds.new(self)
	doctor_visits = DoctorVisits.new(database,geometry,self)
	for variant: Dictionary in content.catalog.get("chair_variants",[]):
		if variant.effect=="staff_rest_energy_rate": _rest_energy_rates[str(variant.definition_id)] = float(variant.parameters.per_second)
		elif variant.effect=="staff_rest_stress_rate": _rest_stress_rates[str(variant.definition_id)] = float(variant.parameters.per_second)

func ensure(world: WorldState, staff_ids: Array = []) -> void:
	if not world.facts.has("staff_life"):
		world.facts.staff_life = {"reservations":{},"settings":{"maximum_recreation":int(content.balance.wellbeing.default_simultaneous_recreation),"roles":[]},"pressure_receipts":{}}
	var day: int = world.sim_tick/WorldState.TICKS_PER_DAY
	for id: String in (world.ids("staff") if staff_ids.is_empty() else staff_ids):
		var staff: Dictionary = world.facts.staff[id]
		for key: String in STAFF_DEFAULTS:
			if not staff.has(key): staff[key] = STAFF_DEFAULTS[key]
		if not staff.has("life_task"): staff.life_task = {"phase":"idle"}
		if not staff.has("last_rest_end_tick"): staff.last_rest_end_tick = int(staff.get("hired_tick",0))
		if not staff.has("last_recreation_tick"): staff.last_recreation_tick = int(staff.get("hired_tick",0))
		if not staff.has("recreation_day"): staff.recreation_day = day
		if not staff.has("social_visit_day"): staff.social_visit_day=-1
	personal_beds.sync(world)

func execute(world: WorldState, kind: String, payload: Dictionary) -> CommandResult:
	if kind=="set_staff_recreation":
		var maximum: int = int(payload.get("maximum",content.balance.wellbeing.default_simultaneous_recreation))
		if maximum<0 or not payload.get("roles",[]) is Array:
			return _result(world,false,"invalid_recreation_settings","娱乐人数或岗位权限无效")
		world.facts.staff_life.settings = {"maximum_recreation":maximum,"roles":payload.get("roles",[]).duplicate()}
		return _result(world,true,"applied","")
	if kind=="staff_recreation":
		var ids: Array = payload.get("staff_ids",[str(payload.get("staff_id",""))])
		return _recreation(world,ids,str(payload.get("facility_id","")))
	var staff_id: String = str(payload.get("staff_id",""))
	if not world.facts.staff.has(staff_id):
		return _result(world,false,"staff_missing","员工不存在")
	var staff: Dictionary = world.facts.staff[staff_id]
	if kind=="staff_dismiss":
		if staff.get("departed",false) or staff.get("dismissal_requested",false):
			return _result(world,true,"duplicate","离职已受理")
		staff.dismissal_requested = true
		staff.block_new_work = true
		world.fact_record_changed("staff_availability",staff_id)
		return _result(world,true,"applied","等待安全交接后离职",[staff_id])
	if kind=="interrupt_staff_rest":
		if not str(payload.get("reason","")) in ["safety","remodel"]:
			return _result(world,false,"sleep_protected","睡眠只因实际安全离位或改建中断")
		if staff.life_task.phase in ["rest","sleep","recreation","travel","wait_bed"]:
			_interrupt(world,staff_id)
		return _result(world,true,"applied","",[staff_id])
	if kind=="staff_pressure_event":
		var event_id: String = str(payload.get("event_id",""))
		var source: String = str(payload.get("source",""))
		if event_id.is_empty() or not source in ["conflict","frozen","gratitude"]:
			return _result(world,false,"pressure_source","情绪事件需要稳定完成凭据")
		var key: String = staff_id+":"+event_id
		if not world.facts.staff_life.pressure_receipts.has(key):
			var delta: float = float(content.balance.wellbeing.stress_frozen if source=="frozen" else content.balance.wellbeing.stress_conflict)
			if source=="gratitude":
				delta = -float(content.balance.wellbeing.gratitude_stress_relief)
			staff.stress_milli = clampi(int(staff.stress_milli)+roundi(delta*1000),0,100000)
			world.facts.staff_life.pressure_receipts[key] = {"staff_id":staff_id,"event_id":event_id,"source":source,"tick":world.sim_tick}
		return _result(world,true,"applied","",[staff_id])
	return _result(world,false,"unknown_command","未知员工生活命令")

# A need starts through the same safe work handoff and public facility flow.
func begin_amenity(world: WorldState, staff_id: String, purpose: String = "") -> bool:
	if waiting_life==null or not world.facts.staff.has(staff_id): return false
	var staff: Dictionary=world.facts.staff[staff_id]
	if staff.get("departed",false) or staff.life_task.phase!="idle" or world.facts.actors[staff_id].location.kind!="floor": return false
	var query: Dictionary=_dispatch_view if _dispatch_view.get("world_id",0)==world.get_instance_id() else _staff_query(world)
	# The current clinical preparation owns the worker until handoff.
	if query.gathering.has(staff_id): return false
	if purpose.is_empty(): purpose = waiting_life.roll_need(world)
	if not purpose in ["water","toilet"]: return false
	_begin(world,staff_id,"amenity")
	staff.life_task.merge({"purpose":purpose,"public_purpose":purpose,"actor_id":staff_id,"mode":"auto","area":{},"arrived_tick":-1,"started_tick":world.sim_tick,"queued_ticks":0,"remaining_ticks":0},true)
	space.public_areas.changed(world)
	return true

func dispatch(world: WorldState) -> void:
	personal_beds.sync(world)
	space.public_areas.begin_wait_observation(world)
	_dispatch_waiting(world)
	space.public_areas.end_wait_observation()

func _dispatch_waiting(world: WorldState) -> void:
	_dispatch_view = _staff_query(world)
	var check_needs: bool = waiting_life!=null and waiting_life.need_check_step(world)
	var day: int = world.sim_tick/WorldState.TICKS_PER_DAY
	var rules: Dictionary = content.balance
	var awake_limit: int = _ticks(float(rules.staff_sleep.awake_limit_seconds))
	var early_sleep: int = _ticks(float(rules.staff_sleep.early_sleep_after_seconds))
	var rest_energy: float = float(rules.wellbeing.recreation_max_energy_priority)
	var scheduled_energy: float = float(rules.schedule.compensatory_rest_target_energy)
	var early_energy: float = float(rules.staggered_rest.early_energy_ceiling)
	var ordered: Array[Array] = []
	var staff_table: Dictionary = world.facts.staff
	for staff_id: String in staff_table:
		var staff: Dictionary = staff_table[staff_id]
		if not staff.get("departed",false):
			ordered.append([-int(staff.awake_ticks),float(staff.energy),staff_id])
	ordered.sort()
	for priority: Array in ordered:
		var staff_id: String = priority[2]
		var staff: Dictionary = staff_table[staff_id]
		if int(staff.recreation_day)!=day:
			staff.recreation_day = day
			staff.recreation_count = 0
		var task: Dictionary = staff.life_task
		if staff.get("dismissal_requested",false):
			if world.facts.actors[staff_id].location.kind=="outside":
				_finish_dismissal(world,staff_id)
				continue
			if task.phase=="idle":
				_begin(world,staff_id,"dismissal")
				continue
			if waiting_recreation(staff) or task.phase in ["wait_bed","local_wait","manual_wait"]:
				_interrupt(world,staff_id)
		if task.phase!="idle":
			_dispatch_task(world,staff_id)
			continue
		var leave: Dictionary = staff.get("leave_plan",{})
		if not leave.is_empty() and world.sim_tick>=int(leave.requested_start_tick):
			_begin(world,staff_id,"leave")
			continue
		var mandatory_sleep: bool = int(staff.awake_ticks)>=awake_limit or int(staff.sleep_remaining_ticks)>0
		if mandatory_sleep and _sleep_search_due(world,staff_id):
			_begin(world,staff_id,"sleep")
			continue
		if check_needs and begin_amenity(world,staff_id):
			continue
		# Work owners have already dispatched this boundary. Voluntary rest uses
		# their current idle result, without forecasting a replacement or next patient.
		var on_shift: bool = bool(staff.get("on_shift",true))
		var idle_now: bool = bool(staff.get("dispatch_idle",false)) and int(staff.get("dispatch_idle_tick",-1))==world.sim_tick
		var voluntary: bool = ((not on_shift or idle_now) and not world.facts.moves.has(staff_id)
			and not _busy(world,staff_id) and not _other_commitment(world,staff_id) and not _ward_responsibility(world,staff_id))
		if voluntary and not mandatory_sleep and (int(staff.awake_ticks)>=early_sleep or _rest_shift_sleep_due(world,staff)) and _sleep_search_due(world,staff_id):
			# Voluntary sleep does not create a bed queue or an offsite fallback.
			var bed: Dictionary = _select_facility(world,staff_id,"sleep")
			if not bed.is_empty() or not world.facility_ids("core:FUR06").is_empty():
				_begin(world,staff_id,"sleep",bed)
				continue
			_failed_sleep[staff_id] = _sleep_search_basis(world,staff_id)
		var normal_rest: bool = float(staff.energy)<=rest_energy or int(staff.get("rest_debt_ticks",0))>0 or staff.rest_obligation
		var scheduled_rest: bool = not on_shift and float(staff.energy)<scheduled_energy
		var early_rest: bool = not normal_rest and float(staff.energy)<=early_energy and voluntary
		if normal_rest or scheduled_rest or early_rest:
			if _failed_rest.has(staff_id) and _failed_rest[staff_id]==_rest_search_basis(world,staff_id): continue
			_begin(world,staff_id,"rest",{},early_rest)
			continue
		if voluntary and on_shift and staff.role=="doctor": doctor_visits.consider(world,staff_id)
	# Recreation uses the original dispatcher's explicit idle result.
	var minimum_stress: int = roundi(float(rules.wellbeing.recreation_min_stress)*1000)
	var recreation: Array = []
	for priority: Array in ordered:
		var staff_id: String = priority[2]
		if _recreation_window(world,staff_table[staff_id],minimum_stress): recreation.append(staff_id)
	recreation.sort_custom(func(a: String,b: String) -> bool:
		var first: Dictionary = world.facts.staff[a]
		var second: Dictionary = world.facts.staff[b]
		if int(first.stress_milli)!=int(second.stress_milli):
			return int(first.stress_milli)>int(second.stress_milli)
		if int(first.last_recreation_tick)!=int(second.last_recreation_tick):
			return int(first.last_recreation_tick)<int(second.last_recreation_tick)
		return a<b)
	for staff_id: String in recreation:
		_recreation_in_query(world,[staff_id],"")
	_dispatch_view = {}

func boundaries(world: WorldState) -> void:
	var awake_limit: int = _ticks(float(content.balance.staff_sleep.awake_limit_seconds))
	var rest_energy: float = float(content.balance.wellbeing.recreation_max_energy_priority)
	for staff: Dictionary in world.facts.staff.values():
		if staff.get("departed",false):
			if staff.on_shift or not staff.block_new_work:
				staff.on_shift = false
				staff.block_new_work = true
				world.fact_record_changed("staff_availability",str(staff.id))
			continue
		var leave: Dictionary = staff.get("leave_plan",{})
		var sleep_due: bool = int(staff.awake_ticks)>=awake_limit or int(staff.sleep_remaining_ticks)>0
		if not staff.block_new_work and ((sleep_due and _sleep_search_due(world,str(staff.id))) or float(staff.energy)<=rest_energy or staff.rest_obligation or (not leave.is_empty() and world.sim_tick>=int(leave.requested_start_tick))):
			staff.block_new_work = true
			world.fact_record_changed("staff_availability",str(staff.id))

# A scheduled rest shift may precede the ordinary 12-hour idle threshold.
# Only the employee's effective schedule is projected, never replacement staff
# or future work. Actual bed access, safe release and sleep stay in dispatch.
func _rest_shift_sleep_due(world: WorldState, staff: Dictionary) -> bool:
	var count: int = int(content.balance.schedule.shifts_per_day)
	var shift_ticks: int = _ticks(float(content.balance.schedule.shift_seconds))
	var absolute_slot: int = world.sim_tick/shift_ticks
	if _sleep_shift_kind(staff,absolute_slot,count)!="rest": return false
	for offset: int in range(1,count+1):
		if _sleep_shift_kind(staff,absolute_slot+offset,count)!="rest": continue
		var until_rest: int = (absolute_slot+offset)*shift_ticks-world.sim_tick
		# At equality, waiting for the next rest does not exceed the limit.
		# After a real sleep this also prevents a second sleep in the same rest.
		return int(staff.awake_ticks)+until_rest>_ticks(float(content.balance.staff_sleep.awake_limit_seconds))
	return false

func _sleep_shift_kind(staff: Dictionary, absolute_slot: int, count: int) -> String:
	var slot: int = absolute_slot%count
	var overrides: Dictionary = staff.get("schedule_overrides",{})
	if not overrides.is_empty() and int(staff.get("schedule_day",-1))==absolute_slot/count:
		var override: Variant = overrides.get(str(slot))
		if override!=null: return str(override.get("kind",""))
	var schedule: Array = staff.get("schedule",[])
	return str(schedule[slot].get("kind","")) if slot<schedule.size() else ""

func advance(world: WorldState, worked: Dictionary = {}, before_movement: Dictionary = {}) -> void:
	var rates: Dictionary = content.balance.wellbeing
	for staff_id: String in world.ids("staff"):
		var staff: Dictionary = world.facts.staff[staff_id]
		if staff.get("departed",false):
			continue
		var task: Dictionary = staff.life_task
		var phase: String = str(task.phase)
		var actor: Dictionary = world.facts.actors[staff_id]
		var moved: bool = before_movement.has(staff_id) and before_movement[staff_id]!=actor.location
		if task.get("kind","")=="amenity" and phase=="using" and waiting_life!=null:
			waiting_life.advance_staff_need(world,staff_id)
		if task.get("kind","")=="doctor_visit" and phase=="visiting" and not world.facts.moves.has(staff_id) and _at_target(world,staff_id,task):
			task.remaining_ticks-=1
			if int(task.remaining_ticks)<=0: doctor_visits.complete(world,staff_id)
		if phase=="sleep":
			_recover(world,staff,float(content.balance.staff_sleep.energy_per_second),float(content.balance.staff_sleep.doctor_fatigue_per_second),float(content.balance.staff_sleep.stress_per_second))
			staff.sleep_remaining_ticks = maxi(0,int(staff.sleep_remaining_ticks)-1)
			if int(staff.sleep_remaining_ticks)==0:
				staff.awake_ticks = 0
				_begin_return(world,staff_id)
			continue
		if phase=="offsite":
			var leave: Dictionary = staff.get("leave_plan",{})
			_recover(world,staff,float(rates.energy_rest_per_second),float(rates.fatigue_leave_per_second),float(rates.stress_leave_per_second))
			task.offsite_ticks += 1
			if int(task.offsite_ticks)>=int(task.get("sleep_credit_ticks",_ticks(float(content.balance.staff_sleep.sleep_seconds)))):
				staff.sleep_remaining_ticks = 0
				staff.awake_ticks = 0
				task.offsite_sleep_satisfied = true
			elif not task.get("offsite_sleep_satisfied",false):
				staff.awake_ticks += 1
			if task.kind=="leave":
				var finished: bool = float(staff.fatigue)<=float(rates.long_rest_end_fatigue) if leave.get("kind","")=="automatic" else world.sim_tick>=int(leave.get("end_tick",world.sim_tick+1))
				if finished and int(staff.sleep_remaining_ticks)==0:
					_return_from_outside(world,staff_id)
			elif int(task.offsite_ticks)>=int(task.required_offsite_ticks) and int(staff.sleep_remaining_ticks)==0 and float(staff.energy)>=float(content.balance.schedule.compensatory_rest_target_energy) and int(staff.get("rest_debt_ticks",0))==0:
				_return_from_outside(world,staff_id)
			staff.rest_debt_ticks = maxi(0,int(staff.get("rest_debt_ticks",0))-1)
			continue
		staff.awake_ticks += 1
		if worked.has(staff_id):
			_integral(world,staff,-float(rates.energy_work_per_second),float(rates.fatigue_work_per_second) if staff.role=="doctor" else 0.0,float(rates.stress_work_per_second))
			if int(staff.get("overtime_ticks",0))>0 and not staff.get("on_shift",true):
				_integral(world,staff,0.0,0.0,float(rates.stress_overtime_per_second))
			staff.life_reason = "实际工作消耗"
		elif moved:
			_integral(world,staff,-float(rates.energy_walk_per_second),0.0,0.0)
			staff.life_reason = "实际移动消耗"
		elif phase=="rest":
			var energy_rate: float = _rest_energy_rate(world,task)
			var stress_rate: float = _rest_stress_rate(world,task)
			_recover(world,staff,energy_rate,float(rates.fatigue_rest_per_second),stress_rate)
			staff.rest_debt_ticks = maxi(0,int(staff.get("rest_debt_ticks",0))-1)
			staff.life_reason = "员工区清醒休息"
			if float(staff.energy)>=float(content.balance.schedule.compensatory_rest_target_energy) and int(staff.rest_debt_ticks)==0:
				_begin_return(world,staff_id)
		elif phase=="recreation":
			_recover(world,staff,float(rates.recreation_energy_per_second),float(rates.fatigue_recreation_per_second),float(rates.stress_recreation_per_second))
			staff.life_reason = "真实娱乐减压"
		elif phase=="wait_bed" and _at_target(world,staff_id,task):
			task.waited_ticks += 1
	for reservation: Dictionary in world.facts.staff_life.reservations.values():
		if reservation.kind=="recreation" and reservation.state=="working":
			reservation.remaining_ticks = maxi(0,int(reservation.remaining_ticks)-1)
			if int(reservation.remaining_ticks)==0:
				reservation.state = "releasing"
				for staff_id: String in reservation.staff_ids:
					_begin_return(world,staff_id)

func validate(world: WorldState) -> String:
	if not world.facts.get("staff_life") is Dictionary or not world.facts.staff_life.get("reservations") is Dictionary or not world.facts.staff_life.get("settings") is Dictionary or not world.facts.get("facilities") is Dictionary or not world.facts.get("staff") is Dictionary or not world.facts.get("actors") is Dictionary:
		return "员工生活状态缺失"
	var bed_error: String = HospitalPersonalBeds.validate(world)
	if not bed_error.is_empty(): return bed_error
	var owners: Dictionary = {}
	for facility_id: Variant in world.facts.staff_life.reservations:
		var reservation: Variant = world.facts.staff_life.reservations[facility_id]
		if not facility_id is String or not reservation is Dictionary or not world.facts.facilities.has(facility_id) or not world.facts.facilities[facility_id] is Dictionary or not reservation.get("staff_ids") is Array or reservation.staff_ids.is_empty() or not reservation.get("kind","") is String or not reservation.get("kind","") in ["rest","sleep","recreation"]:
			return "员工生活预约引用无效"
		for id: Variant in reservation.staff_ids:
			if not id is String or not world.facts.staff.has(id) or not world.facts.staff[id] is Dictionary or owners.has(id) or not world.facts.staff[id].get("life_task") is Dictionary or not facility_id in [world.facts.staff[id].life_task.get("facility_id",""),world.facts.staff[id].life_task.get("leaving_facility_id","")]:
				return "员工同时占用多个生活位置或预约身份失配"
			owners[id] = facility_id
			if reservation.kind=="sleep":
				var definition: String = str(world.facts.facilities[facility_id].definition_id)
				if definition=="core:SE04" and world.facts.staff_life.personal_beds.get(facility_id,{}).get("staff_id","")!=id: return "睡眠使用与个人床归属不一致"
				if not definition in ["core:SE04","core:FUR06"]: return "睡眠设施必须是个人床或休息长沙发"
	for staff_value: Variant in world.facts.staff.values():
		if not staff_value is Dictionary:
			return "员工生活记录无效"
		var staff: Dictionary = staff_value
		if not staff.get("awake_ticks") is int or int(staff.awake_ticks)<0 or not staff.get("sleep_remaining_ticks") is int or int(staff.sleep_remaining_ticks)<0 or int(staff.sleep_remaining_ticks)>_ticks(float(content.balance.staff_sleep.sleep_seconds)):
			return "清醒或睡眠余量无效"
		var task: Variant = staff.get("life_task")
		if not task is Dictionary or not task.get("phase","") is String or not task.get("phase","") in ["idle","wait_safe","travel","rest","sleep","wait_bed","exiting","offsite","returning","recreation","release","area_travel","local_wait","local_travel","manual_wait","seek","using","visit_travel","visiting"]:
			return "员工生活阶段无效"
		if task.phase!="idle" and (not task.get("kind","") is String or not task.get("kind","") in ["rest","sleep","leave","dismissal","recreation","amenity","doctor_visit"]):
			return "员工生活原义务缺失"
		if staff.has("dismissal_requested") and (staff.dismissal_requested!=true or staff.get("departed",false)):
			return "离职申请状态无效"
		if task.get("kind","")=="dismissal" and (not staff.get("dismissal_requested",false) or not task.phase in ["wait_safe","exiting"]):
			return "离职缺少有效申请或安全离院行程"
		if staff.has("social_visit_day") and (not staff.social_visit_day is int or int(staff.social_visit_day)<-1): return "医生探望日期无效"
		if not staff.get("id") is String or not world.facts.actors.has(staff.id) or not world.facts.actors[staff.id] is Dictionary:
			return "员工实际身体引用无效"
		if task.phase=="offsite" and (not world.facts.actors[staff.id].get("location") is Dictionary or world.facts.actors[staff.id].location.get("kind","")!="outside"):
			return "院外休整与实际身体位置不一致"
		if task.phase=="sleep" and (not owners.has(staff.id) or world.facts.actors[staff.id].get("posture","")!="lying"):
			return "实际睡眠缺少已占用睡眠设施或卧姿"
	return ""

func _begin(world: WorldState, staff_id: String, kind: String, selection: Dictionary = {}, early: bool = false) -> void:
	var staff: Dictionary = world.facts.staff[staff_id]
	var actor: Dictionary = world.facts.actors[staff_id]
	staff.life_task = {"id":"life_"+staff_id+"_"+str(world.sim_tick),"kind":kind,"phase":"wait_safe","facility_id":"","floor_id":0,"cell":[],"early":early,
		"return_location":actor.location.duplicate(true),"selection":selection,"waited_ticks":0,"offsite_ticks":0,"offsite_sleep_satisfied":false,"required_offsite_ticks":0}
	staff.block_new_work = true
	world.fact_record_changed("staff_availability",str(staff.id))
	staff.life_reason = "等待当前安全任务结束"
	if kind=="rest":
		staff.rest_obligation = true
	if not kind in ["amenity","doctor_visit"]: _dispatch_task(world,staff_id)

func _dispatch_task(world: WorldState, staff_id: String) -> void:
	var staff: Dictionary = world.facts.staff[staff_id]
	var task: Dictionary = staff.life_task
	_release_previous_seat(world,staff_id)
	if task.get("kind","")=="doctor_visit" and doctor_visits.dispatch(world,staff_id): return
	if task.get("kind","")=="amenity" and task.phase in ["seek","area_travel","local_wait","local_travel","using"]:
		waiting_life.dispatch_staff_need(world,staff_id)
		return
	if task.get("kind","")=="amenity" and task.phase=="returning" and not task.get("return_started",false):
		task.return_started=true
		task.finished_tick=world.sim_tick
		_begin_return(world,staff_id)
		return
	if task.get("group_leader_id","")!="" and task.phase in ["area_travel","local_wait","local_travel","manual_wait"]:
		if task.group_leader_id==staff_id: _dispatch_public_recreation(world,staff_id)
		return
	if task.get("public_purpose","")=="sleep" and task.phase in ["area_travel","local_wait","local_travel"]:
		_dispatch_public_sleep(world,staff_id)
		return
	if task.get("public_purpose","")=="rest" and task.phase in ["area_travel","local_wait","local_travel"]:
		_dispatch_public_rest(world,staff_id)
		return
	if task.phase=="wait_safe":
		if _busy(world,staff_id) or _other_commitment(world,staff_id) or world.facts.moves.has(staff_id) or (task.kind in ["amenity","dismissal"] and _ward_responsibility(world,staff_id)):
			return
		staff.on_shift = false
		world.fact_record_changed("staff_availability",str(staff.id))
		if task.kind=="amenity":
			task.started_tick=world.sim_tick
			task.phase="seek"
			waiting_life.dispatch_staff_need(world,staff_id)
			return
		if task.kind in ["leave","dismissal"]:
			_go_outside(world,staff_id)
			return
		if task.kind=="rest":
			task.merge({"public_purpose":"rest","actor_id":staff_id,"mode":"auto","area":{},"arrived_tick":-1,"started_tick":world.sim_tick,"phase":"area_travel"},true)
			space.public_areas.changed(world)
			_dispatch_public_rest(world,staff_id)
			return
		var selection: Dictionary = task.selection
		if selection.is_empty():
			selection = _select_facility(world,staff_id,task.kind)
		if not selection.is_empty() and _reserve(world,staff_id,task,selection):
			return
		if task.kind=="sleep":
			task.merge({"public_purpose":"sleep","actor_id":staff_id,"mode":"auto","area":{},"arrived_tick":-1,"started_tick":world.sim_tick,"phase":"area_travel","excluded_rooms":[]},true)
			_dispatch_public_sleep(world,staff_id)
		else:
			var tea: Dictionary = _tea_position(world,staff_id)
			if not tea.is_empty():
				task.phase = "travel"
				task.floor_id = tea.floor_id
				task.cell = tea.cell
				task.tea = true
				_move_target(world,staff_id,task)
			else:
				_go_outside(world,staff_id)
	elif task.phase=="travel":
		var facility_id: String = str(task.facility_id)
		if not facility_id.is_empty() and (not world.facts.facilities.has(facility_id) or world.facts.facilities[facility_id].failed):
			_interrupt(world,staff_id)
			return
		if not _at_target(world,staff_id,task):
			if task.kind!="recreation" and not world.facts.moves.has(staff_id):
				var legal: Dictionary = space.route_cost(world,staff_id,int(task.floor_id),task.cell,[],{},true)
				if not legal.ok and legal.get("status","")=="unreachable":
					_release_if_clear(world,staff_id)
					if str(task.facility_id).is_empty():
						task.selection = {}
						task.phase = "wait_safe"
						staff.life_reason = "原休息位置已不可达，重新选择合法位置"
						return
			_move_target(world,staff_id,task)
			return
		if task.kind=="sleep":
			# Arrival position does not finish the movement owner's local rejoin.
			# Let it close before changing the actual body onto its support.
			if world.facts.moves.has(staff_id): return
			task.phase = "sleep"
			_failed_sleep.erase(staff_id)
			if int(staff.sleep_remaining_ticks)==0:
				staff.sleep_remaining_ticks = _ticks(float(content.balance.staff_sleep.sleep_seconds))
			_lie_down(world,staff_id,facility_id)
			staff.life_reason = "正在休息室沙发实际睡眠" if world.facts.facilities[facility_id].definition_id=="core:FUR06" else "正在本人床实际睡眠"
		elif task.kind=="rest":
			task.phase = "rest"
			if not facility_id.is_empty():
				world.facts.actors[staff_id].posture = "seated"
				world.facts.actors[staff_id].support_facility_id = facility_id
				space.sync_actor(world,staff_id)
	elif task.phase in ["sleep","rest"]:
		if not str(task.facility_id).is_empty() and (not world.facts.facilities.has(task.facility_id) or world.facts.facilities[task.facility_id].failed):
			_interrupt(world,staff_id)
	elif task.phase=="exiting":
		if _at_target(world,staff_id,task):
			# Arrival can precede the movement owner's final cleanup by one phase.
			# Finish only a safe ground move before publishing an outside body.
			if not _cancel_life_move(world,staff_id,task): return
			world.facts.actors[staff_id].location = {"kind":"outside"}
			space.sync_actor(world,staff_id)
			if staff.get("dismissal_requested",false):
				_finish_dismissal(world,staff_id)
				return
			task.phase = "offsite"
			task.offsite_ticks = 0
			task.required_offsite_ticks = int(staff.sleep_remaining_ticks) if task.kind=="sleep" else 0
			task.sleep_credit_ticks = int(staff.sleep_remaining_ticks) if int(staff.sleep_remaining_ticks)>0 else _ticks(float(content.balance.staff_sleep.sleep_seconds))
			if task.kind=="leave":
				var leave: Dictionary = staff.leave_plan
				leave.state = "active"
				leave.actual_start_tick = world.sim_tick
				leave.end_tick = world.sim_tick+int(leave.days)*WorldState.TICKS_PER_DAY if leave.kind=="voluntary" else -1
			staff.life_reason = "院外带薪休整"
		else:
			_move_target(world,staff_id,task)
	elif task.phase in ["returning","release"]:
		_release_if_clear(world,staff_id)
		var released: bool = str(task.get("facility_id","")).is_empty() and str(task.get("leaving_facility_id","")).is_empty()
		if released and not _return_target(world,staff_id,task): return
		if not _at_target(world,staff_id,task):
			_request_public_target(world,staff_id,task,int(task.floor_id),task.cell,true)
		elif released:
			if not _cancel_life_move(world,staff_id,task): return
			staff.life_task = {"phase":"idle"}
			if not task.kind in ["amenity","doctor_visit"]: staff.last_rest_end_tick = world.sim_tick
			staff.block_new_work = bool(staff.rest_obligation) or int(staff.sleep_remaining_ticks)>0
			world.fact_record_changed("staff_availability",str(staff.id))
			if task.kind=="leave":
				staff.leave_plan = {}
			staff.life_reason = "生活服务结束，按当前班表返岗" if task.kind in ["amenity","doctor_visit"] else "休息结束，按当前班表返岗"

func _finish_dismissal(world: WorldState, staff_id: String) -> void:
	var staff: Dictionary = world.facts.staff[staff_id]
	if not finance.settle_departure(world,staff_id).accepted: return
	development.staff_departed(world,staff_id)
	staff.block_new_work = true
	staff.erase("dismissal_requested")
	staff.leave_plan = {}
	staff.life_task = {"phase":"idle"}
	staff.life_reason = "已离职，工资已结清"
	personal_beds.sync(world)

func _return_target(world: WorldState, staff_id: String, task: Dictionary) -> bool:
	# The departure point is a preference, not ownership of an old work slot.
	# Do not replace a current job or interrupt a committed transport segment.
	if _busy(world,staff_id) or _other_commitment(world,staff_id): return false
	var actor: Dictionary = world.facts.actors[staff_id]
	if actor.location.kind!="floor": return true
	var movement: Dictionary = world.facts.moves.get(staff_id,{})
	if not movement.is_empty() and (int(movement.target_floor)!=int(task.floor_id) or movement.target_cell!=task.cell): return false
	var target: Vector2 = Vector2(float(task.cell[0]),float(task.cell[1]))
	var usable: bool = space.static_reason(world,actor,int(task.floor_id),Vector2i(roundi(target.x),roundi(target.y))).is_empty() and space._dynamic_clear(world,staff_id,int(task.floor_id),space._actor_rect(actor,target))
	if usable and (not movement.has("route_failure") or space.movement_failure(world,staff_id).is_empty()): return true
	# Only this task's ground move may be cancelled. cancel_ground_move also
	# protects pending lift handoffs and the body's physical support exit.
	if not movement.is_empty():
		if not _owns_public_move(world,staff_id,task) or not space.cancel_ground_move(world,staff_id): return false
	# The current area and nearby public ground are safe return options after
	# the physical support is released.
	var area: Dictionary = space.public_areas.current_area(world,staff_id)
	var point: Dictionary = space.public_areas.waiting_point(world,staff_id,area)
	if point.is_empty(): point = space.public_areas.nearby_waiting_point(world,staff_id)
	if point.is_empty():
		world.facts.staff[staff_id].life_reason = "原返回位置不可用，等待真实可达的安全返岗位置"
		return false
	task.floor_id = point.floor_id
	task.cell = point.cell.duplicate()
	return true

func _reserve(world: WorldState, staff_id: String, task: Dictionary, selection: Dictionary) -> bool:
	var facility_id: String = str(selection.facility_id)
	if world.facts.staff_life.reservations.has(facility_id) or _patient_occupies(world,facility_id):
		return false
	var reason: String = space.reserve_facility(world,facility_id,staff_id,staff_id)
	if not reason.is_empty():
		world.facts.staff[staff_id].life_reason = reason
		return false
	var layout: Dictionary = space.facility_layout(world,facility_id)
	var target: Array = layout.patient_cell
	if not space.at(world,staff_id,int(layout.floor_id),target):
		var route: Dictionary = space.route_cost(world,staff_id,int(layout.floor_id),target)
		if not route.ok:
			world.facts.staff[staff_id].life_reason = route.get("reason","休息位置路线暂不可用")
			return false
	task.facility_id = facility_id
	task.floor_id = layout.floor_id
	task.cell = target.duplicate()
	task.phase = "travel"
	world.facts.staff_life.reservations[facility_id] = {"id":task.id,"kind":task.kind,"staff_ids":[staff_id],"state":"reserved","remaining_ticks":int(world.facts.staff[staff_id].sleep_remaining_ticks) if task.kind=="sleep" else 0}
	if task.has("public_purpose"): space.public_areas.changed(world)
	_move_target(world,staff_id,task)
	return true

func _select_facility(world: WorldState, staff_id: String, kind: String) -> Dictionary:
	var best: Dictionary = {}
	var best_travel: float = INF
	var staff: Dictionary = world.facts.staff[staff_id]
	# Each candidate has its own immutable adaptation projection. The space
	# caches compare world identity and captured geometry before sharing graphs.
	var candidate_space: HospitalSpace
	var occupied: Dictionary = {}
	var candidates: Array = []
	if kind=="sleep":
		var own_bed: String = personal_beds.bed_for(world,staff_id)
		if not own_bed.is_empty(): candidates = [own_bed]
	elif kind=="rest":
		var task: Dictionary = staff.life_task
		if task.get("public_purpose","")=="rest": candidates = space.room_use.facilities(world,str(task.area.room_id),REST_SEATS)
		else:
			for definition_id: String in REST_SEATS: candidates.append_array(world.facility_ids(definition_id))
	else: candidates = world.ids("facilities")
	candidates.sort()
	for id: String in candidates:
		if not world.facts.facilities.has(id): continue
		var facility: Dictionary = world.facts.facilities[id]
		if kind=="sleep" and facility.definition_id!=str(content.balance.staff_sleep.bed_definition_id):
			continue
		if kind=="rest" and not _is_seat(facility.definition_id):
			continue
		if not _staff_area(world,facility) or HospitalRemodel.blocked(world,id) or facility.failed or world.facts.staff_life.reservations.has(id):
			continue
		if occupied.is_empty(): occupied = _patient_occupancy(world)
		if _patient_occupies(world,id,occupied): continue
		if kind=="rest" and not space.facility_reservation_reason(world,id,staff_id).is_empty(): continue
		var fit: Dictionary = space.facility_quote(world,id,staff_id)
		if not fit.ok:
			continue
		var layout: Dictionary = space.facility_layout(world,id)
		var target: Array = fit.get("patient_cell",layout.patient_cell)
		var candidate: WorldState = world
		var route: Dictionary
		if kind=="rest":
			# Fixed public furniture changes no structural navigation geometry.
			# Actual body/use-space permission is still checked by the fit above.
			route = space.route_cost(world,staff_id,int(layout.floor_id),target)
		else:
			candidate = _adapted_candidate(world,id,fit,staff_id)
			if candidate_space==null:
				candidate_space = HospitalSpace.new(content)
				candidate_space._navigation = _facility_navigation
			route = candidate_space.route_cost(candidate,staff_id,int(layout.floor_id),target)
		if not route.ok: continue
		if kind=="sleep":
			var origin: Dictionary = world.facts.actors[staff_id].location
			candidate.facts.actors[staff_id].location = {"kind":"floor","floor_id":layout.floor_id,"cell":target.duplicate(),"height_m":0.0}
			var back: Dictionary = candidate_space.route_cost(candidate,staff_id,int(origin.get("floor_id",layout.floor_id)),origin.get("cell",target))
			if not back.ok: continue
		var travel: float = _route_ticks(route)
		if travel<best_travel:
			best_travel = travel
			best = {"facility_id":id,"floor_id":layout.floor_id,"cell":target}
	return best

func _tea_position(world: WorldState, staff_id: String) -> Dictionary:
	var actor: Dictionary = world.facts.actors[staff_id]
	if actor.location.kind!="floor": return {}
	var floor_id: int = int(actor.location.floor_id)
	var task: Dictionary = world.facts.staff[staff_id].life_task
	var reference: Dictionary = task.get("area",{}) if task.get("public_purpose","")=="rest" else {}
	var rooms: Array = space.room_use.rooms(world,"core:rest") if reference.is_empty() else [reference.room_id]
	for room_id: String in rooms:
		if room_id in task.get("excluded_rooms",[]): continue
		var room: Dictionary = world.facts.rooms[room_id]
		if int(room.floor_id)!=floor_id or not room.get("open_intent",true) or HospitalRemodel.blocked(world,room_id): continue
		if space.room_contains(room,space.body_rectangle(actor)) and space.public_areas.safe_wait(world,staff_id,floor_id,actor.location.cell):
			return {"floor_id":floor_id,"cell":actor.location.cell.duplicate(),"travel_ticks":0}
		for cell: Array in space.room_use.standing_cells(world,room_id):
			if not space.room_contains(room,space._actor_rect(actor,ConvoyTrail.point(cell))) or not space.public_areas.safe_wait(world,staff_id,floor_id,cell): continue
			var route: Dictionary = space.travel_quote(world,staff_id,floor_id,cell)
			if route.ok: return {"floor_id":floor_id,"cell":cell,"travel_ticks":int(route.travel_ticks)}
	return {}

func _public_entry(world: WorldState, staff_id: String, area: Dictionary, _task: Dictionary, selected: Dictionary = {}) -> Dictionary:
	if not selected.is_empty(): return selected
	return space.public_areas.arrival_point(world,staff_id,area)

func _public_wait_safety(world: WorldState, staff_id: String, area: Dictionary) -> void:
	var actor: Dictionary = world.facts.actors[staff_id]
	if actor.location.kind!="floor" or world.facts.moves.has(staff_id) or space.public_areas.safe_wait(world,staff_id,int(actor.location.floor_id),actor.location.cell): return
	var point: Dictionary = space.public_areas.waiting_point(world,staff_id,area)
	if point.is_empty(): return
	var task: Dictionary = world.facts.staff[staff_id].life_task
	task.floor_id = point.floor_id
	task.cell = point.cell
	_move_target(world,staff_id,task)

func _dispatch_public_rest(world: WorldState, staff_id: String) -> void:
	var staff: Dictionary = world.facts.staff[staff_id]
	var task: Dictionary = staff.life_task
	var actor: Dictionary = world.facts.actors[staff_id]
	var failed: Dictionary = space.movement_failure(world,staff_id)
	if world.facts.moves.has(staff_id) and _owns_public_move(world,staff_id,task) and failed.is_empty(): return
	if task.get("tea",false) and task.phase=="local_travel" and failed.is_empty() and _at_target(world,staff_id,task) and space.public_areas.safe_wait(world,staff_id,int(task.floor_id),task.cell):
		task.phase="rest"
		return
	var valid: bool = space.public_areas.area_valid(world,task.area,["core:rest"])
	if not failed.is_empty() or not valid:
		if world.facts.moves.has(staff_id) and (not _owns_public_move(world,staff_id,task) or not space.cancel_ground_move(world,staff_id)): return
		if task.phase=="area_travel" or not valid: task.area = {}; task.arrived_tick = -1
		task.facility_id = ""
		task.erase("tea")
		task.phase = "area_travel" if task.area.is_empty() else "local_wait"
		space.public_areas.changed(world)
	if actor.location.kind!="floor": return
	if task.phase=="area_travel":
		space.public_areas.try_finish_arrival(world,staff_id,task.area,"waiting_seat_id",str(task.id))
	var pending_arrival: bool = world.facts.moves.has(staff_id)
	if pending_arrival and (task.phase!="area_travel" or not _owns_public_move(world,staff_id,task) or not space.public_areas.contains(world,task.area,staff_id)): return
	var selected_point: Dictionary = {}
	if space.public_areas.region(world,task.area).is_empty():
		var selected: Dictionary = space.public_areas.select(world,staff_id,REST_SEATS,["core:rest"],"rest",[],9223372036854775807,{},true,task.get("excluded_rooms",[]))
		if selected.is_empty():
			var tea: Dictionary=_tea_position(world,staff_id)
			if not tea.is_empty():
				task.tea=true; task.floor_id=tea.floor_id; task.cell=tea.cell; task.phase="local_travel"
				_request_public_target(world,staff_id,task,int(task.floor_id),task.cell)
			else:
				_failed_rest[staff_id]=_rest_search_basis(world,staff_id)
				staff.life_task={"phase":"idle"}; staff.block_new_work=false
				world.fact_record_changed("staff_availability",str(staff.id))
				staff.life_reason="休息室没有合法空位，本次尝试结束"
			return
		task.area = selected.area
		task.arrived_tick = -1
		task.floor_id = selected.floor_id
		task.cell = selected.cell
		selected_point = {"floor_id":selected.floor_id,"cell":selected.cell,"travel_ticks":selected.travel_ticks}
		space.public_areas.changed(world)
	if task.phase!="local_travel" and not space.public_areas.contains(world,task.area,staff_id):
		var point: Dictionary = _public_entry(world,staff_id,task.area,task,selected_point)
		if not point.is_empty():
			task.floor_id = point.floor_id
			task.cell = point.cell
			_move_target(world,staff_id,task)
		staff.life_reason = "前往休息区"
		return
	if int(task.arrived_tick)<0 and not pending_arrival and space.public_areas.safe_wait(world,staff_id,int(actor.location.floor_id),actor.location.cell):
		task.arrived_tick = world.sim_tick
		space.public_areas.changed(world)
	# The local target is an intention, not a reservation. Revalidate it at
	# arrival before comparing every other chair again.
	if task.phase=="local_travel":
		if task.get("tea",false):
			if space.public_areas.safe_wait(world,staff_id,int(task.floor_id),task.cell):
				if _at_target(world,staff_id,task): task.phase = "rest"; space.public_areas.changed(world)
				else: _move_target(world,staff_id,task)
				return
		elif not str(task.get("facility_id","")).is_empty():
			var current: String = str(task.facility_id)
			var facility: Dictionary = world.facts.facilities.get(current,{})
			if not facility.is_empty() and _is_seat(facility.definition_id) and _staff_area(world,facility) and not facility.failed and not HospitalRemodel.blocked(world,current) and not world.facts.staff_life.reservations.has(current) and not _patient_occupies(world,current) and space.facility_reservation_reason(world,current,staff_id).is_empty():
				var fit: Dictionary = space.facility_quote(world,current,staff_id)
				if fit.ok:
					var layout: Dictionary = space.facility_layout(world,current)
					task.floor_id = layout.floor_id
					task.cell = fit.get("patient_cell",layout.patient_cell)
					if not _at_target(world,staff_id,task):
						_move_target(world,staff_id,task)
						if world.facts.moves.has(staff_id): return
					elif _reserve(world,staff_id,task,{"facility_id":current}):
						_dispatch_task(world,staff_id)
						return
		task.facility_id = ""
		task.erase("tea")
		space.public_areas.changed(world)
	if not pending_arrival: task.phase = "local_wait"
	# Retry an unavailable room when its occupancy or access changes.
	var dependencies: Dictionary = {}
	if not space.public_areas.should_recheck(world,task,REST_SEATS,[staff_id],dependencies):
		_public_wait_safety(world,staff_id,task.area)
		return
	space.begin_dynamic_route_query(world)
	var choice: Dictionary = _select_facility(world,staff_id,"rest")
	var tea: Dictionary = _tea_position(world,staff_id) if choice.is_empty() else {}
	space.end_route_query()
	if pending_arrival:
		# A concrete local destination replaces this owner's entrance atomically.
		# No candidate (or a failed request) leaves the original walk intact.
		var target: Dictionary = choice if not choice.is_empty() else tea
		if not target.is_empty() and _request_public_target(world,staff_id,task,int(target.floor_id),target.cell,true):
			task.facility_id = str(target.get("facility_id",""))
			task.floor_id = target.floor_id
			task.cell = target.cell
			task.phase = "local_travel"
			if choice.is_empty(): task.tea = true
			else: task.erase("tea")
			space.public_areas.changed(world)
		return
	if not choice.is_empty():
		task.erase("tea")
		task.facility_id = choice.facility_id
		task.floor_id = choice.floor_id
		task.cell = choice.cell
		if not _at_target(world,staff_id,task):
			task.phase = "local_travel"
			space.public_areas.changed(world)
			_move_target(world,staff_id,task)
		elif _reserve(world,staff_id,task,choice): _dispatch_task(world,staff_id)
		else:
			task.facility_id = ""
			space.public_areas.changed(world)
			space.public_areas.remember_wait(world,task,REST_SEATS,[staff_id],dependencies)
		return
	if not tea.is_empty():
		task.facility_id = ""
		task.floor_id = tea.floor_id
		task.cell = tea.cell
		task.tea = true
		if _at_target(world,staff_id,task): task.phase = "rest"; space.public_areas.changed(world)
		else:
			task.phase = "local_travel"
			space.public_areas.changed(world)
			_move_target(world,staff_id,task)
	if task.phase=="local_wait":
		var excluded: Array=task.get_or_add("excluded_rooms",[])
		if not str(task.area.room_id) in excluded: excluded.append(str(task.area.room_id))
		task.area={}; task.phase="area_travel"
	staff.life_reason = "员工区清醒休息" if task.phase=="rest" else "本区等待休息位置"

func _go_outside(world: WorldState, staff_id: String) -> void:
	var task: Dictionary = world.facts.staff[staff_id].life_task
	var entry: Dictionary = _entry(world)
	task.phase = "exiting"
	task.floor_id = entry.floor_id
	task.cell = entry.cell.duplicate()
	world.facts.staff[staff_id].life_reason = "交接完成，正在离院办理离职" if task.kind=="dismissal" else "正在前往医院出口"
	_move_target(world,staff_id,task)

func _return_from_outside(world: WorldState, staff_id: String) -> void:
	var actor: Dictionary = world.facts.actors[staff_id]
	var entry: Dictionary = _entry(world)
	# Crossing the entrance is the sole re-entry point after actual offsite rest.
	if not space.static_reason(world,actor,int(entry.floor_id),Vector2i(entry.cell[0],entry.cell[1])).is_empty():
		world.facts.staff[staff_id].life_reason = "返院入口受阻，保留已完成的休整"
		return
	var arriving: Dictionary = actor.duplicate()
	arriving.location = {"kind":"floor","floor_id":entry.floor_id,"cell":entry.cell.duplicate(),"height_m":0.0}
	var bounds: Rect2 = space.body_rectangle(arriving)
	if space.intersects_actor_body(world,int(entry.floor_id),bounds,staff_id):
		world.facts.staff[staff_id].life_reason = "返院入口正被使用，等待实际空位"
		return
	actor.location = {"kind":"floor","floor_id":entry.floor_id,"cell":entry.cell.duplicate(),"height_m":0.0}
	space.sync_actor(world,staff_id)
	_begin_return(world,staff_id)

func _begin_return(world: WorldState, staff_id: String) -> void:
	var staff: Dictionary = world.facts.staff[staff_id]
	var task: Dictionary = staff.life_task
	space.public_areas.leave_queue(world,task)
	var actor: Dictionary = world.facts.actors[staff_id]
	if actor.get("posture","")=="seated":
		actor.posture = "standing"
		actor.erase("support_facility_id")
		space.sync_actor(world,staff_id)
	task.phase = "returning"
	world.fact_record_changed("staff_availability",staff_id)
	if task.has("public_purpose"): space.public_areas.changed(world)
	if task.kind=="rest" and float(staff.energy)>=float(content.balance.schedule.compensatory_rest_target_energy) and int(staff.get("rest_debt_ticks",0))==0:
		staff.rest_obligation = false
	var return_location: Dictionary = task.return_location
	var entry: Dictionary = _entry(world)
	task.floor_id = return_location.get("floor_id",entry.floor_id)
	task.cell = return_location.get("cell",entry.cell).duplicate()
	_move_target(world,staff_id,task)

func _interrupt(world: WorldState, staff_id: String) -> void:
	var staff: Dictionary = world.facts.staff[staff_id]
	var task: Dictionary = staff.life_task
	var facility_id: String = str(task.get("facility_id",""))
	if waiting_recreation(staff):
		var leader: Dictionary = world.facts.staff[task.group_leader_id].life_task
		for member: String in leader.staff_ids: _begin_return(world,member)
	elif task.kind=="recreation" and world.facts.staff_life.reservations.has(facility_id):
		var reservation: Dictionary = world.facts.staff_life.reservations[facility_id]
		reservation.state = "releasing"
		for participant_id: String in reservation.staff_ids:
			_begin_return(world,participant_id)
	else:
		_begin_return(world,staff_id)
	staff.life_reason = "安全离位，睡眠与补休余量保留"

static func waiting_recreation(staff: Dictionary) -> bool:
	var task: Dictionary = staff.get("life_task",{})
	return task.get("kind","")=="recreation" and task.get("group_leader_id","")!="" and task.get("phase","") in ["area_travel","local_wait","local_travel","manual_wait"]

static func work_window(staff: Dictionary) -> bool:
	return staff.get("life_task",{}).get("phase","idle")=="idle" or waiting_recreation(staff)

static func yield_for_work(world: WorldState, database: HospitalContent, geometry: HospitalSpace, staff_ids: Array) -> bool:
	var interrupted: bool = false
	var service: HospitalStaffWellbeing
	for staff_id: String in staff_ids:
		if not waiting_recreation(world.facts.staff[staff_id]): continue
		if service==null: service = HospitalStaffWellbeing.new(database,geometry)
		service._interrupt(world,staff_id)
		interrupted = true
	return interrupted

func _release_if_clear(world: WorldState, staff_id: String) -> void:
	var task: Dictionary = world.facts.staff[staff_id].life_task
	var id: String = str(task.get("facility_id",""))
	if id.is_empty():
		return
	if world.facts.facilities.has(id) and space.overlaps_facility(world,staff_id,id):
		return
	task.facility_id = ""
	if world.facts.staff_life.reservations.has(id):
		var reservation: Dictionary = world.facts.staff_life.reservations[id]
		reservation.staff_ids.erase(staff_id)
		if reservation.staff_ids.is_empty():
			world.facts.staff_life.reservations.erase(id)
	space.public_areas.changed(world)

func _can_recreate(world: WorldState, staff_id: String) -> bool:
	if not world.facts.staff.has(staff_id):
		return false
	var staff: Dictionary = world.facts.staff[staff_id]
	var minimum_stress: int = roundi(float(content.balance.wellbeing.recreation_min_stress)*1000)
	if not _recreation_window(world,staff,minimum_stress): return false
	if not staff.get("leave_plan",{}).is_empty() or _busy(world,staff_id) or _other_commitment(world,staff_id) or _ward_responsibility(world,staff_id) or staff.get("supply_strike",false):
		return false
	return _recreation_count(world)<int(world.facts.staff_life.settings.maximum_recreation)

func _recreation_window(world: WorldState, staff: Dictionary, minimum_stress: int) -> bool:
	if int(staff.stress_milli)<minimum_stress: return false
	var task: Dictionary = staff.life_task
	if staff.get("departed",false) or not task.phase in ["idle","rest"]: return false
	var rest_window: bool = task.phase=="rest" or not staff.get("on_shift",true)
	var idle_window: bool = staff.role!="doctor" and staff.get("dispatch_idle",false) and int(staff.get("dispatch_idle_tick",-1))==world.sim_tick
	if not (rest_window or idle_window): return false
	if float(staff.energy)<=float(content.balance.wellbeing.recreation_max_energy_priority) or int(staff.get("rest_debt_ticks",0))>0 or int(staff.sleep_remaining_ticks)>0 or int(staff.awake_ticks)>=_ticks(float(content.balance.staff_sleep.awake_limit_seconds)):
		return false
	var allowed: Array = world.facts.staff_life.settings.roles
	if not allowed.is_empty() and not staff.role in allowed:
		return false
	if int(staff.recreation_count)>=int(content.balance.wellbeing.recreation_max_per_day) or world.sim_tick<int(staff.recreation_cooldown_tick):
		return false
	return true

func _recreation(world: WorldState, ids: Array, preferred: String) -> CommandResult:
	var previous: Dictionary = _dispatch_view
	if _dispatch_view.get("world_id",0)!=world.get_instance_id(): _dispatch_view = _staff_query(world)
	var result: CommandResult = _recreation_in_query(world,ids,preferred)
	_dispatch_view = previous
	return result

func _recreation_in_query(world: WorldState, ids: Array, preferred: String) -> CommandResult:
	if ids.is_empty():
		return _result(world,false,"staff_missing","请选择员工")
	var seen: Dictionary = {}
	for id: Variant in ids:
		if not id is String or seen.has(id) or not _can_recreate(world,id):
			return _result(world,false,"recreation_unavailable","员工当前有工作、睡眠、补休或冷却义务")
		seen[id] = true
	if _recreation_count(world)+ids.size()>int(world.facts.staff_life.settings.maximum_recreation):
		return _result(world,false,"recreation_limit","当前同时娱乐人数已满")
	return _begin_public_recreation(world,ids,preferred)

func _recreation_equipment_quote(world: WorldState, ids: Array, facility_id: String) -> Dictionary:
	var facility: Dictionary = world.facts.facilities.get(facility_id,{})
	if facility.is_empty(): return {}
	var definition: Dictionary = content.definition("staff_recreation_equipment",facility.definition_id)
	if HospitalRemodel.blocked(world,facility_id) or definition.is_empty() or facility.failed or not _staff_area(world,facility) or world.facts.staff_life.reservations.has(facility_id) or not space.facility_reservation_reason(world,facility_id,ids[0]).is_empty() or int(definition.capacity)<ids.size(): return {}
	var partners: Array = ids.slice(1)
	var fit: Dictionary = space.facility_quote(world,facility_id,ids[0],partners)
	if not fit.ok: return {}
	var layout: Dictionary = space.facility_layout(world,facility_id)
	var positions: Array = [fit.get("patient_cell",layout.patient_cell)]
	var operators: Array = fit.get("operator_cells",layout.get("operator_cells",[]))
	for index: int in partners.size():
		if operators.size()<=index: return {}
		positions.append(operators[index])
	for index: int in ids.size():
		if space.at(world,ids[index],int(layout.floor_id),positions[index]): continue
		if not space.can_reach(world,ids[index],int(layout.floor_id),positions[index]): return {}
	return {"facility_id":facility_id,"floor_id":int(layout.floor_id),"positions":positions}

func _begin_public_recreation(world: WorldState, ids: Array, preferred: String) -> CommandResult:
	for id: String in ids:
		if world.facts.actors[id].location.kind!="floor":
			return _result(world,false,"no_recreation_slot","成员尚未实际到达楼层")
	var definitions: Array = []
	for definition: Dictionary in content.catalog.staff_recreation_equipment:
		if int(definition.capacity)>=ids.size(): definitions.append(str(definition.id))
	var area: Dictionary = {}
	if not preferred.is_empty():
		var facility: Dictionary = world.facts.facilities.get(preferred,{})
		if facility.is_empty() or not facility.definition_id in definitions or facility.get("failed",false) or not _staff_area(world,facility) or HospitalRemodel.blocked(world,preferred): return _result(world,false,"no_recreation_slot","指定娱乐设施不可用或人数不兼容")
		area = space.public_areas.for_facility(world,preferred)
	else:
		var selected: Dictionary = space.public_areas.select(world,ids[0],definitions,["core:rest"],"recreation",ids)
		area = selected.get("area",{})
	if area.is_empty(): return _result(world,false,"no_recreation_slot","没有兼容且可达的员工娱乐区")
	if not preferred.is_empty() and _manual_recreation_quote(world,ids,preferred).is_empty():
		return _result(world,false,"no_recreation_slot","指定娱乐设施不兼容或缺少合法真实路线")
	var group_id: String = "recreation_"+str(world.sim_tick)+"_"+ids[0]
	for id: String in ids:
		var staff: Dictionary = world.facts.staff[id]
		var previous: Dictionary = staff.life_task
		var leaving: String = str(previous.get("facility_id",""))
		var actor: Dictionary = world.facts.actors[id]
		if actor.get("posture","")=="seated":
			actor.posture = "standing"
			actor.erase("support_facility_id")
			space.sync_actor(world,id)
		staff.life_task = {"id":group_id,"kind":"recreation","phase":"local_wait","facility_id":"","group_leader_id":ids[0],"leaving_facility_id":leaving,"floor_id":actor.location.floor_id,"cell":actor.location.cell.duplicate(),"return_location":previous.get("return_location",actor.location).duplicate(true),"resume_rest":previous.get("kind","")=="rest","offsite_ticks":0,"offsite_sleep_satisfied":false}
		_dispatch_view.recreation[id] = true
		world.fact_record_changed("staff_availability",str(staff.id))
	var leader: Dictionary = world.facts.staff[ids[0]].life_task
	leader.merge({"staff_ids":ids.duplicate(),"actor_id":ids[0],"public_purpose":"recreation","mode":"manual" if not preferred.is_empty() else "auto","manual_facility_id":preferred,"area":area,"arrived_tick":-1,"started_tick":world.sim_tick})
	space.public_areas.changed(world)
	_dispatch_public_recreation(world,ids[0])
	return _result(world,true,"applied","",ids)

func _public_recreation_eligible(world: WorldState, staff_id: String) -> bool:
	var staff: Dictionary = world.facts.staff[staff_id]
	if staff.get("departed",false) or float(staff.energy)<=float(content.balance.wellbeing.recreation_max_energy_priority) or int(staff.stress_milli)<roundi(float(content.balance.wellbeing.recreation_min_stress)*1000): return false
	if int(staff.get("rest_debt_ticks",0))>0 or int(staff.sleep_remaining_ticks)>0 or int(staff.awake_ticks)>=_ticks(float(content.balance.staff_sleep.awake_limit_seconds)): return false
	if not staff.get("leave_plan",{}).is_empty() or _busy(world,staff_id) or _other_commitment(world,staff_id) or _ward_responsibility(world,staff_id) or staff.get("supply_strike",false): return false
	if not world.facts.staff_life.settings.roles.is_empty() and not staff.role in world.facts.staff_life.settings.roles: return false
	if _recreation_count(world)>int(world.facts.staff_life.settings.maximum_recreation): return false
	return int(staff.recreation_count)<int(content.balance.wellbeing.recreation_max_per_day) and world.sim_tick>=int(staff.recreation_cooldown_tick)

func _manual_recreation_quote(world: WorldState, ids: Array, facility_id: String) -> Dictionary:
	var facts: Dictionary = world.facts.duplicate()
	facts.actors = world.facts.actors.duplicate()
	facts.adaptations = world.facts.adaptations.duplicate()
	facts.staff_life = world.facts.staff_life.duplicate()
	facts.staff_life.reservations = world.facts.staff_life.reservations.duplicate()
	var candidate: WorldState = WorldState.new(facts)
	var previous: Dictionary = candidate.facts.staff_life.reservations.get(facility_id,{})
	var displaced: Dictionary = {}
	for other: String in previous.get("staff_ids",[]):
		if not other in ids: displaced[other] = true
	for actor: Dictionary in candidate.facts.actors.values():
		if actor.get("support_facility_id","")==facility_id and not actor.id in ids:
			displaced[actor.id] = true
	for actor_id: String in displaced:
		var actor: Dictionary = world.facts.actors[actor_id].duplicate()
		actor.location = {"kind":"outside"}
		if actor.get("support_facility_id","")==facility_id: actor.erase("support_facility_id")
		candidate.put("actors",actor_id,actor)
	candidate.facts.staff_life.reservations.erase(facility_id)
	candidate.erase("adaptations",facility_id)
	space.prepare_projection(world,candidate,[facility_id])
	space.begin_route_query(candidate,{},false)
	var result: Dictionary = _recreation_equipment_quote(candidate,ids,facility_id)
	space.end_route_query()
	return result

func _dispatch_public_recreation(world: WorldState, leader_id: String) -> void:
	var leader: Dictionary = world.facts.staff[leader_id].life_task
	var ids: Array = leader.staff_ids
	for id: String in ids:
		_release_previous_seat(world,id)
		if not _public_recreation_eligible(world,id):
			for member: String in ids: _begin_return(world,member)
			return
	for id: String in ids:
		if world.facts.actors[id].location.kind!="floor": return
		if world.facts.moves.has(id) and _owns_public_move(world,id,world.facts.staff[id].life_task) and space.movement_failure(world,id).is_empty(): return
	var area_valid: bool = space.public_areas.area_valid(world,leader.area,["core:rest"])
	var failed: bool = false
	for id: String in ids:
		if not space.movement_failure(world,id).is_empty(): failed = true; break
	if not area_valid or failed:
		for id: String in ids:
			if world.facts.moves.has(id) and not _owns_public_move(world,id,world.facts.staff[id].life_task): return
		for id: String in ids:
			if world.facts.moves.has(id) and not space.cancel_ground_move(world,id): return
		if leader.mode=="manual":
			for member: String in ids: _begin_return(world,member)
			return
		space.public_areas.leave_queue(world,leader)
		if not area_valid or leader.phase=="area_travel": leader.area = {}; leader.arrived_tick = -1
		leader.facility_id = ""
		leader.phase = "area_travel" if leader.area.is_empty() else "local_wait"
		space.public_areas.changed(world)
	var definitions: Array = []
	for definition: Dictionary in content.catalog.staff_recreation_equipment:
		if int(definition.capacity)>=ids.size(): definitions.append(str(definition.id))
	if leader.mode=="manual" and (not world.facts.facilities.has(leader.manual_facility_id) or world.facts.facilities[leader.manual_facility_id].get("failed",false) or HospitalRemodel.blocked(world,leader.manual_facility_id)):
		for member: String in ids: _begin_return(world,member)
		return
	if space.public_areas.region(world,leader.area).is_empty() or space.public_areas.facilities(world,leader.area,definitions).is_empty() or (space.public_areas.contains(world,leader.area,leader_id) and not space.public_areas.compatible_geometry(world,leader.area,definitions,ids)):
		if leader.mode=="manual":
			for member: String in ids: _begin_return(world,member)
			return
		var selected: Dictionary = space.public_areas.select(world,leader_id,definitions,["core:rest"],"recreation",ids)
		if selected.is_empty():
			for member: String in ids: _begin_return(world,member)
			return
		leader.area = selected.area
		leader.arrived_tick = -1
		leader.facility_id = ""
		space.public_areas.leave_queue(world,leader)
		space.public_areas.changed(world)
	leader.phase = "manual_wait" if leader.mode=="manual" else "local_wait"
	var fixtures: Array = space.public_areas.facilities(world,leader.area,definitions)
	if leader.mode=="manual": fixtures = [leader.manual_facility_id] if leader.manual_facility_id in fixtures else []
	var walk: Callable = func(id: String,floor: int,cell: Array) -> void:
		_request_public_target(world,id,world.facts.staff[id].life_task,floor,cell)
	if not space.public_areas.wait_in_queue(world,leader,fixtures,walk): return
	if int(leader.arrived_tick)<0: leader.arrived_tick=world.sim_tick
	var facility_id: String=leader.queue_facility_id
	if not space.public_areas.is_service_head(world,leader,facility_id): return
	if not space.public_areas.should_recheck(world,leader,definitions,ids): return
	space.begin_route_query(world,{},false)
	var choice: Dictionary=_recreation_equipment_quote(world,ids,facility_id)
	space.end_route_query()
	if choice.is_empty():
		space.public_areas.remember_wait(world,leader,definitions,ids)
		for id: String in ids: world.facts.staff[id].life_reason = "等待指定设施" if leader.mode=="manual" else "本区等待娱乐设施"
		return
	var all_present: bool = true
	for index: int in ids.size():
		var task: Dictionary = world.facts.staff[ids[index]].life_task
		task.facility_id = choice.facility_id
		task.floor_id = choice.floor_id
		task.cell = choice.positions[index]
		if not _at_target(world,ids[index],task) or world.facts.moves.has(ids[index]):
			all_present = false
			task.phase = "local_travel"
			_move_target(world,ids[index],task)
	if not all_present:
		leader.phase = "local_travel"
		space.public_areas.changed(world)
		return
	var reason: String = space.reserve_facility(world,choice.facility_id,ids[0],ids[0],ids.slice(1))
	if not reason.is_empty(): return
	space.public_areas.leave_queue(world,leader)
	world.facts.staff_life.reservations[choice.facility_id] = {"id":leader.id,"kind":"recreation","staff_ids":ids.duplicate(),"state":"working","remaining_ticks":_ticks(float(content.balance.wellbeing.recreation_seconds)),"positions":choice.positions}
	for id: String in ids:
		var staff: Dictionary = world.facts.staff[id]
		staff.life_task.phase = "recreation"
		staff.block_new_work = true
		world.fact_record_changed("staff_availability",str(staff.id))
		staff.recreation_count += 1
		staff.recreation_cooldown_tick = world.sim_tick+_ticks(float(content.balance.wellbeing.recreation_cooldown_seconds))
		staff.last_recreation_tick = world.sim_tick
	space.public_areas.changed(world)

func _release_previous_seat(world: WorldState, staff_id: String) -> void:
	var task: Dictionary = world.facts.staff[staff_id].life_task
	var id: String = str(task.get("leaving_facility_id",""))
	if id.is_empty() or world.facts.facilities.has(id) and space.overlaps_facility(world,staff_id,id): return
	if world.facts.staff_life.reservations.has(id):
		var reservation: Dictionary = world.facts.staff_life.reservations[id]
		reservation.staff_ids.erase(staff_id)
		if reservation.staff_ids.is_empty(): world.facts.staff_life.reservations.erase(id)
		space.public_areas.changed(world)
	task.erase("leaving_facility_id")

func _adapted_candidate(world: WorldState, facility_id: String, fit: Dictionary, actor_id: String) -> WorldState:
	var facts: Dictionary = world.facts.duplicate()
	facts.adaptations = world.facts.adaptations.duplicate()
	facts.actors = world.facts.actors.duplicate()
	facts.actors[actor_id] = world.facts.actors[actor_id].duplicate(true)
	var candidate: WorldState = WorldState.new(facts)
	if not fit.get("unchanged",false):
		var reservation: Dictionary = fit.duplicate(true)
		reservation.erase("ok")
		reservation.owner_id = "life_preview"
		candidate.put("adaptations",facility_id,reservation)
	return candidate

func _lie_down(world: WorldState, staff_id: String, facility_id: String) -> void:
	var actor: Dictionary = world.facts.actors[staff_id]
	var facility: Dictionary = world.facts.facilities[facility_id]
	actor.posture = "lying"
	actor.support_facility_id = facility_id
	actor.facing = float(facility.get("rotation",0))*PI/2.0
	var anchor: Vector3 = space.support_anchor(world,facility_id)
	var layout: Dictionary = space.facility_layout(world,facility_id)
	var dimensions: Dictionary = content.actor_body(actor)
	var center: float = float(space.clearance(actor))*0.5
	var length: float = float(dimensions.height_m)/HospitalSpace.CELL_METERS
	actor.location.height_m = anchor.y+space.reclined_thickness(actor,anchor.y)*0.5
	actor.location.cell = [float(layout.cell[0])+anchor.x/HospitalSpace.CELL_METERS+length*0.5*sin(float(actor.facing))-center,
		float(layout.cell[1])+anchor.z/HospitalSpace.CELL_METERS+length*0.5*cos(float(actor.facing))-center]
	if facility.definition_id=="core:FUR06":
		actor.facing+=PI/2.0
		var local: Rect2=space._actor_rect(actor,Vector2.ZERO)
		var position: Vector2=BuildGeometry.rectangle(facility).get_center()-local.get_center()
		actor.location.cell=[position.x,position.y]
	space.sync_actor(world,staff_id)

func _integral(world: WorldState, staff: Dictionary, energy_rate: float, fatigue_rate: float, stress_rate: float) -> void:
	var prior_energy: float=float(staff.energy)
	var prior_fatigue: float=float(staff.fatigue)
	staff.energy = clampf(float(staff.energy)+energy_rate*WorldState.TICK_SECONDS,0.0,100.0)
	if staff.role=="doctor":
		staff.fatigue = clampf(float(staff.fatigue)+fatigue_rate*WorldState.TICK_SECONDS,0.0,100.0)
	if float(staff.energy)!=prior_energy or float(staff.fatigue)!=prior_fatigue:
		# Bed priority uses exact energy. Clinical destination eligibility only
		# changes at the original energy/fatigue boundaries.
		world.fact_record_changed("staff_vitals",str(staff.id))
		var fatigue_limit: float = float(content.balance.wellbeing.fatigue_stop_new_work)
		if (prior_energy>15.0)!=(float(staff.energy)>15.0) or (staff.role=="doctor" and (prior_fatigue<fatigue_limit)!=(float(staff.fatigue)<fatigue_limit)):
			world.fact_record_changed("staff_availability",str(staff.id))
	# Fractional milli-points survive ticks instead of rounding every sample up.
	var stress_delta: float = stress_rate*1000.0*WorldState.TICK_SECONDS+float(staff.stress_credit)
	var whole: int = int(stress_delta)
	staff.stress_credit = stress_delta-whole
	staff.stress_milli = clampi(int(staff.stress_milli)+whole,0,100000)
	if int(staff.stress_milli) in [0,100000]:
		staff.stress_credit = 0.0

func _recover(world: WorldState, staff: Dictionary, energy_rate: float, fatigue_rate: float, stress_rate: float) -> void:
	_integral(world,staff,energy_rate,-fatigue_rate,-stress_rate)

func _rest_energy_rate(world: WorldState, task: Dictionary) -> float:
	if str(task.get("facility_id","")).is_empty():
		return float(content.balance.wellbeing.energy_tea_per_second)
	var definition_id: String = str(world.facts.facilities[task.facility_id].definition_id)
	return float(_rest_energy_rates.get(definition_id,content.balance.wellbeing.energy_rest_per_second))

func _rest_stress_rate(world: WorldState, task: Dictionary) -> float:
	if not str(task.get("facility_id","")).is_empty():
		return float(_rest_stress_rates.get(str(world.facts.facilities[task.facility_id].definition_id),content.balance.wellbeing.stress_rest_per_second))
	return float(content.balance.wellbeing.stress_rest_per_second)

func _other_commitment(world: WorldState, staff_id: String) -> bool:
	var staff: Dictionary = world.facts.staff[staff_id]
	var training_id: String = str(staff.get("training_job_id",""))
	if not training_id.is_empty() and world.facts.get("training_jobs",{}).get(training_id,{}).get("state","")=="working":
		return true
	if _dispatch_view.get("world_id",0)==world.get_instance_id(): return _dispatch_view.handoffs.has(staff_id)
	for handoff: Dictionary in world.facts.get("staff_schedule",{}).get("handoffs",{}).values():
		if handoff.get("new_id","")==staff_id:
			return true
	return false

func _ward_responsibility(world: WorldState, staff_id: String) -> bool:
	if _dispatch_view.get("world_id",0)==world.get_instance_id(): return _dispatch_view.ward.has(staff_id)
	for stay: Dictionary in world.facts.ward_stays.values():
		if stay.get("nurse_id","")==staff_id and not stay.get("phase","") in ["release_wait","complete"]:
			return true
	return false

func _patient_occupancy(world: WorldState) -> Dictionary:
	# Patient intents are shared inside one selection. Actual supported bodies
	# remain a live per-facility query in _patient_occupies.
	var result: Dictionary = {"blocked":{}}
	for seat: Dictionary in world.facts.get("waiting_life",{}).get("seats",{}).values():
		if not seat.has("public_purpose") or seat.phase=="seated": result.blocked[str(seat.get("facility_id",""))] = true
	for need: Dictionary in world.facts.get("waiting_life",{}).get("needs",{}).values():
		if not need.has("public_purpose") or need.phase in ["using","returning"]: result.blocked[str(need.get("facility_id",""))] = true
	return result

func _patient_occupies(world: WorldState, facility_id: String, view: Dictionary = {}) -> bool:
	if view.is_empty(): view = _patient_occupancy(world)
	if view.blocked.has(facility_id): return true
	for actor_id: String in world.support_actor_ids(facility_id):
		if not world.facts.staff.has(actor_id): return true
	return false

func _staff_query(world: WorldState) -> Dictionary:
	var result: Dictionary = {"world_id":world.get_instance_id(),"busy":Development.busy_view(world),"handoffs":{},"ward":{},"gathering":{},"recreation":null}
	for handoff: Dictionary in world.facts.get("staff_schedule",{}).get("handoffs",{}).values(): result.handoffs[str(handoff.get("new_id",""))] = true
	for preparation: Dictionary in world.facts.preparations.values():
		for id: String in preparation.staff_ids: result.gathering[id]=true
		result.gathering[str(preparation.get("nurse_id",""))]=true
	for held: Dictionary in world.facts.adaptations.values():
		if not world.facts.tickets.has(str(held.get("owner_id",""))): continue
		for id: String in held.get("staff_ids",[]): result.gathering[id]=true
	for stay: Dictionary in world.facts.ward_stays.values():
		if not stay.get("phase","") in ["release_wait","complete"]: result.ward[str(stay.get("nurse_id",""))] = true
	return result

func _busy(world: WorldState, staff_id: String) -> bool:
	return Development.safe_busy(world,staff_id,_dispatch_view.get("busy",{}))

func _staff_area(world: WorldState, facility: Dictionary) -> bool:
	var room: Dictionary=world.facts.rooms.get(facility.get("room_id",""),{})
	if not room.get("structure_valid",true) or not room.get("open_intent",true): return false
	return _is_dormitory(room) if facility.definition_id=="core:SE04" else _is_staff_room(room)

static func _is_staff_room(room: Dictionary) -> bool:
	return str(room.get("kind",""))=="core:rest"

static func _is_dormitory(room: Dictionary) -> bool:
	return str(room.get("kind",""))=="core:dormitory"

func _dispatch_public_sleep(world: WorldState, staff_id: String) -> void:
	var staff: Dictionary=world.facts.staff[staff_id]
	var task: Dictionary=staff.life_task
	var actor: Dictionary=world.facts.actors[staff_id]
	if actor.location.kind!="floor": return
	var move: Dictionary=world.facts.moves.get(staff_id,{})
	if not move.is_empty():
		if not _owns_public_move(world,staff_id,task): return
		if space.movement_failure(world,staff_id).is_empty(): return
		if not space.cancel_ground_move(world,staff_id): return
		task.area={}; task.facility_id=""; task.phase="area_travel"
	if space.public_areas.region(world,task.area).is_empty():
		var selected: Dictionary=space.public_areas.select(world,staff_id,["core:FUR06"],["core:rest"],"sleep",[],9223372036854775807,{},false,task.get("excluded_rooms",[]))
		if selected.is_empty():
			_failed_sleep[staff_id]=_sleep_search_basis(world,staff_id)
			var original: Dictionary=task.return_location
			var visited_room: bool = int(task.get("arrived_tick",-1))>=0 or not task.get("excluded_rooms",[]).is_empty()
			if visited_room and (original.get("kind","")!="floor" or not space.at(world,staff_id,int(original.floor_id),original.cell)):
				_begin_return(world,staff_id)
			else:
				staff.life_task={"phase":"idle"}
				staff.block_new_work=false
			world.fact_record_changed("staff_availability",str(staff.id))
			staff.life_reason="没有可用个人床或休息室沙发，本次不睡"
			return
		task.area=selected.area; task.floor_id=selected.floor_id; task.cell=selected.cell; task.arrived_tick=-1
		if not selected.inside:
			_request_public_target(world,staff_id,task,int(task.floor_id),task.cell)
			if world.facts.moves.has(staff_id): return
	if not space.public_areas.contains(world,task.area,staff_id):
		var entry: Dictionary=space.public_areas.arrival_point(world,staff_id,task.area,HospitalTransit.MAX_TICK,true)
		if not entry.is_empty(): _request_public_target(world,staff_id,task,int(entry.floor_id),entry.cell)
		return
	if int(task.arrived_tick)<0: task.arrived_tick=world.sim_tick
	if not str(task.get("facility_id","")).is_empty():
		var current: String=str(task.facility_id)
		var facility: Dictionary=world.facts.facilities.get(current,{})
		if not facility.is_empty() and not facility.failed and space.at(world,staff_id,int(facility.floor_id),space.facility_layout(world,current).patient_cell) and _reserve(world,staff_id,task,{"facility_id":current}):
			_dispatch_task(world,staff_id)
			return
		task.facility_id=""
	for id: String in space.public_areas.facilities(world,task.area,["core:FUR06"]):
		if world.facts.staff_life.reservations.has(id) or _patient_occupies(world,id): continue
		if not _sofa_sleep_fits(world,staff_id,id): continue
		var fit: Dictionary=space.facility_quote(world,id,staff_id)
		if not fit.ok: continue
		var layout: Dictionary=space.facility_layout(world,id)
		task.facility_id=id; task.floor_id=layout.floor_id; task.cell=fit.get("patient_cell",layout.patient_cell)
		if space.at(world,staff_id,int(task.floor_id),task.cell):
			if _reserve(world,staff_id,task,{"facility_id":id}): _dispatch_task(world,staff_id); return
		else:
			task.phase="local_travel"
			_request_public_target(world,staff_id,task,int(task.floor_id),task.cell)
			if world.facts.moves.has(staff_id): return
	var excluded: Array=task.get_or_add("excluded_rooms",[])
	if not str(task.area.room_id) in excluded: excluded.append(str(task.area.room_id))
	task.area={}; task.facility_id=""; task.phase="area_travel"
	space.public_areas.changed(world)

func _sofa_sleep_fits(world: WorldState, staff_id: String, facility_id: String) -> bool:
	var actor: Dictionary=world.facts.actors[staff_id].duplicate()
	var facility: Dictionary=world.facts.facilities[facility_id]
	actor.posture="lying"
	actor.facing=(float(facility.get("rotation",0))+1.0)*PI/2.0
	var body: Rect2=space._actor_rect(actor,Vector2.ZERO)
	var base: Rect2=BuildGeometry.rectangle(facility)
	return body.size.x<=base.size.x and body.size.y<=base.size.y

func _sleep_search_due(world: WorldState, staff_id: String) -> bool:
	var previous: Dictionary = _failed_sleep.get(staff_id,{})
	if previous.is_empty() or previous.world_id!=world.get_instance_id():
		# First choose the rest area and walk there before checking its sofa.
		if world.facility_ids("core:FUR06").is_empty():
			var initial: Dictionary = _sleep_search_basis(world,staff_id)
			if initial.facilities.is_empty():
				_failed_sleep[staff_id] = initial
				return false
		return true
	if previous.geometry==world.geometry_revision and world.sim_tick%_ticks(content.balance.patient_behavior.scan_seconds)!=0:
		return false
	var current: Dictionary = _sleep_search_basis(world,staff_id)
	if current.facilities.is_empty():
		_failed_sleep[staff_id] = current
		return false
	return previous!=current

func _sleep_search_basis(world: WorldState, staff_id: String) -> Dictionary:
	var floor_id: int = int(world.facts.actors[staff_id].location.get("floor_id",0))
	var basis: Dictionary = {"world_id":world.get_instance_id(),"geometry":world.geometry_revision,"floor_id":floor_id,"facilities":[],"bodies":[]}
	var candidates: Array = world.facility_ids("core:FUR06").duplicate()
	var bed: String = personal_beds.bed_for(world,staff_id)
	if not bed.is_empty(): candidates.append(bed)
	var rooms: Dictionary = {}
	for id: String in candidates:
		var facility: Dictionary = world.facts.facilities.get(id,{})
		if facility.is_empty() or facility.failed or not _staff_area(world,facility) or HospitalRemodel.blocked(world,id): continue
		if id!=bed and (int(facility.floor_id)!=floor_id or not _sofa_sleep_fits(world,staff_id,id)): continue
		if world.facts.staff_life.reservations.has(id) or _patient_occupies(world,id) or not space.facility_reservation_reason(world,id,staff_id).is_empty(): continue
		basis.facilities.append(id)
		rooms[str(facility.room_id)]=true
	# Only bodies in and around a room with a usable sleep position can change
	# its approach or use space. The searcher's own return is not a vacancy.
	if not rooms.is_empty(): space._ensure_actor_index(world)
	for room_id: String in rooms:
		var room: Dictionary = world.facts.rooms[room_id]
		var bounds: Rect2 = Rect2(float(room.origin[0]),float(room.origin[1]),float(room.size[0]),float(room.size[1])).grow(1.0)
		for actor_id: String in space._actor_index.candidates(int(room.floor_id),bounds):
			if actor_id!=staff_id: basis.bodies.append([actor_id,space._actor_index.record(actor_id).rect])
	return basis

func _rest_search_basis(world: WorldState, staff_id: String) -> Array:
	return [int(world.facts.actors[staff_id].location.get("floor_id",0)),_sleep_basis(world)]

func _sleep_basis(world: WorldState) -> Array:
	space._ensure_actor_index(world)
	# Releasing life members still hold the facility until its actual spatial
	# reservation clears. Those owners publish through the existing versions.
	var revisions: Array=[world.geometry_revision,world.fact_revision("facility_availability"),space._actor_index,space._actor_index.revision,space.reservation_revision]
	if _sleep_basis_world==world.get_instance_id() and is_same(_sleep_basis_facts,world.facts) and _sleep_basis_revisions==revisions: return _sleep_basis_value
	var result: Array=[world.get_instance_id(),world.geometry_revision]
	for id: String in world.facts.staff_life.reservations:
		var reservation: Dictionary=world.facts.staff_life.reservations[id]
		result.append([id,reservation.get("staff_ids",[]),reservation.get("state","")])
	var definitions: Array=REST_SEATS.duplicate()
	definitions.append("core:SE04")
	for definition: String in definitions:
		for id: String in world.facility_ids(definition):
			var facility: Dictionary=world.facts.facilities[id]
			result.append([id,facility.get("failed",false)])
			for actor_id: String in space._actor_index.candidates(int(facility.floor_id),BuildGeometry.rectangle(facility).grow(3.0)):
				result.append([actor_id,space._actor_index.record(actor_id).rect])
	for room_id: String in space.room_use.rooms(world,"core:rest"):
		var room: Dictionary=world.facts.rooms[room_id]
		for actor_id: String in space._actor_index.candidates(int(room.floor_id),Rect2(float(room.origin[0]),float(room.origin[1]),float(room.size[0]),float(room.size[1]))): result.append([actor_id,space._actor_index.record(actor_id).rect])
	_sleep_basis_world=world.get_instance_id(); _sleep_basis_facts=world.facts; _sleep_basis_revisions=revisions; _sleep_basis_value=result
	return result

static func _is_seat(definition_id: String) -> bool:
	return definition_id in REST_SEATS

func _recreation_count(world: WorldState) -> int:
	var participants: Dictionary = {}
	for reservation: Dictionary in world.facts.staff_life.reservations.values():
		if reservation.kind=="recreation":
			for id: String in reservation.staff_ids: participants[id] = true
	var ids: Array
	if _dispatch_view.get("world_id",0)==world.get_instance_id():
		# Discover current participants only when a candidate actually reaches
		# the capacity gate. New starts extend this synchronous query's IDs.
		if _dispatch_view.recreation==null:
			var members: Dictionary = {}
			for id: String in world.ids("staff"):
				if world.facts.staff[id].life_task.get("kind","")=="recreation": members[id] = true
			_dispatch_view.recreation = members
		ids = _dispatch_view.recreation.keys()
	else: ids = world.ids("staff")
	for id: String in ids:
		var staff: Dictionary = world.facts.staff[id]
		var task: Dictionary = staff.life_task
		if task.get("kind","")=="recreation" and task.phase in ["area_travel","local_wait","local_travel","manual_wait"]: participants[staff.id] = true
	return participants.size()

static func _route_ticks(route: Dictionary) -> float:
	return float(route.get("travel_ticks",route.get("estimated_ticks",route.get("path",[]).size())))

static func _entry(world: WorldState) -> Dictionary:
	var entry: Dictionary = world.facts.entry
	return {"floor_id":int(entry.get("floor_id",1)),"cell":entry.get("exit_cell",entry.get("cell",[48,95]))}

func _at_target(world: WorldState, staff_id: String, task: Dictionary) -> bool:
	return not task.get("cell",[]).is_empty() and space.at(world,staff_id,int(task.floor_id),task.cell)

# Reuse the optional-trip marker because HospitalMovement clears it on every
# retarget. A task identifier alone never grants control of a later work trip.
func _owns_public_move(world: WorldState, staff_id: String, task: Dictionary) -> bool:
	var movement: Dictionary = world.facts.moves.get(staff_id,{})
	if movement.is_empty() or movement.get("waiting_seat_id","")!=task.get("id",""): return false
	if movement.has("detour") or movement.has("convoy") or movement.get("members",[staff_id])!=[staff_id]: return false
	var actor: Dictionary = world.facts.actors[staff_id]
	if actor.location.kind!="floor" or actor.get("posture","")=="lying": return false
	var cursor: int = int(movement.cursor)
	return cursor<0 or cursor>=movement.path.size() or movement.path[cursor].kind=="floor"

func _cancel_life_move(world: WorldState, staff_id: String, task: Dictionary) -> bool:
	if world.facts.moves.has(staff_id) and (task.has("public_purpose") or not str(task.get("group_leader_id","")).is_empty() or task.phase in ["returning","release"]) and not _owns_public_move(world,staff_id,task): return false
	return space.cancel_ground_move(world,staff_id)

func _request_public_target(world: WorldState, staff_id: String, task: Dictionary, floor_id: int, cell: Array, replace_arrival: bool = false) -> bool:
	if world.facts.moves.has(staff_id) and (not replace_arrival or not _owns_public_move(world,staff_id,task)): return false
	var previous: Dictionary = world.facts.moves.get(staff_id,{})
	if not previous.is_empty() and int(previous.target_floor)==floor_id and previous.target_cell==cell: return true
	var reason: String = space.request_move(world,staff_id,floor_id,cell)
	var movement: Dictionary = world.facts.moves.get(staff_id,{})
	if not reason.is_empty():
		world.facts.staff[staff_id].life_reason = reason
		return false
	if movement.is_empty() or int(movement.target_floor)!=floor_id or movement.target_cell!=cell: return false
	movement.waiting_seat_id = task.id
	return true

func _move_target(world: WorldState, staff_id: String, task: Dictionary) -> void:
	if not _at_target(world,staff_id,task):
		if task.has("public_purpose") or not str(task.get("group_leader_id","")).is_empty() or task.phase in ["returning","release"]:
			_request_public_target(world,staff_id,task,int(task.floor_id),task.cell,task.phase in ["returning","release","exiting"])
			return
		var reason: String = space.request_move(world,staff_id,int(task.floor_id),task.cell)
		if not reason.is_empty():
			world.facts.staff[staff_id].life_reason = reason

static func _ticks(seconds: float) -> int:
	return ceili(seconds/WorldState.TICK_SECONDS)

func _result(world: WorldState, accepted: bool, code: String, reason: String, changed: Array = []) -> CommandResult:
	return CommandResult.new(accepted,code,reason,changed,world.revision)
