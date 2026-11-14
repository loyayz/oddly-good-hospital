class_name HospitalWaitingLife
extends RefCounted

const PhysicalQueue = preload("res://game/building/physical_queue.gd")
const EMPTY_MAP: Dictionary = {}

const PUBLIC_SEAT_DEFINITIONS: Array[String] = ["core:FUR06","core:FUR09","core:FUR10","core:FUR11","core:FUR12","core:FUR13","core:FUR14","core:FUR15","core:FUR16","core:FUR49","core:FUR50","core:FUR51","core:FUR52","core:AE01"]

const WAITING_ROOM_KINDS: Array[String] = [""]
const PREFERENCE_SAMPLES: Dictionary = {"core:light":"light","core:shade":"shade","core:moist":"moist","core:dry":"dry","core:cool":"cool","core:quiet":"quiet"}

var content: HospitalContent
var space: HospitalSpace
var floor_guidance: HospitalVisitQueues
var environment: RefCounted
var toilets: HospitalToiletQueue

func _init(database: HospitalContent, geometry: HospitalSpace) -> void:
	content = database
	space = geometry
	toilets=HospitalToiletQueue.new(geometry)
	space.facility_vacated.connect(_record_vacated_seat)

func ensure(world: WorldState) -> void:
	if not world.facts.has("waiting_life"):
		world.facts.waiting_life = {"seats":{},"needs":{}}
	toilets.ensure(world)

func need_check_step(world: WorldState) -> bool:
	return world.sim_tick%_ticks(content.balance.patient_behavior.scan_seconds)==0

func roll_need(world: WorldState) -> String:
	var chance: int = int(content.balance.amenity_flow.need_probability_bp)
	var roll: int = world.draw("amenity",20000)
	if roll>=chance*2: return ""
	return "toilet" if roll<chance else "water"

func dispatch(world: WorldState) -> void:
	space.public_areas.begin_wait_observation(world)
	_dispatch_waiting(world)
	space.public_areas.end_wait_observation()

func _dispatch_waiting(world: WorldState) -> void:
	var toilet_rooms_by_body: Dictionary = {}
	var scan_due: bool = need_check_step(world)
	# Clinical dispatch owns admissions. This pass only reads their published status.
	var admitted_visits: Dictionary = {}
	for stay: Dictionary in world.facts.ward_stays.values():
		admitted_visits.get_or_add(stay.visit_id,stay.has("admitted_tick"))
	var visits: Dictionary = world.facts.visits
	var seats: Dictionary = world.facts.waiting_life.seats
	var needs: Dictionary = world.facts.waiting_life.needs
	var tickets: Dictionary = world.facts.tickets
	var actors: Dictionary = world.facts.actors
	var moves: Dictionary = world.facts.moves
	var guidance_visits: Dictionary = floor_guidance.visit_states(world) if floor_guidance!=null else EMPTY_MAP
	for visit_id: String in world.active_visit_ids():
		var visit: Dictionary = visits[visit_id]
		# Actual admission hands the patient to the ward owner. The admission
		# gate has already finished ordinary life work and released its chair.
		# A merely admitting patient still uses the normal called-ticket gate.
		if admitted_visits.get(visit_id,false):
			if seats.has(visit_id): _release_seat(world,visit_id)
			continue
		var need: Variant = needs.get(visit_id)
		if need!=null:
			_dispatch_need(world,visit,need,toilet_rooms_by_body)
			continue
		var ticket: Dictionary = _unpaused_waiting_ticket(tickets,visit)
		if ticket.is_empty():
			if seats.has(visit_id): _release_seat(world,visit_id)
			continue
		var actor: Dictionary = actors[visit.actor_id]
		# A real ride temporarily removes floor presence, not the existing
		# waiting request. Resume the same target after landing; never select
		# a new automatic destination or alter the in-flight move here.
		if actor.location.kind=="transit": continue
		if actor.location.kind!="floor":
			_release_seat(world,visit_id)
			continue
		# Required safety relocation has its own ownership, including when no
		# optional seat intent exists. Revalidate before a pending clinical call.
		var movement: Dictionary = moves.get(visit.actor_id,EMPTY_MAP)
		if movement.get("waiting_safety_visit","")==visit_id:
			if _dispatch_safety_wait(world,visit,movement): continue
			movement = {}
		if ticket.get("service_assigned",false) and int(ticket.get("called_tick",-1))>=0:
			continue
		var guidance: Dictionary = guidance_visits.get(visit_id,EMPTY_MAP)
		var guidance_phase: String = guidance.get("phase","")
		if scan_due and movement.is_empty() and guidance_phase!="working":
			var purpose: String = roll_need(world)
			if not purpose.is_empty():
				_begin_need(world,visit,purpose,toilet_rooms_by_body)
				continue
		if not guidance.is_empty() and guidance_phase!="ready":
			if scan_due and guidance_phase=="wait_desk":
				place_desk_waiter(world,visit)
			continue
		var target: String = guidance.get("target_id","")
		if not target.is_empty():
			if not ticket.get("service_assigned",false) and int(ticket.get("called_tick",-1))<0:
				_dispatch_clinic_wait(world,visit,actor,movement,target)
			continue
		var seat: Dictionary = seats.get(visit_id,EMPTY_MAP)
		if not seat.is_empty():
			_dispatch_public_seat(world,visit,seat)
			continue
		if movement.is_empty():
			# Refresh before the first actual scan, including raw/upstream body
			# changes. Later scans reuse bodies; claims/releases synchronize them.
			# Close every query before committing an intent or facility use.
			space.begin_dynamic_route_query(world)
			var area: Dictionary = space.public_areas.select(world,visit.actor_id,PUBLIC_SEAT_DEFINITIONS,WAITING_ROOM_KINDS,"seat",[],9223372036854775807,{},true)
			space.end_route_query()
			if not area.is_empty():
				var intent: Dictionary = {"id":"seat_"+visit.id,"actor_id":visit.actor_id,"ticket_id":visit.ticket_id,"facility_id":"","public_purpose":"seat","mode":"auto","area":area.area,"phase":"area_travel","continuous_ticks":0,"arrived_tick":-1,"area_travel_ticks":int(area.travel_ticks),"started_tick":world.sim_tick,"floor_id":area.floor_id,"cell":area.cell}
				world.facts.waiting_life.seats[visit.id] = intent
				space.public_areas.changed(world)
				_dispatch_public_seat(world,visit,intent,area)
			else:
				seats[visit.id] = _standing_intent(world,visit)
				visit.waiting_reason = "附近没有可用候诊位"
				_wait_safely(world,visit,{})

func advance(world: WorldState) -> void:
	var vacancies: Dictionary = world.facts.get("waiting_life",{}).get("vacated_seats",{})
	if not vacancies.is_empty():
		world.facts.waiting_life.erase("vacated_seats")
		var chairs: Array = vacancies.keys()
		chairs.sort()
		for id: String in chairs: _offer_vacated_seat(world,id)
	for visit_id: String in world.facts.get("waiting_life",{}).get("seats",{}).keys():
		var seat: Dictionary = world.facts.waiting_life.seats[visit_id]
		if seat.phase!="seated":
			if int(seat.continuous_ticks)!=0: seat.continuous_ticks = 0
			continue
		var visit: Dictionary = world.facts.visits[visit_id]
		var actor: Dictionary = world.facts.actors[visit.actor_id]
		if not _waiting(world,visit) or actor.get("posture","")!="seated" or actor.get("support_facility_id","")!=seat.facility_id or world.facts.moves.has(actor.id):
			seat.continuous_ticks = 0
			continue
		var variant: Dictionary = _chair(world.facts.facilities[seat.facility_id].definition_id)
		if variant.get("effect","")!="patient_calm_once" or visit.get("chair_calm_claimed",false):
			continue
		seat.continuous_ticks += 1
		if int(seat.continuous_ticks)>=_ticks(variant.parameters.continuous_seated_seconds):
			visit.chair_calm_claimed = true
			visit.anger = maxf(0.0,float(visit.anger)-float(variant.parameters.anger_reduction))
	for visit_id: String in world.facts.get("waiting_life",{}).get("needs",{}).keys():
		if _admitted(world,visit_id): continue
		var need: Dictionary = world.facts.waiting_life.needs[visit_id]
		if need.phase in ["using","fallback"]:
			need.remaining_ticks -= 1
			if int(need.remaining_ticks)<=0:
				_complete_need(world,world.facts.visits[visit_id],need)

func dispatch_staff_need(world: WorldState, staff_id: String) -> void:
	var staff: Dictionary=world.facts.staff[staff_id]
	var need: Dictionary=staff.life_task
	var resident: Dictionary={"id":staff_id,"actor_id":staff_id,"waiting_reason":"","personality_id":""}
	space.public_areas.begin_wait_observation(world)
	if need.phase!="using":
		if need.purpose=="toilet": _dispatch_toilet_need(world,resident,need)
		else: _dispatch_public_need(world,resident,need)
	space.public_areas.end_wait_observation()
	staff.life_reason="正在使用公共生活设施" if need.phase=="using" else str(resident.waiting_reason)

func advance_staff_need(world: WorldState, staff_id: String) -> void:
	var need: Dictionary=world.facts.staff[staff_id].life_task
	if need.phase!="using": return
	need.remaining_ticks-=1
	if int(need.remaining_ticks)>0: return
	_complete_need(world,{"id":staff_id,"actor_id":staff_id},need)

func dispatch_actor_need(world: WorldState, actor_id: String, need: Dictionary) -> void:
	var resident: Dictionary={"id":actor_id,"actor_id":actor_id,"waiting_reason":"","personality_id":""}
	space.public_areas.begin_wait_observation(world)
	if not need.phase in ["using","fallback","returning"]:
		if need.purpose=="toilet": _dispatch_toilet_need(world,resident,need)
		else: _dispatch_public_need(world,resident,need)
	space.public_areas.end_wait_observation()
	need.waiting_reason=str(resident.waiting_reason)

func advance_actor_need(world: WorldState, actor_id: String, need: Dictionary) -> void:
	if not need.phase in ["using","fallback"]: return
	need.remaining_ticks-=1
	if int(need.remaining_ticks)<=0: _complete_need(world,{"id":actor_id,"actor_id":actor_id},need)

# Releasing a visitor's task is separate from completing its eight-second use.
# The actual body must first leave the facility/room along the owned movement.
func finish_actor_need(world: WorldState, actor_id: String, need: Dictionary) -> bool:
	var actor: Dictionary=world.facts.actors[actor_id]
	if actor.location.kind!="floor": return false
	var movement: Dictionary=world.facts.moves.get(actor_id,{})
	if not movement.is_empty():
		if movement.get("waiting_need_id","")!=need.id or movement.has("detour") or movement.has("convoy") or movement.get("members",[actor_id])!=[actor_id] or space.movement_failure(world,actor_id).is_empty(): return false
		if not space.cancel_ground_move(world,actor_id): return false
	var facility_id: String=str(need.get("facility_id",""))
	var using_space: bool=not facility_id.is_empty() and space.overlaps_facility(world,actor_id,facility_id)
	if not using_space and space.public_areas.safe_wait(world,actor_id,int(actor.location.floor_id),actor.location.cell):
		need.facility_id=""
		space.public_areas.changed(world)
		return true
	var point: Dictionary=space.public_areas.room_exit_point(world,actor_id)
	if point.is_empty():
		var current: Dictionary=space.public_areas.current_area(world,actor_id)
		if not current.is_empty(): point=space.public_areas.waiting_point(world,actor_id,current)
	if point.is_empty(): return false
	_request_need_move(world,need,actor_id,int(point.floor_id),point.cell)
	return false

# Clinical dispatch calls this only after its resources become available. A life
# service owns its safe eight-second segment and return path; the original ticket
# remains in place throughout. Optional seat travel can be cancelled at safe ground.
func call_patient(world: WorldState, visit_id: String) -> bool:
	if world.facts.waiting_life.needs.has(visit_id):
		return false
	var visit: Dictionary = world.facts.visits[visit_id]
	var ticket: Dictionary = world.facts.tickets.get(visit.get("ticket_id",""),{})
	if not ticket.get("pause_reasons",{}).is_empty(): return false
	if not ticket.is_empty():
		ticket.called_tick = world.sim_tick
	var actor: Dictionary=world.facts.actors[visit.actor_id]
	# A real inpatient has no optional outpatient journey to cancel. Leave its
	# bed support intact; the clinical movement owner creates support_exit.
	if _admitted(world,visit_id) and actor.location.kind=="floor" and not world.facts.moves.has(actor.id) and space.movement._member_owner(world,actor.id).is_empty(): return true
	if world.facts.moves.has(visit.actor_id):
		var seat: Dictionary = world.facts.waiting_life.seats.get(visit_id,{})
		var movement: Dictionary = world.facts.moves[visit.actor_id]
		# Do not cancel another task, a convoy or an unfinished local safety detour.
		# cancel_ground additionally protects actual transit and support departure.
		if seat.is_empty() or movement.get("waiting_seat_id","")!=seat.id or movement.has("detour") or movement.has("convoy") or movement.get("members",[]).size()>1: return false
		if not space.cancel_ground_move(world,visit.actor_id): return false
	# Followers have no own movement record. The movement owner still decides
	# whether this actor is on safe ground and independent of another convoy.
	elif not space.cancel_ground_move(world,visit.actor_id): return false
	_release_seat(world,visit_id)
	return true

func execute(world: WorldState, kind: String, payload: Dictionary) -> CommandResult:
	ensure(world)
	var visit_id: String = str(payload.get("visit_id",""))
	if not world.facts.visits.has(visit_id):
		return _result(world,false,"visit_missing","原就诊不存在")
	var visit: Dictionary = world.facts.visits[visit_id]
	if not _waiting(world,visit) or world.facts.waiting_life.needs.has(visit_id) or world.facts.tickets[visit.ticket_id].get("service_assigned",false) and int(world.facts.tickets[visit.ticket_id].get("called_tick",-1))>=0:
		return _result(world,false,"clinical_priority","当前临床或生活服务须先安全完成")
	if kind=="waiting_select_seat":
		if floor_guidance!=null and not floor_guidance.waiting_allowed(world,visit_id): return _result(world,false,"guidance_required","先完成本次导诊并到达指定目的地")
		var facility_id: String = str(payload.get("facility_id",""))
		if world.facts.moves.has(visit.actor_id):
			return _result(world,false,"movement_in_progress","先完成当前真实移动")
		var quote: Dictionary = _manual_seat_quote(world,visit,facility_id)
		if not quote.ok:
			return _result(world,false,"seat_unavailable",quote.reason)
		_release_seat(world,visit_id)
		var area: Dictionary = space.public_areas.for_facility(world,facility_id)
		if area.is_empty(): return _result(world,false,"seat_unavailable","指定设施没有合法公共使用区域")
		world.facts.waiting_life.seats[visit_id] = {"id":"seat_"+visit_id,"actor_id":visit.actor_id,"ticket_id":visit.ticket_id,"facility_id":"","manual_facility_id":facility_id,"public_purpose":"seat","mode":"manual","area":area,"phase":"area_travel","continuous_ticks":0,"arrived_tick":-1,"area_travel_ticks":0,"started_tick":world.sim_tick,"floor_id":quote.floor_id,"cell":quote.patient_cell}
		space.public_areas.changed(world)
		_dispatch_public_seat(world,visit,world.facts.waiting_life.seats[visit_id],{"floor_id":quote.floor_id,"cell":quote.patient_cell,"manual_target":true})
		return _result(world,true,"applied","",[visit_id,facility_id])
	if kind=="waiting_release_seat":
		_release_seat(world,visit_id)
		if floor_guidance!=null and floor_guidance.waiting_allowed(world,visit_id) and not floor_guidance.target(world,visit_id).is_empty():
			world.facts.waiting_life.seats[visit_id] = _standing_intent(world,visit)
		return _result(world,true,"applied","",[visit_id])
	return _result(world,false,"unknown_command","未知候诊生活操作")

func seat_candidates(world: WorldState, visit_id: String) -> Array:
	var visit: Dictionary = world.facts.visits.get(visit_id,{})
	if visit.is_empty() or not _waiting(world,visit):
		return []
	var facility_ids: Array = []
	var intent: Dictionary = world.facts.get("waiting_life",{}).get("seats",{}).get(visit_id,{})
	if intent.has("public_purpose") and (floor_guidance==null or floor_guidance.target(world,visit_id).is_empty()):
		facility_ids = space.public_areas.facilities(world,intent.get("area",{}),PUBLIC_SEAT_DEFINITIONS)
	else:
		for definition_id: String in PUBLIC_SEAT_DEFINITIONS:
			facility_ids.append_array(world.facility_ids(definition_id))
	facility_ids.sort()
	space.begin_route_query(world,{},space.nominal_query(world))
	if environment!=null: environment.begin_query(world)
	var result: Array = _seat_candidates_in_query(world,visit,facility_ids,intent)
	if environment!=null: environment.end_query()
	space.end_route_query()
	return result

func _seat_candidates_in_query(world: WorldState, visit: Dictionary, facility_ids: Array, intent: Dictionary) -> Array:
	var candidates: Array = []
	var floor_id: int = int(world.facts.actors[visit.actor_id].location.floor_id)
	for facility_id: String in facility_ids:
		var facility: Variant = world.facts.facilities.get(facility_id)
		if facility==null or int(facility.floor_id)!=floor_id or not _public_seat(world,facility): continue
		if not _clinic_seat_allows(world,visit,facility_id): continue
		var quote: Dictionary = _facility_quote(world,visit,facility_id)
		if quote.ok:
			quote.travel_ticks += int(intent.get("area_travel_ticks",0))
			candidates.append({"facility_id":facility_id,"quote":quote})
	if candidates.is_empty():
		return []
	for item: Dictionary in candidates:
		var facility: Dictionary = world.facts.facilities[item.facility_id]
		item.observation = _environment(world,visit.actor_id,int(facility.floor_id),item.quote.patient_cell)
		item.preferred = _preferred(world,visit,facility,item.observation)
	var preferred: Array = candidates.filter(func(item: Dictionary) -> bool: return item.preferred)
	if not preferred.is_empty():
		candidates = preferred
	var highest: float = 0.0
	for candidate: Dictionary in candidates:
		highest = maxf(highest,float(candidate.observation.value))
	candidates = candidates.filter(func(item: Dictionary) -> bool: return float(item.observation.value)>=highest-float(content.balance.seat_choice.environment_tolerance))
	var scored: Array = []
	for item: Dictionary in candidates: scored.append(_score_seat(world,visit,item.facility_id,item.quote,item.observation))
	candidates = scored
	candidates.sort_custom(func(a: Dictionary,b: Dictionary) -> bool:
		if a.score!=b.score: return a.score>b.score
		if a.environment!=b.environment: return a.environment>b.environment
		if a.travel_ticks!=b.travel_ticks: return a.travel_ticks<b.travel_ticks
		return a.facility_id<b.facility_id)
	return candidates

func _clinic_seat_allows(world: WorldState, visit: Dictionary, chair_id: String) -> bool:
	var actor: Dictionary = world.facts.actors[visit.actor_id]
	if actor.location.kind!="floor" or int(actor.location.floor_id)!=int(world.facts.facilities[chair_id].floor_id): return false
	var guidance: Dictionary = floor_guidance.state(world,visit.id) if floor_guidance!=null else {}
	var target: String = guidance.get("target_id","")
	if target.is_empty(): return true
	return guidance.get("phase","")=="ready" and floor_guidance.scope.allows_seat(world,visit.actor_id,target,chair_id)

func _dispatch_clinic_wait(world: WorldState, visit: Dictionary, actor: Dictionary, movement: Dictionary, target: String) -> void:
	var actor_id: String = visit.actor_id
	var intent: Dictionary = world.facts.waiting_life.seats.get(visit.id,{})
	var arriving: bool = intent.is_empty()
	if arriving:
		if not movement.is_empty(): return
		intent = _standing_intent(world,visit)
		world.facts.waiting_life.seats[visit.id] = intent
	elif intent.mode=="auto" and intent.phase=="local_wait":
		# A physical vacancy offers the next automatic seat to standing patients.
		return
	if not movement.is_empty():
		if movement.get("waiting_seat_id","")!=intent.id: return
		var id: String = str(intent.facility_id)
		var lost: bool = intent.mode=="auto" and (not world.facts.facilities.has(id) or _occupied(world,id,actor_id))
		if not lost and space.movement_failure(world,actor_id).is_empty(): return
		if movement.has("detour") or movement.has("convoy") or not space.cancel_ground_move(world,actor_id): return
		intent.facility_id = ""
	var current: Dictionary = world.facts.facilities.get(str(intent.get("facility_id","")),{})
	if intent.mode=="manual" and not world.facts.facilities.has(str(intent.get("manual_facility_id",""))):
		_release_seat(world,visit.id)
		return
	if not current.is_empty():
		if not current.failed and not HospitalRemodel.blocked(world,str(current.id)):
			if intent.phase=="seated" and actor.get("posture","")=="seated" and actor.get("support_facility_id","")==current.id: return
			if _clinic_seat_allows(world,visit,str(current.id)) and _claim_seat(world,visit,intent,str(current.id)): return
		_release_seat(world,visit.id)
		world.facts.waiting_life.seats[visit.id] = intent
		intent.facility_id = ""
	var choices: Array = []
	if intent.mode=="manual":
		var id: String = str(intent.manual_facility_id)
		if not _occupied(world,id,actor_id):
			var quote: Dictionary = _manual_seat_quote(world,visit,id)
			if quote.get("ok",false): quote.facility_id = id; choices.append(quote)
	elif arriving:
		choices = seat_candidates(world,visit.id)
	for choice: Dictionary in choices:
		if _approach_clinic_seat(world,visit,intent,str(choice.facility_id),choice): return
	var already_waiting: bool = intent.phase=="manual_wait"
	intent.facility_id = ""
	if intent.mode=="auto": intent.area = {}
	intent.phase = "manual_wait" if intent.mode=="manual" else "local_wait"
	if not already_waiting: _stand_near_clinic(world,visit,target)

func _standing_intent(world: WorldState, visit: Dictionary) -> Dictionary:
	return {"id":"seat_"+visit.id,"actor_id":visit.actor_id,"ticket_id":visit.ticket_id,"facility_id":"","public_purpose":"seat","mode":"auto","area":{},"phase":"local_wait","continuous_ticks":0,"arrived_tick":world.sim_tick,"area_travel_ticks":0,"started_tick":world.sim_tick}

func _approach_clinic_seat(world: WorldState, visit: Dictionary, intent: Dictionary, id: String, quote: Dictionary) -> bool:
	var floor_id: int = int(quote.floor_id)
	if space.at(world,visit.actor_id,floor_id,quote.patient_cell):
		if not _claim_seat(world,visit,intent,id): return false
	else:
		if not _request_seat_move(world,intent,visit.actor_id,floor_id,quote.patient_cell).is_empty(): return false
		intent.facility_id = id
		intent.phase = "local_travel"
	intent.area = space.public_areas.for_facility(world,id)
	return true

func _record_vacated_seat(world: WorldState, id: String) -> void:
	if world.facts.has("waiting_life") and world.facts.facilities[id].definition_id in PUBLIC_SEAT_DEFINITIONS:
		world.facts.waiting_life.get_or_add("vacated_seats",{})[id] = true

func _offer_vacated_seat(world: WorldState, id: String) -> void:
	if not _seat_target_valid(world,id) or _occupied(world,id,""): return
	var facility: Dictionary = world.facts.facilities[id]
	var floor_id: int = int(facility.floor_id)
	var vicinity: Rect2 = BuildGeometry.rectangle(facility).grow(HospitalClinicWaitingScope.ADJACENT_CELLS)
	space._ensure_actor_index(world)
	var eligible: Array[Dictionary] = []
	for actor_id: String in space._actor_index.candidates(floor_id,vicinity):
		if world.facts.moves.has(actor_id) or world.facts.actors[actor_id].get("posture","")!="standing": continue
		var visit: Dictionary = world.active_visit_for_actor(actor_id)
		if visit.is_empty(): continue
		var intent: Dictionary = world.facts.waiting_life.seats.get(visit.id,{})
		if intent.get("mode","")!="auto" or intent.get("phase","")!="local_wait": continue
		var ticket: Dictionary = _unpaused_waiting_ticket(world.facts.tickets,visit)
		if ticket.is_empty() or ticket.get("service_assigned",false) or int(ticket.get("called_tick",-1))>=0: continue
		if _admitted(world,visit.id) or world.facts.waiting_life.needs.has(visit.id): continue
		var guidance: Dictionary = floor_guidance.state(world,visit.id) if floor_guidance!=null else {}
		if not guidance.is_empty() and guidance.phase!="ready": continue
		var quote: Dictionary
		if not str(guidance.get("target_id","")).is_empty():
			var target: Dictionary = world.facts.facilities.get(guidance.target_id,{})
			if target.get("floor_id",-1)!=floor_id or not floor_guidance.scope.covers_chair(world,str(target.get("room_id","")),facility): continue
			quote = space.facility_geometry_quote(world,id,actor_id)
		else:
			quote = _seat_target_quote(world,visit,id)
		if quote.ok: eligible.append({"visit":visit,"intent":intent,"quote":quote})
	if eligible.is_empty(): return
	var chosen: Dictionary = eligible[world.draw("community_activity",eligible.size())] if eligible.size()>1 else eligible[0]
	_approach_clinic_seat(world,chosen.visit,chosen.intent,id,chosen.quote)

func _stand_near_clinic(world: WorldState, visit: Dictionary, target: String) -> void:
	var actor_id: String = visit.actor_id
	var actor: Dictionary = world.facts.actors[actor_id]
	var floor_id: int = int(actor.location.floor_id)
	var cell: Array = actor.location.cell
	if floor_guidance.scope.allows(world,actor_id,target,floor_id,cell) and space.public_areas.safe_wait(world,actor_id,floor_id,cell): return
	var point: Dictionary = floor_guidance.scope.point(world,actor_id,target)
	if point.is_empty():
		visit.waiting_reason = "诊室附近暂无安全空位，保留就医待办"
		return
	_move_to_safe_wait(world,visit,point)

func _manual_seat_quote(world: WorldState, visit: Dictionary, facility_id: String) -> Dictionary:
	var target_facility: Dictionary = world.facts.facilities.get(facility_id,{})
	if not target_facility.is_empty() and not _clinic_seat_allows(world,visit,facility_id): return {"ok":false,"reason":"只能选择护士指定诊室附近的同层候诊座位"}
	if not world.facts.facilities.has(facility_id) or not _public_seat(world,world.facts.facilities[facility_id]): return {"ok":false,"reason":"目标不是实际公共候诊座位"}
	if not _occupied(world,facility_id,visit.actor_id): return _seat_target_quote(world,visit,facility_id)
	# A manual target may be busy. Only its eventual former public user is
	# projected away to validate body fit; this grants no live use or reservation.
	var facts: Dictionary = world.facts.duplicate()
	facts.actors = world.facts.actors.duplicate()
	facts.staff_life = world.facts.staff_life.duplicate()
	facts.staff_life.reservations = world.facts.staff_life.reservations.duplicate()
	facts.adaptations = world.facts.adaptations.duplicate()
	var candidate: WorldState = WorldState.new(facts)
	var departing: Array = []
	var reservation: Dictionary = world.facts.adaptations.get(facility_id,{})
	var user_id: String = str(reservation.get("actor_id",""))
	if not user_id.is_empty():
		departing.append(user_id)
		var actor: Dictionary = world.facts.actors[user_id].duplicate(true)
		candidate.put("actors",user_id,actor)
		actor.location = {"kind":"outside"}
		actor.erase("support_facility_id")
	candidate.facts.staff_life.reservations.erase(facility_id)
	candidate.erase("adaptations",facility_id)
	space.prepare_projection(world,candidate,[facility_id])
	# This preview only removes its declared former users. Retain the source
	# body index while all other dynamic checks read the actual candidate facts.
	space.begin_actor_exclusion_query(world,candidate,departing)
	var quote: Dictionary = _seat_target_quote(candidate,visit,facility_id)
	space.end_route_query()
	return quote

func _seat_target_quote(world: WorldState, visit: Dictionary, facility_id: String) -> Dictionary:
	if not world.facts.facilities.has(facility_id) or not _public_seat(world,world.facts.facilities[facility_id]): return {"ok":false,"reason":"目标不是实际公共候诊座位"}
	return _facility_quote(world,visit,facility_id)

func _seat_target_valid(world: WorldState, facility_id: String) -> bool:
	var facility: Dictionary = world.facts.facilities.get(facility_id,{})
	return not facility.is_empty() and not facility.get("failed",false) and not HospitalRemodel.blocked(world,facility_id) and _public_seat(world,facility)

func _dispatch_public_seat(world: WorldState, visit: Dictionary, intent: Dictionary, selected_entry: Dictionary = {}) -> void:
	if intent.phase=="seated":
		if not world.facts.facilities.has(intent.facility_id) or not _public_seat(world,world.facts.facilities[intent.facility_id]) or world.facts.facilities[intent.facility_id].get("failed",false) or HospitalRemodel.blocked(world,intent.facility_id): _release_seat(world,visit.id)
		return
	var actor_id: String = str(visit.actor_id)
	var underway: Dictionary=world.facts.moves.get(actor_id,{})
	if underway.get("waiting_seat_id","")==intent.id and not underway.is_empty() and space.movement_failure(world,actor_id).is_empty():
		# A valid trip continues unchanged. A deleted manual seat instead
		# reaches the existing safe-cancellation gate (including lift/support
		# protection); it must not finish walking to an invalid destination.
		if intent.mode!="manual" or _seat_target_valid(world,str(intent.get("manual_facility_id",""))): return
	# An occupied-chair preview validates the eventual manual target. It is
	# not a current path into the other person's occupied body/adapter.
	if selected_entry.get("manual_target",false) and _occupied(world,str(intent.get("manual_facility_id","")),actor_id): selected_entry = {}
	var room_kinds: Array = WAITING_ROOM_KINDS
	if intent.mode=="auto" and intent.phase=="local_wait":
		if underway.is_empty(): _wait_safely(world,visit,intent.area)
		return
	# Crossing the region boundary permits choosing furniture. It does not
	# permit standing in a doorway: keep the ingress unless a real new route
	# is accepted, or the current position is already safe to stop.
	if intent.mode=="auto" and intent.phase=="area_travel" and space.public_areas.owns_arrival(world,actor_id,intent.area,"waiting_seat_id",intent.id):
		if not space.public_areas.try_finish_arrival(world,actor_id,intent.area,"waiting_seat_id",intent.id): return
	if world.facts.moves.has(actor_id):
		var movement: Dictionary = world.facts.moves[actor_id]
		# Only the optional trip owned by this intent can be cancelled here.
		# A safety departure or another task may have replaced its destination.
		if movement.get("waiting_seat_id","")!=intent.id: return
		var target_id: String = str(intent.get("manual_facility_id","")) if intent.mode=="manual" else str(intent.get("facility_id",""))
		var valid_target: bool = target_id.is_empty() or _seat_target_valid(world,target_id)
		var valid_area: bool = space.public_areas.area_valid(world,intent.area,room_kinds)
		var failed: bool = not space.movement_failure(world,actor_id).is_empty()
		var lost_seat: bool = intent.mode=="auto" and not target_id.is_empty() and _occupied(world,target_id,actor_id)
		var lost_standing: bool = intent.mode=="auto" and intent.phase!="area_travel" and target_id.is_empty() and not space.public_areas.safe_wait(world,actor_id,int(movement.target_floor),movement.target_cell)
		if valid_area and valid_target and not failed and not lost_seat and not lost_standing: return
		if movement.has("detour") or not space.cancel_ground_move(world,actor_id): return
		# Another arrival can occupy the chair while this patient is walking.
		# Keep the explicit target if removing only its current user proves the
		# route still valid. Real layout/permission failures still cancel it.
		if intent.mode=="manual" and (not valid_area or not valid_target or not _occupied(world,target_id,actor_id) or not _manual_seat_quote(world,visit,target_id).get("ok",false)):
			visit.waiting_reason = "指定设施或通路已不可用"
			_release_seat(world,visit.id)
			return
		if not valid_area or failed and intent.phase=="area_travel": intent.area = {}
		intent.facility_id = ""
		intent.phase = "local_wait"
		space.public_areas.changed(world)
		if intent.mode=="auto":
			_wait_safely(world,visit,intent.area)
			return
	if world.facts.actors[actor_id].location.kind!="floor": return
	var area: Dictionary = space.public_areas.region(world,intent.area)
	if intent.mode=="manual" and (not world.facts.facilities.has(intent.manual_facility_id) or not _public_seat(world,world.facts.facilities[intent.manual_facility_id]) or world.facts.facilities[intent.manual_facility_id].get("failed",false) or HospitalRemodel.blocked(world,intent.manual_facility_id)):
		visit.waiting_reason = "指定设施已不可用"
		_release_seat(world,visit.id)
		return
	if not space.public_areas.area_valid(world,intent.area,room_kinds) or area.is_empty() or space.public_areas.facilities(world,intent.area,PUBLIC_SEAT_DEFINITIONS).is_empty() or (space.public_areas.contains(world,intent.area,actor_id) and not space.public_areas.compatible_geometry(world,intent.area,PUBLIC_SEAT_DEFINITIONS,[actor_id])):
		if intent.mode=="manual":
			_release_seat(world,visit.id)
			return
		var selected: Dictionary = space.public_areas.select(world,actor_id,PUBLIC_SEAT_DEFINITIONS,WAITING_ROOM_KINDS,"seat",[],9223372036854775807,{},true)
		if selected.is_empty():
			intent.area = {}
			intent.arrived_tick = -1
			intent.facility_id = ""
			intent.phase = "local_wait"
			visit.waiting_reason = "附近没有可用候诊位"
			space.public_areas.changed(world)
			_wait_safely(world,visit,intent.area)
			return
		intent.area = selected.area
		selected_entry = selected
		intent.arrived_tick = -1
		intent.area_travel_ticks += int(selected.travel_ticks)
		intent.facility_id = ""
		space.public_areas.changed(world)
	if not space.public_areas.contains(world,intent.area,actor_id):
		if intent.mode=="manual":
			if selected_entry.get("manual_target",false):
				_request_seat_move(world,intent,actor_id,int(selected_entry.floor_id),selected_entry.cell)
				return
			var exact: Dictionary = _seat_target_quote(world,visit,intent.manual_facility_id)
			if exact.ok:
				_request_seat_move(world,intent,actor_id,int(exact.floor_id),exact.patient_cell)
				return
		var point: Dictionary = selected_entry if not selected_entry.is_empty() else space.public_areas.arrival_point(world,actor_id,intent.area)
		if not point.is_empty(): _request_seat_move(world,intent,actor_id,int(point.floor_id),point.cell)
		return
	var just_arrived: bool = int(intent.arrived_tick)<0
	if just_arrived:
		intent.arrived_tick = world.sim_tick
		space.public_areas.changed(world)
	if intent.phase=="local_travel" and not str(intent.get("facility_id","")).is_empty():
		var target: String = str(intent.facility_id)
		if world.facts.facilities.has(target):
			var layout: Dictionary = space.facility_layout(world,target)
			if space.at(world,actor_id,int(layout.floor_id),layout.patient_cell) and _claim_seat(world,visit,intent,target): return
		intent.facility_id = ""
		space.public_areas.changed(world)
		if intent.mode=="auto":
			intent.phase = "local_wait"
			_wait_safely(world,visit,intent.area)
			return
	# An explicit manual request continues to wait for its specified chair.
	var waiting: bool = intent.phase in ["local_wait","manual_wait"] and not just_arrived
	intent.phase = "manual_wait" if intent.mode=="manual" else "local_wait"
	if waiting and selected_entry.is_empty() and world.sim_tick%_ticks(content.balance.patient_behavior.scan_seconds)!=0:
		_wait_safely(world,visit,intent.area)
		return
	var choices: Array = []
	if intent.mode=="manual":
		var quote: Dictionary = {"ok":true,"floor_id":selected_entry.floor_id,"patient_cell":selected_entry.cell} if selected_entry.get("manual_target",false) else _seat_target_quote(world,visit,intent.manual_facility_id)
		if quote.ok:
			quote.facility_id = intent.manual_facility_id
			choices.append(quote)
	else: choices = seat_candidates(world,visit.id)
	for choice: Dictionary in choices:
		intent.facility_id = choice.facility_id
		if not space.at(world,actor_id,int(choice.floor_id),choice.patient_cell):
			intent.phase = "local_travel"
			if _request_seat_move(world,intent,actor_id,int(choice.floor_id),choice.patient_cell).is_empty(): return
			intent.phase = "manual_wait" if intent.mode=="manual" else "local_wait"
			intent.facility_id = ""
			continue
		if _claim_seat(world,visit,intent,choice.facility_id): return
	intent.facility_id = ""
	visit.waiting_reason = "等待指定设施" if intent.mode=="manual" else "本区等待候诊位"
	_wait_safely(world,visit,intent.area)

func _claim_seat(world: WorldState, visit: Dictionary, intent: Dictionary, facility_id: String) -> bool:
	var facility: Dictionary = world.facts.facilities.get(facility_id,{})
	if facility.is_empty() or not _public_seat(world,facility) or facility.get("failed",false) or HospitalRemodel.blocked(world,facility_id) or _occupied(world,facility_id,visit.actor_id): return false
	var layout: Dictionary = space.facility_layout(world,facility_id)
	if world.facts.moves.has(visit.actor_id) or not space.at(world,visit.actor_id,int(layout.floor_id),layout.patient_cell): return false
	if not space.reserve_facility(world,facility_id,visit.actor_id,visit.actor_id).is_empty(): return false
	intent.facility_id = facility_id
	intent.phase = "seated"
	var actor: Dictionary = world.facts.actors[visit.actor_id]
	actor.posture = "seated"
	actor.support_facility_id = facility_id
	space.sync_actor(world,visit.actor_id)
	space.public_areas.changed(world)
	return true

func _dispatch_safety_wait(world: WorldState, visit: Dictionary, movement: Dictionary) -> bool:
	if space.public_areas.safe_wait(world,visit.actor_id,int(movement.target_floor),movement.target_cell) and space.movement_failure(world,visit.actor_id).is_empty(): return true
	if movement.has("detour") or movement.has("convoy") or movement.get("members",[]).size()>1 or not space.cancel_ground_move(world,visit.actor_id): return true
	var target: String = floor_guidance.target(world,visit.id) if floor_guidance!=null and floor_guidance.waiting_allowed(world,visit.id) else ""
	if target.is_empty(): _wait_safely(world,visit,world.facts.waiting_life.seats.get(visit.id,{}).get("area",{}))
	else: _stand_near_clinic(world,visit,target)
	return world.facts.moves.has(visit.actor_id)

func place_desk_waiter(world: WorldState, visit: Dictionary) -> void:
	if world.facts.moves.has(visit.actor_id): return
	_move_to_safe_wait(world,visit,space.public_areas.nearby_waiting_point(world,visit.actor_id,true))

func _wait_safely(world: WorldState, visit: Dictionary, area: Dictionary) -> void:
	var actor_id: String = str(visit.actor_id)
	var actor: Dictionary = world.facts.actors[actor_id]
	if space.public_areas.safe_wait(world,actor_id,int(actor.location.floor_id),actor.location.cell): return
	var current: Dictionary = space.public_areas.current_area(world,actor_id)
	var local: bool = space.public_areas.area_valid(world,current,WAITING_ROOM_KINDS)
	var point: Dictionary = space.public_areas.waiting_point(world,actor_id,current if local else area)
	if point.is_empty() and not local: point = space.public_areas.select(world,actor_id,[],WAITING_ROOM_KINDS,"waiting",[],9223372036854775807,{},true)
	_move_to_safe_wait(world,visit,point)

func _move_to_safe_wait(world: WorldState, visit: Dictionary, point: Dictionary) -> void:
	if point.is_empty(): return
	var actor_id: String = str(visit.actor_id)
	space.request_move(world,actor_id,int(point.floor_id),point.cell)
	var movement: Dictionary = world.facts.moves.get(actor_id,{})
	if not movement.is_empty() and int(movement.target_floor)==int(point.floor_id) and movement.target_cell==point.cell: movement.waiting_safety_visit = visit.id

func _request_seat_move(world: WorldState, intent: Dictionary, actor_id: String, floor_id: int, cell: Array) -> String:
	var current: Dictionary = world.facts.moves.get(actor_id,{})
	if current.get("waiting_seat_id","")==intent.id and int(current.target_floor)==floor_id and current.target_cell==cell: return ""
	var reason: String = space.request_floor_move(world,actor_id,floor_id,cell)
	var movement: Dictionary = world.facts.moves.get(actor_id,{})
	if reason.is_empty() and not movement.is_empty() and int(movement.target_floor)==floor_id and movement.target_cell==cell:
		movement.waiting_seat_id = intent.id
	return reason

func patient_summary(world: WorldState, visit_id: String, low_motion: bool = false) -> Dictionary:
	var state: Dictionary = world.facts.get("waiting_life",{})
	var visit: Dictionary = world.facts.visits.get(visit_id,{})
	if visit.is_empty(): return {}
	var seat: Dictionary = state.get("seats",{}).get(visit_id,{})
	var need: Dictionary = state.get("needs",{}).get(visit_id,{})
	var summary: Dictionary = {"ticket_id":visit.get("ticket_id",""),"seat":seat.duplicate(true),"need":need.duplicate(true),"reasons":[]}
	if not need.is_empty():
		summary.reason = "正在返回合法候诊区域" if need.phase=="returning" else "正在生活服务，保留原票号" if need.phase in ["using","fallback"] else "前往安全位置使用随身用品" if need.phase=="fallback_travel" else "本区等待生活设施" if int(need.get("arrived_tick",-1))>=0 else "前往生活区"
		var service: Dictionary = _amenity(need.purpose)
		if need.phase=="fallback":
			summary.scene = service.get("fallback_low_motion_scene" if low_motion else "fallback_scene","")
		else:
			var scene: Dictionary = content.definition("amenity_scenes",need.get("scene_id",""))
			summary.scene = scene.get("low_motion_scene" if low_motion else "scene","")
	elif not seat.is_empty() and seat.get("mode","")=="auto" and seat.get("phase","")=="local_wait" and seat.get("area",{}).is_empty():
		summary.reason = "附近没有可用候诊位"
	elif not seat.is_empty() and seat.get("phase","")!="seated" and seat.has("public_purpose"):
		summary.reason = ("等待指定设施" if int(seat.arrived_tick)>=0 else "前往指定设施") if seat.mode=="manual" else ("本区等待候诊位" if int(seat.arrived_tick)>=0 else "前往候诊区")
	elif not seat.is_empty() and world.facts.facilities.has(seat.facility_id):
		var quote: Dictionary = _seat_quote(world,visit,seat.facility_id)
		summary.reasons = quote.get("reasons",[]).slice(0,2)
		var variant: Dictionary = _chair(world.facts.facilities[seat.facility_id].definition_id)
		var effect: bool = seat.phase=="seated" and (variant.get("effect","")=="patient_calm_once" and not visit.get("chair_calm_claimed",false) or variant.get("effect","")=="patient_noise_anger_multiplier" and _environment(world,visit.actor_id,int(world.facts.facilities[seat.facility_id].floor_id),world.facts.facilities[seat.facility_id].patient_cell).noise>0)
		summary.scene = variant.get("low_motion_scene" if low_motion else "effect_scene" if effect else "ordinary_scene","")
	else:
		summary.reason = "附近没有可用候诊位" if _waiting(world,visit) else ""
	return summary

func has_positive_seat_reason(world: WorldState, visit_id: String, observation: Dictionary) -> bool:
	if not is_seated(world,visit_id) or not world.facts.waiting_life.needs.get(visit_id,{}).is_empty(): return false
	var visit: Dictionary = world.facts.visits[visit_id]
	var actor: Dictionary = world.facts.actors[visit.actor_id]
	var facility_id: String = str(actor.support_facility_id)
	var facility: Dictionary = world.facts.facilities.get(facility_id,{})
	if facility.is_empty() or bool(facility.get("failed",false)) or HospitalRemodel.blocked(world,facility_id) or not _public_seat(world,facility): return false
	var weights: Dictionary = content.definition("patient_personalities",visit.personality_id).seating.weights
	var conditions: Dictionary = _seat_observation_conditions(visit,facility,observation)
	for criterion: String in conditions:
		if conditions[criterion] and int(weights.get(criterion,0))>0: return true
	if int(weights.get("less_crowded",0))<=0 and int(weights.get("friendly_neighbor",0))<=0: return false
	space.begin_route_query(world,{},space.nominal_query(world))
	conditions = _conditions(world,visit,facility,actor.location.cell,observation)
	space.end_route_query()
	return (int(weights.get("less_crowded",0))>0 and conditions.less_crowded) or (int(weights.get("friendly_neighbor",0))>0 and conditions.friendly_neighbor)

# A walking target or a standing search is not a usable chair.
static func is_seated(world: WorldState, visit_id: String) -> bool:
	var seat: Dictionary = world.facts.get("waiting_life",{}).get("seats",{}).get(visit_id,{})
	if seat.get("phase","")!="seated": return false
	var actor_id: String = str(world.facts.get("visits",{}).get(visit_id,{}).get("actor_id",""))
	var actor: Dictionary = world.facts.actors.get(actor_id,{})
	return actor.get("posture","")=="seated" and actor.get("support_facility_id","")==seat.get("facility_id","") and not world.facts.moves.has(actor_id)

func noise_multiplier(world: WorldState, visit_id: String) -> float:
	var seat: Dictionary = world.facts.get("waiting_life",{}).get("seats",{}).get(visit_id,{})
	if seat.is_empty() or seat.phase!="seated": return 1.0
	var actor: Dictionary = world.facts.actors[world.facts.visits[visit_id].actor_id]
	if actor.get("posture","")!="seated" or actor.get("support_facility_id","")!=seat.facility_id or world.facts.moves.has(actor.id): return 1.0
	var variant: Dictionary = _chair(world.facts.facilities[seat.facility_id].definition_id)
	return float(variant.parameters.multiplier) if variant.get("effect","")=="patient_noise_anger_multiplier" else 1.0

# Environmental water coverage permits an ordinary short service to finish first.
# Its prospective fit releases only that user's eventual occupancy; all unrelated
# bodies, reservations, walls and the requesting body's return route stay intact.
func facility_availability(world: WorldState, actor_id: String, facility_id: String) -> Dictionary:
	if not world.facts.actors.has(actor_id) or not world.facts.facilities.has(facility_id): return {"ok":false,"reason":"人物或实际设施不存在"}
	# Seat scores ask about the same water source from the same real body.
	# This view ends before movement/reservation and never crosses worlds.
	return space.read_view(world,"waiting_availability:"+JSON.stringify([actor_id,facility_id]),_facility_availability.bind(world,actor_id,facility_id)).duplicate(true)

func _facility_availability(world: WorldState, actor_id: String, facility_id: String) -> Dictionary:
	var candidate: WorldState = world
	var departing: Array = []
	var using: Dictionary = space.read_view(world,"waiting_using_facilities",_using_facilities.bind(world))
	for need: Dictionary in using.get(facility_id,[]):
		var user_id: String=str(need.get("actor_id",world.facts.visits.get(str(need.get("visit_id","")),{}).get("actor_id","")))
		if need.get("facility_id","")!=facility_id or need.phase!="using" or user_id==actor_id: continue
		# Every requester except the actual user sees this same eventual world.
		# The source's sealed scope owns its lifetime, not the actor/quote cache.
		var source_floor: int = int(world.facts.actors[actor_id].location.get("floor_id",world.facts.facilities[facility_id].floor_id))
		var projection: Dictionary = space.read_view(world,"waiting_availability_projection:"+JSON.stringify([facility_id,user_id]),_availability_projection.bind(world,facility_id,user_id,need,source_floor))
		candidate = projection.world
		departing = [user_id]
		break
	if candidate!=world: space.begin_actor_exclusion_query(world,candidate,departing)
	var quote: Dictionary = _facility_quote(candidate,{"actor_id":actor_id},facility_id)
	if candidate!=world: space.end_route_query()
	if quote.ok: quote.cell = quote.patient_cell.duplicate()
	return quote

func _availability_projection(world: WorldState, facility_id: String, user_id: String, need: Dictionary, source_floor: int) -> Dictionary:
	var facts: Dictionary = world.facts.duplicate()
	facts.actors = world.facts.actors.duplicate()
	facts.actors[user_id] = world.facts.actors[user_id].duplicate()
	if need.get("owner_kind","")=="visitor":
		facts.visitors=world.facts.visitors.duplicate()
		facts.visitors.stays=world.facts.visitors.stays.duplicate()
		for stay_id: String in world.facts.visitors.stays:
			if world.facts.visitors.stays[stay_id].actor_id!=user_id: continue
			facts.visitors.stays[stay_id]=world.facts.visitors.stays[stay_id].duplicate()
			facts.visitors.stays[stay_id].life_task=need.duplicate()
			facts.visitors.stays[stay_id].life_task.facility_id=""
	elif world.facts.staff.has(user_id):
		facts.staff=world.facts.staff.duplicate()
		facts.staff[user_id]=world.facts.staff[user_id].duplicate()
		facts.staff[user_id].life_task=need.duplicate()
		facts.staff[user_id].life_task.facility_id=""
	else:
		facts.waiting_life = world.facts.waiting_life.duplicate()
		facts.waiting_life.needs = world.facts.waiting_life.needs.duplicate()
		facts.waiting_life.needs[need.visit_id] = need.duplicate()
		facts.waiting_life.needs[need.visit_id].facility_id=""
	facts.adaptations = world.facts.adaptations.duplicate()
	var candidate: WorldState = WorldState.new(facts)
	candidate.facts.actors[user_id].location = {"kind":"outside"}
	candidate.erase("adaptations",facility_id)
	space.prepare_projection(world,candidate,[facility_id],[source_floor,int(world.facts.facilities[facility_id].floor_id)])
	return {"world":candidate}

func validate(world: WorldState) -> String:
	var state: Variant = world.facts.get("waiting_life")
	if not state is Dictionary or not world.facts.get("visits") is Dictionary or not world.facts.get("facilities") is Dictionary or not world.facts.get("tickets") is Dictionary: return "缺少候诊生活事实"
	for collection: String in ["seats","needs"]:
		if not state.get(collection) is Dictionary: return "候诊生活集合无效："+collection
	var toilet_error: String=toilets.validate(world)
	if not toilet_error.is_empty(): return toilet_error
	var queue_error: String=space.public_areas.validate_queues(world)
	if not queue_error.is_empty(): return queue_error
	var occupied: Dictionary = {}
	for visit_id: Variant in state.seats:
		var seat: Variant = state.seats[visit_id]
		if not visit_id is String or not world.facts.visits.has(visit_id) or not world.facts.visits[visit_id] is Dictionary or not seat is Dictionary: return "候诊座位就诊引用无效"
		if seat.has("public_purpose"):
			if not seat.get("phase","") in ["area_travel","local_wait","local_travel","manual_wait","seated"] or not seat.get("area") is Dictionary or seat.actor_id!=world.facts.visits[visit_id].actor_id or seat.ticket_id!=world.facts.visits[visit_id].ticket_id or not seat.get("mode","") in ["auto","manual"] or not _natural(seat.get("continuous_ticks")): return "公共候诊意图无效"
			if seat.mode=="manual" and not seat.get("manual_facility_id") is String: return "指定候诊设施引用无效"
			if seat.phase!="seated": continue
		if not seat.get("facility_id") is String or not seat.get("actor_id") is String or not seat.get("ticket_id") is String or not seat.get("phase") is String or not world.facts.facilities.has(seat.get("facility_id","")) or not world.facts.facilities[seat.facility_id] is Dictionary or seat.actor_id!=world.facts.visits[visit_id].get("actor_id","") or seat.get("phase")!="seated" or not _natural(seat.get("continuous_ticks")): return "候诊座位占用无效"
		if not world.facts.tickets.has(seat.get("ticket_id","")) or not world.facts.tickets[seat.ticket_id] is Dictionary or occupied.has(seat.facility_id): return "候诊座位票号或互斥无效"
		occupied[seat.facility_id] = true
	for visit_id: Variant in state.needs:
		var need: Variant = state.needs[visit_id]
		if not visit_id is String or not world.facts.visits.has(visit_id) or not world.facts.visits[visit_id] is Dictionary or not need is Dictionary or state.seats.has(visit_id): return "生活需求就诊或座位互斥无效"
		if not need.get("id") is String or not need.get("phase") is String or not need.get("phase") in ["seek","walking","using","fallback","fallback_travel","returning","area_travel","local_wait","local_travel"] or not need.get("purpose") is String or not need.get("purpose") in ["water","toilet"] or not need.get("ticket_id") is String or not need.get("facility_id","") is String or not _natural(need.get("started_tick")) or not _natural(need.get("remaining_ticks")) or not _natural(need.get("queued_ticks")): return "生活需求进度无效"
		if not need.get("return_to") is Dictionary or not need.get("return_area",{}) is Dictionary: return "生活需求返回位置无效"
		if not need.return_to.is_empty() and (not need.return_to.get("cell") is Array or need.return_to.cell.size()!=2 or not need.return_to.get("floor_id") is int): return "生活需求返回位置无效"
		if not world.facts.tickets.has(need.get("ticket_id","")) or world.facts.visits[visit_id].get("ticket_id","")!=need.ticket_id: return "生活需求原票号无效"
		if not world.facts.tickets[need.ticket_id] is Dictionary or not world.facts.tickets[need.ticket_id].get("pause_reasons") is Dictionary or world.facts.tickets[need.ticket_id].pause_reasons.get("need_service","")!=need.id: return "生活需求暂离来源无效"
		if not str(need.get("facility_id","")).is_empty() and (need.phase in ["using","returning"]):
			if not world.facts.facilities.has(need.facility_id) or not world.facts.facilities[need.facility_id] is Dictionary or occupied.has(need.facility_id): return "生活设施引用或互斥无效"
			occupied[need.facility_id] = true
	return ""

func _admitted(world: WorldState, visit_id: String) -> bool:
	return world.ward_stay_for_visit(visit_id).has("admitted_tick")

func _waiting_ticket(world: WorldState, visit: Dictionary) -> bool:
	return not _unpaused_waiting_ticket(world.facts.tickets,visit).is_empty() and not _admitted(world,str(visit.id))

func _unpaused_waiting_ticket(tickets: Dictionary, visit: Dictionary) -> Dictionary:
	if not str(visit.get("phase","")).begins_with("wait_"): return EMPTY_MAP
	var ticket: Dictionary = tickets.get(visit.get("ticket_id",""),EMPTY_MAP)
	return ticket if ticket.get("pause_reasons",EMPTY_MAP).is_empty() else EMPTY_MAP

func _waiting(world: WorldState, visit: Dictionary) -> bool:
	return _waiting_ticket(world,visit) and world.facts.actors[visit.actor_id].location.kind=="floor"

func _seat_quote(world: WorldState, visit: Dictionary, facility_id: String) -> Dictionary:
	space.begin_route_query(world,{},space.nominal_query(world))
	var result: Dictionary = _seat_quote_in_query(world,visit,facility_id)
	space.end_route_query()
	return result

func _seat_quote_in_query(world: WorldState, visit: Dictionary, facility_id: String) -> Dictionary:
	if not world.facts.facilities.has(facility_id) or not _public_seat(world,world.facts.facilities[facility_id]): return {"ok":false,"reason":"目标不是实际公共候诊座位"}
	var quote: Dictionary = _facility_quote(world,visit,facility_id)
	if not quote.ok: return quote
	var facility: Dictionary = world.facts.facilities[facility_id]
	var observation: Dictionary = _environment(world,visit.actor_id,int(facility.floor_id),quote.patient_cell)
	return _score_seat(world,visit,facility_id,quote,observation)

func _score_seat(world: WorldState, visit: Dictionary, facility_id: String, quote: Dictionary, observation: Dictionary) -> Dictionary:
	var facility: Dictionary = world.facts.facilities[facility_id]
	var conditions: Dictionary = _conditions(world,visit,facility,quote.patient_cell,observation)
	var personality: Dictionary = content.definition("patient_personalities",visit.personality_id)
	var score: int = 0
	var reasons: Array = []
	var labels: Dictionary = {"quiet":"这里比较安静","less_crowded":"这里不拥挤","friendly_neighbor":"朋友正在旁边等候","calm_available":"安抚椅可让心情平静","noise_reduction":"椅罩减轻当前噪声","clean_ground":"脚下干净","decor_nearby":"附近有可看的装饰","casual_scene_nearby":"附近有人平静闲聊"}
	for criterion: String in personality.seating.weights:
		if conditions.get(criterion,false):
			score += int(personality.seating.weights[criterion])*int(content.balance.seat_choice.score_scale)
			if int(personality.seating.weights[criterion])>0: reasons.append(labels[criterion])
	score -= int(quote.travel_ticks)*int(personality.seating.travel_penalty_per_10_seconds)
	quote.merge({"facility_id":facility_id,"environment":float(observation.value),"score":score,"conditions":conditions,"reasons":reasons,"preferred":_preferred(world,visit,facility,observation)},true)
	return quote

func _facility_quote(world: WorldState, visit: Dictionary, facility_id: String) -> Dictionary:
	space.begin_route_query(world,{},space.nominal_query(world))
	var result: Dictionary = _facility_quote_in_query(world,visit,facility_id)
	space.end_route_query()
	return result

func _facility_quote_in_query(world: WorldState, visit: Dictionary, facility_id: String) -> Dictionary:
	if HospitalRemodel.blocked(world,facility_id): return {"ok":false,"reason":"设施正在准备安全改建"}
	if _occupied(world,facility_id,visit.actor_id): return {"ok":false,"reason":"已有实际使用者或预约"}
	var quote: Dictionary = space.facility_quote(world,facility_id,visit.actor_id)
	if not quote.ok: return quote
	var layout: Dictionary = space.facility_layout(world,facility_id)
	# Public furniture is fixed. Prospective use occupancy does not change the
	# structural graph, and the task owns any actual return obligation.
	var route: Dictionary = space.route_cost(world,visit.actor_id,int(layout.floor_id),quote.get("patient_cell",layout.patient_cell))
	if not route.ok or not route.has("travel_ticks"): return {"ok":false,"reason":route.get("reason","无法估计实际设施路程")}
	return {"ok":true,"travel_ticks":int(route.travel_ticks),"patient_cell":layout.patient_cell.duplicate(),"floor_id":int(layout.floor_id)}

func _amenity_intents(world: WorldState) -> Array:
	if not space.public_areas._wait_observations.is_empty() and space.public_areas._wait_observations.back()==world:
		var intents: Array = []
		for queue: Array in space.public_areas._decision_view(world).queues.values():
			for intent: Dictionary in queue:
				if intent.get("public_purpose","") in ["toilet","water"]: intents.append(intent)
		return intents
	var needs: Array=world.facts.get("waiting_life",{}).get("needs",{}).values()
	for staff: Dictionary in world.facts.staff.values():
		if staff.get("life_task",{}).get("kind","")=="amenity": needs.append(staff.life_task)
	for stay: Dictionary in world.facts.get("visitors",{}).get("stays",{}).values():
		if not stay.get("life_task",{}).is_empty(): needs.append(stay.life_task)
	return needs

func _using_facilities(world: WorldState) -> Dictionary:
	var result: Dictionary = {}
	for need: Dictionary in _amenity_intents(world):
		var id: String = str(need.get("facility_id",""))
		if id.is_empty() or need.phase!="using": continue
		if not result.has(id): result[id] = []
		result[id].append(need)
	return result

func _occupancy_view(world: WorldState) -> Dictionary:
	var result: Dictionary = {"owners":{},"blocked":{}}
	for actor: Dictionary in world.facts.actors.values():
		_occupancy_owner(result,str(actor.get("support_facility_id","")),str(actor.id))
	for seat: Dictionary in world.facts.get("waiting_life",{}).get("seats",{}).values():
		if seat.phase=="seated": _occupancy_owner(result,str(seat.facility_id),str(seat.actor_id))
	for need: Dictionary in world.facts.get("waiting_life",{}).get("needs",{}).values():
		if need.phase in ["using","returning"]: _occupancy_owner(result,str(need.get("facility_id","")),str(world.facts.visits[need.visit_id].actor_id))
	for staff: Dictionary in world.facts.staff.values():
		var task: Dictionary=staff.get("life_task",{})
		if task.get("kind","")=="amenity" and task.phase in ["using","returning"]: _occupancy_owner(result,str(task.get("facility_id","")),staff.id)
	for stay: Dictionary in world.facts.get("visitors",{}).get("stays",{}).values():
		var task: Dictionary=stay.get("life_task",{})
		if task.get("phase","") in ["using","returning"]: _occupancy_owner(result,str(task.get("facility_id","")),str(stay.actor_id))
	for session: Dictionary in world.facts.sessions.values():
		result.blocked[session.facility_id] = true
	for id: String in world.facts.get("staff_life",{}).get("reservations",{}): result.blocked[id] = true
	return result

func _occupancy_owner(view: Dictionary, facility_id: String, actor_id: String) -> void:
	if facility_id.is_empty(): return
	if not view.owners.has(facility_id): view.owners[facility_id] = {}
	view.owners[facility_id][actor_id] = true

# A single live question outside a shared read-only route scope must not build
# an occupancy map for every unrelated facility. Keep the batch view in scopes.
func _occupied_now(world: WorldState, facility_id: String, actor_id: String) -> bool:
	if world.facts.facilities.get(facility_id,{}).get("definition_id","") in PUBLIC_SEAT_DEFINITIONS:
		# Actual arrival owns the existing facility envelope through safe exit.
		# Walking intents and stale seated/returning labels never own a chair.
		return world.facts.get("staff_life",{}).get("reservations",{}).has(facility_id) or not space.facility_reservation_reason(world,facility_id,actor_id).is_empty()
	if not space.public_areas._wait_observations.is_empty() and space.public_areas._wait_observations.back()==world:
		if world.facts.get("staff_life",{}).get("reservations",{}).has(facility_id): return true
		for owner: String in space.public_areas._decision_view(world).users.get(facility_id,[]):
			if owner!=actor_id: return true
		return false
	if floor_guidance!=null and floor_guidance.clinic!=null:
		if floor_guidance.clinic._clinical_owners(world,"sessions").facilities.has(facility_id): return true
	else:
		for session: Dictionary in world.facts.sessions.values():
			if session.facility_id==facility_id: return true
	if world.facts.get("staff_life",{}).get("reservations",{}).has(facility_id): return true
	if facility_id.is_empty(): return false
	for id: String in world.support_actor_ids(facility_id):
		if id!=actor_id: return true
	for seat: Dictionary in world.facts.get("waiting_life",{}).get("seats",{}).values():
		if seat.phase=="seated" and str(seat.facility_id)==facility_id and str(seat.actor_id)!=actor_id: return true
	for need: Dictionary in _amenity_intents(world):
		if need.phase in ["using","returning"] and str(need.get("facility_id",""))==facility_id and str(need.get("actor_id",world.facts.visits.get(str(need.get("visit_id","")),{}).get("actor_id","")))!=actor_id: return true
	return false

func _occupied(world: WorldState, facility_id: String, actor_id: String) -> bool:
	if world.facts.facilities.get(facility_id,{}).get("definition_id","") in PUBLIC_SEAT_DEFINITIONS or not space.public_areas._wait_observations.is_empty() and space.public_areas._wait_observations.back()==world or space._route_queries.is_empty() or space._route_queries.back().world!=world:
		return _occupied_now(world,facility_id,actor_id)
	var view: Dictionary = space.read_view(world,"waiting_occupancy",_occupancy_view.bind(world))
	var owners: Dictionary = view.owners.get(facility_id,{})
	return view.blocked.has(facility_id) or not owners.is_empty() and (owners.size()>1 or not owners.has(actor_id))

func _public_seat(world: WorldState, facility: Dictionary) -> bool:
	if not facility.definition_id in PUBLIC_SEAT_DEFINITIONS: return false
	var point: Vector2i = Vector2i(int(facility.cell[0]),int(facility.cell[1]))
	var floor_id: int = int(facility.floor_id)
	# A unit cell intersects an integer-bounded room exactly when its anchor is inside.
	return not space.room_use.room_bounds_intersect(world,floor_id,Rect2(Vector2(point),Vector2.ONE)) and space.owned(world,floor_id,point)

# Departure is atomic with ticket removal. Physical facility envelopes remain
# owned by their bodies until actual departure, not by the optional seat intent.
func release_for_departure(world: WorldState, visit_id: String) -> void:
	_release_seat(world,visit_id)
	var needs: Dictionary = world.facts.get("waiting_life",{}).get("needs",{})
	if needs.has(visit_id):
		var need: Dictionary = needs[visit_id]
		toilets.leave(world,world.facts.visits[visit_id].actor_id)
		space.public_areas.leave_queue(world,need)
		var ticket: Dictionary = world.facts.tickets.get(need.ticket_id,{})
		if not ticket.is_empty(): ticket.get("pause_reasons",{}).erase("need_service")
		needs.erase(visit_id)
		space.public_areas.changed(world)

func _release_seat(world: WorldState, visit_id: String) -> void:
	var seats: Dictionary = world.facts.get("waiting_life",{}).get("seats",{})
	if not seats.has(visit_id): return
	var actor: Dictionary = world.facts.actors[world.facts.visits[visit_id].actor_id]
	var facility_id: String = seats[visit_id].facility_id
	if not facility_id.is_empty() and actor.get("support_facility_id","")==facility_id:
		actor.posture = "standing"
		actor.erase("support_facility_id")
		space.sync_actor(world,actor.id)
	seats.erase(visit_id)
	space.public_areas.changed(world)

func _begin_need(world: WorldState, visit: Dictionary, purpose: String, toilet_rooms_by_body: Variant = null) -> void:
	if floor_guidance!=null: floor_guidance.pause_for_need(world,visit)
	_release_seat(world,visit.id)
	var need: Dictionary = {"id":visit.id+":life:"+str(world.sim_tick),"visit_id":visit.id,"ticket_id":visit.ticket_id,"purpose":purpose,
		"started_tick":world.sim_tick,"queued_ticks":0,"phase":"seek","facility_id":"","remaining_ticks":0,
		"return_to":{},"return_area":{},"scene_id":"","public_purpose":purpose,"actor_id":visit.actor_id,"mode":"auto","area":{},"arrived_tick":-1}
	var ticket: Dictionary = world.facts.tickets[visit.ticket_id]
	if not ticket.has("pause_reasons"): ticket.pause_reasons = {}
	ticket.pause_reasons.need_service = need.id
	world.facts.waiting_life.needs[visit.id] = need
	space.public_areas.changed(world)
	_dispatch_need(world,visit,need,toilet_rooms_by_body)

func _dispatch_need(world: WorldState, visit: Dictionary, need: Dictionary, toilet_rooms_by_body: Variant = null) -> void:
	if need.phase in ["using","fallback"]: return
	if need.phase=="fallback_travel":
		if world.facts.moves.has(visit.actor_id):
			var movement: Dictionary = world.facts.moves[visit.actor_id]
			if movement.get("waiting_need_id","")!=need.id or movement.has("detour") or movement.has("convoy") or movement.get("members",[visit.actor_id])!=[visit.actor_id]: return
			# The target is only a way to reach safety. Once this owned ground
			# journey has physically reached safe standing space, a busy farther
			# waypoint must not postpone the original portable fallback.
			if not _try_finish_fallback_travel(world,visit.actor_id,need.id):
				if space.movement_failure(world,visit.actor_id).is_empty() or not space.cancel_ground_move(world,visit.actor_id): return
		_start_fallback(world,visit,need)
		return
	if need.phase!="returning":
		if need.purpose=="toilet": _dispatch_toilet_need(world,visit,need,toilet_rooms_by_body)
		else: _dispatch_public_need(world,visit,need)
		return
	var actor: Dictionary = world.facts.actors[visit.actor_id]
	if not str(need.facility_id).is_empty() and not space.overlaps_facility(world,actor.id,need.facility_id):
		need.facility_id = ""
		space.public_areas.changed(world)
	if actor.location.kind!="floor": return
	if world.facts.moves.has(actor.id):
		var movement: Dictionary = world.facts.moves[actor.id]
		if movement.get("waiting_need_id","")!=need.id or movement.has("detour") or movement.has("convoy") or movement.get("members",[actor.id])!=[actor.id]: return
		if (floor_guidance!=null and movement.has("local_move") and not movement.local_move.get("retreat",false)
				and movement.local_move.has("rejoin")
				and ConvoyTrail.point(movement.local_move.rejoin.cell)==ConvoyTrail.point(movement.target_cell)
				and not movement.has("lift_boarding_call") and not space.lift_landings.queued(actor.id)
				and need.facility_id.is_empty() and int(movement.target_floor)==int(actor.location.floor_id)):
			if _stalled_at_waiting_point(world,visit,actor,movement) and space.cancel_ground_move(world,actor.id):
				_finish_patient_return(world,visit,need)
				return
		if space.movement_failure(world,actor.id).is_empty(): return
		if not space.cancel_ground_move(world,actor.id): return
	# Re-select current legal standing space, not a departure coordinate or chair.
	# No seat reservation is created; another patient may freely take the old seat.
	var guided: bool = floor_guidance!=null and not floor_guidance.state(world,visit.id).is_empty()
	var selected: Dictionary = {}
	if guided: selected = floor_guidance.return_point(world,visit)
	else:
		selected=space.public_areas.room_exit_point(world,actor.id)
		var current: Dictionary = space.public_areas.current_area(world,actor.id)
		if selected.is_empty() and space.public_areas.area_valid(world,current,WAITING_ROOM_KINDS):
			selected = space.public_areas.waiting_point(world,actor.id,current)
			if not selected.is_empty(): selected.area = current
		elif selected.is_empty(): selected = space.public_areas.select(world,actor.id,[],WAITING_ROOM_KINDS,"waiting")
	if selected.is_empty():
		visit.waiting_reason = "等待可安全返回的候诊区域"
		return
	need.return_area = selected.get("area",{})
	need.return_to = {"floor_id":int(selected.floor_id),"cell":selected.cell.duplicate()}
	if not space.at(world,actor.id,int(selected.floor_id),selected.cell):
		visit.waiting_reason = _request_need_move(world,need,actor.id,int(selected.floor_id),selected.cell)
		return
	if not space.public_areas.safe_wait(world,actor.id,int(actor.location.floor_id),actor.location.cell): return
	_finish_patient_return(world,visit,need)

func _stalled_at_waiting_point(world: WorldState, visit: Dictionary, actor: Dictionary, movement: Dictionary) -> bool:
	var floor_id: int = int(actor.location.floor_id)
	var cell: Array = actor.location.cell
	var point := ConvoyTrail.point(cell)
	var attempt: Dictionary = movement.get("blocked_waiting_return",{})
	var same_leg: bool = attempt.get("cursor")==movement.cursor
	if same_leg:
		if attempt.tick==world.sim_tick: return false
		var revisited: bool = point.is_equal_approx(ConvoyTrail.point(attempt.first)) or point.is_equal_approx(ConvoyTrail.point(attempt.last))
		attempt.tick = world.sim_tick
		attempt.last = cell
		if not revisited: return false
	if space.public_areas.safe_wait(world,actor.id,floor_id,movement.target_cell):
		movement.erase("blocked_waiting_return")
		return false
	if not floor_guidance.reached_return_scope(world,visit,floor_id,movement.target_cell,cell): return false
	if same_leg: return true
	# Remember the first safe spot and the most recent position on this route leg.
	# A stopped walker or a walker circling back has made no forward progress.
	movement.blocked_waiting_return = {"cursor":movement.cursor,"tick":world.sim_tick,"first":cell,"last":cell}
	return false

func _finish_patient_return(world: WorldState, visit: Dictionary, need: Dictionary) -> void:
	world.facts.tickets[need.ticket_id].pause_reasons.erase("need_service")
	world.facts.waiting_life.needs.erase(visit.id)
	toilets.leave(world,visit.actor_id)
	space.public_areas.changed(world)

func _dispatch_toilet_need(world: WorldState, visit: Dictionary, need: Dictionary, toilet_rooms_by_body: Variant = null) -> void:
	var actor: Dictionary=world.facts.actors[visit.actor_id]
	var deadline: int=int(need.started_tick)+_ticks(content.balance.amenity_flow.seek_seconds)
	var movement: Dictionary=world.facts.moves.get(actor.id,{})
	if not movement.is_empty():
		if movement.get("waiting_need_id","")!=need.id: return
		var failed: bool=not space.movement_failure(world,actor.id).is_empty()
		if world.sim_tick<deadline and not failed:
			need.queued_ticks = 0
			return
		if not space.cancel_ground_move(world,actor.id): return
		if failed:
			if need.phase=="local_travel":
				_record_failed_need_target(need,movement)
				need.facility_id=""; need.phase="local_wait"
			else:
				_leave_toilet_choice(world,need)
	if actor.location.kind!="floor": return
	var service: Dictionary=_amenity("toilet")
	var target: String=str(need.get("facility_id",""))
	if not target.is_empty() and world.facts.facilities.has(target):
		var layout: Dictionary=space.facility_layout(world,target)
		if space.at(world,actor.id,int(layout.floor_id),layout.patient_cell) and world.sim_tick<=deadline and _claim_need(world,visit,need,target,service): return
	if world.sim_tick>=deadline:
		_start_fallback(world,visit,need)
		return
	var room_id: String=str(need.get("toilet_room_id",""))
	if not room_id.is_empty() and (int(world.facts.rooms.get(room_id,{}).get("floor_id",0))!=int(actor.location.floor_id) or not space.room_use.reason(world,room_id).is_empty()):
		_leave_toilet_choice(world,need); room_id=""
	if room_id.is_empty():
		room_id=toilets.choose(world,actor.id,need.get("tried_toilets",[]),toilet_rooms_by_body)
		if room_id.is_empty():
			toilets.leave(world,actor.id)
			need.phase="returning"; need.facility_id=""; need.remaining_ticks=0
			visit.waiting_reason="没有其他可用卫生间，本次尝试结束"
			if not world.facts.staff.has(visit.actor_id) and need.get("owner_kind","")!="visitor": _dispatch_need(world,visit,need)
			return
		need.toilet_room_id=room_id
		need.facility_id=""; need.arrived_tick=-1
	var queue: Array=toilets.members(world,room_id)
	var joined: bool=actor.id in queue
	if not joined or need.phase!="local_travel":
		var layout: Dictionary=toilets.layout(world,room_id)
		if layout.is_empty():
			visit.waiting_reason="等待队尾有实际站立空间"
			return
		var points: Callable=func() -> Dictionary: return {actor.id:toilets.point(world,room_id,actor.id,layout)}
		var walk: Callable = func(id: String,floor_id: int,cell: Array) -> void:
			need.phase="local_wait" if joined else "area_travel"
			if _request_need_move(world,need,id,floor_id,cell).is_empty(): need.queued_ticks=0
		if not PhysicalQueue.advance(space,world,layout,queue,actor.id,[actor.id],need,points,walk): return
		if not joined:
			need.arrived_tick=world.sim_tick
			need.phase="local_wait"
			space.public_areas.changed(world)
	if not PhysicalQueue.is_head(queue,actor.id):
		need.queued_ticks+=1
		visit.waiting_reason="卫生间门外排队，保留原需求期限"
		return
	for id: String in space.room_use.facilities(world,room_id,["core:FUR07","core:AE03"]):
		var post: Dictionary=_need_post(world,visit.actor_id,id,need.get("failed_targets",[]))
		if post.is_empty(): continue
		need.facility_id=id; need.phase="local_travel"
		if space.at(world,actor.id,int(post.floor_id),post.patient_cell):
			if _claim_need(world,visit,need,id,service): return
		elif _request_need_move(world,need,actor.id,int(post.floor_id),post.patient_cell).is_empty():
			need.queued_ticks = 0
			return
	need.facility_id=""; need.phase="local_wait"
	need.queued_ticks+=1
	visit.waiting_reason="卫生间门外排队，保留原需求期限"

func _leave_toilet_choice(world: WorldState, need: Dictionary) -> void:
	toilets.leave(world,need.actor_id)
	need.erase("queue_area")
	var previous: String=str(need.get("toilet_room_id",""))
	var tried: Array=need.get_or_add("tried_toilets",[])
	if not previous.is_empty() and not previous in tried: tried.append(previous)
	need.toilet_room_id=""; need.facility_id=""; need.phase="seek"; need.arrived_tick=-1
	space.public_areas.changed(world)

func _dispatch_public_need(world: WorldState, visit: Dictionary, need: Dictionary) -> void:
	var actor: Dictionary = world.facts.actors[visit.actor_id]
	var deadline: int = int(need.started_tick)+_ticks(content.balance.amenity_flow.seek_seconds)
	var service: Dictionary = _amenity(need.purpose)
	var definitions: Array = [str(service.ordinary_facility_id),str(service.universal_facility_id)]
	var movement: Dictionary = world.facts.moves.get(actor.id,{})
	if not movement.is_empty() and (movement.get("waiting_need_id","")!=need.id or movement.has("detour") or movement.has("convoy") or movement.get("members",[actor.id])!=[actor.id]): return
	var failed: bool = not movement.is_empty() and not space.movement_failure(world,actor.id).is_empty()
	if not movement.is_empty() and world.sim_tick<deadline and not failed:
		need.queued_ticks=0
		return
	var valid_area: bool = not space.public_areas.region(world,need.area).is_empty()
	var target_facility: Dictionary = world.facts.facilities.get(str(need.get("facility_id","")),{})
	var invalid_target: bool = not str(need.get("facility_id","")).is_empty() and (target_facility.is_empty() or target_facility.get("failed",false) or HospitalRemodel.blocked(world,str(need.facility_id)))
	if not movement.is_empty() and (world.sim_tick>=deadline or not valid_area or invalid_target or failed):
		if not space.cancel_ground_move(world,actor.id): return
		if world.sim_tick<deadline:
			if failed: _record_failed_need_target(need,movement)
			if need.phase=="area_travel" or not valid_area: need.area = {}; need.arrived_tick = -1
			need.facility_id = ""
			need.phase = "local_wait"
			space.public_areas.changed(world)
	if actor.location.kind!="floor" or world.facts.moves.has(actor.id):
		need.queued_ticks = 0
		return
	# Equality permits only a real in-region use opportunity, not renewed travel.
	if world.sim_tick>deadline or (world.sim_tick==deadline and not space.public_areas.contains(world,need.area,actor.id)):
		_start_fallback(world,visit,need)
		return
	var failed_targets: Array = need.get("failed_targets",[])
	var fixtures: Array = space.public_areas.facilities(world,need.area,definitions)
	if not failed_targets.is_empty():
		fixtures = fixtures.filter(func(id: String)->bool:
			var layout: Dictionary = space.facility_layout(world,id)
			return not [int(layout.floor_id),layout.patient_cell] in failed_targets)
	if int(need.area.get("floor_id",0))!=int(actor.location.floor_id) or fixtures.is_empty() or (space.public_areas.contains(world,need.area,actor.id) and not space.public_areas.compatible_geometry(world,need.area,definitions,[actor.id])):
		if world.sim_tick==deadline:
			_start_fallback(world,visit,need)
			return
		var room_kinds: Array = ["","core:rest","core:toilet"]
		var selected: Dictionary = space.public_areas.select(world,actor.id,definitions,room_kinds,need.purpose,[],HospitalTransit.MAX_TICK,{},true,[],failed_targets)
		if selected.is_empty():
			_start_fallback(world,visit,need)
			return
		need.area = selected.area
		fixtures = space.public_areas.facilities(world,need.area,definitions)
		need.arrived_tick = -1
		space.public_areas.leave_queue(world,need)
		need.phase = "area_travel"
		space.public_areas.changed(world)
	if need.phase=="local_travel" and not str(need.get("facility_id","")).is_empty():
		var target: String = str(need.facility_id)
		if world.facts.facilities.has(target):
			var layout: Dictionary = space.facility_layout(world,target)
			if space.at(world,actor.id,int(layout.floor_id),layout.patient_cell) and _claim_need(world,visit,need,target,service): return
		need.facility_id = ""
		space.public_areas.changed(world)
	need.phase = "local_wait"
	var walk: Callable = func(id: String,floor_id: int,cell: Array) -> void:
		if world.sim_tick<deadline: _request_need_move(world,need,id,floor_id,cell)
	if space.public_areas.wait_in_queue(world,need,fixtures,walk):
		if int(need.arrived_tick)<0: need.arrived_tick=world.sim_tick
		var facility_id: String=need.queue_facility_id
		if space.public_areas.is_service_head(world,need,facility_id) and (world.sim_tick==deadline or space.public_areas.should_recheck(world,need,definitions)):
			var post: Dictionary=_need_post(world,actor.id,facility_id,failed_targets)
			if not post.is_empty():
				if space.at(world,actor.id,int(post.floor_id),post.patient_cell):
					if _claim_need(world,visit,need,facility_id,service): return
				elif world.sim_tick<deadline and _request_need_move(world,need,actor.id,int(post.floor_id),post.patient_cell).is_empty():
					need.facility_id=facility_id
					need.queued_ticks=0
					need.phase="local_travel"
					space.public_areas.changed(world)
					return
			space.public_areas.remember_wait(world,need,definitions)
	need.facility_id = ""
	if world.sim_tick==deadline:
		_start_fallback(world,visit,need)
		return
	if need.has("queue_facility_id"):
		need.queued_ticks=0 if world.facts.moves.has(actor.id) else int(need.queued_ticks)+1
		visit.waiting_reason = "等待饮水队伍前进"
	else:
		_wait_need(world,visit,need)

func _request_need_move(world: WorldState, need: Dictionary, actor_id: String, floor_id: int, cell: Array) -> String:
	var current: Dictionary = world.facts.moves.get(actor_id,{})
	if current.get("waiting_need_id","")==need.id and int(current.target_floor)==floor_id and current.target_cell==cell: return ""
	var local: bool = need.purpose=="water" and need.phase in ["area_travel","local_wait","local_travel"]
	var reason: String = space.request_floor_move(world,actor_id,floor_id,cell) if local else space.request_move(world,actor_id,floor_id,cell)
	var movement: Dictionary = world.facts.moves.get(actor_id,{})
	if reason.is_empty() and not movement.is_empty() and int(movement.target_floor)==floor_id and movement.target_cell==cell: movement.waiting_need_id = need.id
	return reason

func _record_failed_need_target(need: Dictionary, movement: Dictionary) -> void:
	var targets: Array = need.get_or_add("failed_targets",[])
	var target: Array = [int(movement.target_floor),movement.target_cell.duplicate()]
	if not target in targets: targets.append(target)

func _need_post(world: WorldState, actor_id: String, facility_id: String, failed_targets: Array) -> Dictionary:
	if HospitalRemodel.blocked(world,facility_id) or _occupied(world,facility_id,actor_id): return {}
	if not space.facility_geometry_quote(world,facility_id,actor_id).ok: return {}
	var layout: Dictionary = space.facility_layout(world,facility_id)
	var floor_id: int = int(layout.floor_id)
	if [floor_id,layout.patient_cell] in failed_targets: return {}
	return {"floor_id":floor_id,"patient_cell":layout.patient_cell}

func _claim_need(world: WorldState, visit: Dictionary, need: Dictionary, facility_id: String, service: Dictionary) -> bool:
	if _occupied(world,facility_id,visit.actor_id) or HospitalRemodel.blocked(world,facility_id) or world.facts.facilities.get(facility_id,{}).get("failed",true): return false
	if need.purpose=="toilet":
		if not PhysicalQueue.is_head(toilets.members(world,str(need.get("toilet_room_id",""))),visit.actor_id): return false
	elif not space.public_areas.is_service_head(world,need,facility_id): return false
	if not space.reserve_facility(world,facility_id,visit.actor_id,visit.actor_id).is_empty(): return false
	need.facility_id = facility_id
	need.phase = "using"
	if need.purpose=="toilet": toilets.leave(world,visit.actor_id)
	else: space.public_areas.leave_queue(world,need)
	need.queued_ticks = 0
	need.remaining_ticks = _ticks(service.ordinary_seconds)
	need.use_started_tick=world.sim_tick
	need.scene_id = "" if world.facts.staff.has(visit.actor_id) or need.get("owner_kind","")=="visitor" else _scene(need.purpose,visit.personality_id)
	space.public_areas.changed(world)
	return true

func _wait_need(world: WorldState, visit: Dictionary, need: Dictionary) -> void:
	var actor: Dictionary = world.facts.actors[visit.actor_id]
	need.queued_ticks += 1
	visit.waiting_reason = "本区等待生活设施"
	if not space.public_areas.safe_wait(world,actor.id,int(actor.location.floor_id),actor.location.cell):
		var point: Dictionary = space.public_areas.waiting_point(world,actor.id,need.area)
		if not point.is_empty(): _request_need_move(world,need,actor.id,int(point.floor_id),point.cell)
		if world.facts.moves.has(actor.id): need.queued_ticks = 0

# Portable fallback owns safety, not arrival in a facility area.
func _try_finish_fallback_travel(world: WorldState, actor_id: String, need_id: String) -> bool:
	var movement: Dictionary = world.facts.moves.get(actor_id,{})
	if movement.is_empty() or movement.get("waiting_need_id","")!=need_id or movement.has("detour") or movement.has("convoy") or movement.get("members",[actor_id])!=[actor_id]: return false
	var actor: Dictionary = world.facts.actors[actor_id]
	if actor.location.kind!="floor" or actor.get("posture","standing")=="lying": return false
	var cursor: int = int(movement.get("cursor",0))
	var path: Array = movement.get("path",[])
	if cursor>=0 and cursor<path.size() and path[cursor].kind!="floor": return false
	return space.public_areas.safe_wait(world,actor_id,int(actor.location.floor_id),actor.location.cell) and space.cancel_ground_move(world,actor_id)

func _start_fallback(world: WorldState, visit: Dictionary, need: Dictionary) -> void:
	if need.purpose=="toilet": toilets.leave(world,visit.actor_id)
	else: space.public_areas.leave_queue(world,need)
	if world.facts.moves.has(visit.actor_id) or world.facts.actors[visit.actor_id].location.kind!="floor": return
	if world.facts.staff.has(visit.actor_id) or need.get("owner_kind","")=="visitor":
		need.phase="returning"
		need.remaining_ticks=0
		visit.waiting_reason="本次生活设施尝试结束，安全离位后返岗"
		space.public_areas.changed(world)
		return
	var actor: Dictionary = world.facts.actors[visit.actor_id]
	if not space.public_areas.safe_wait(world,actor.id,int(actor.location.floor_id),actor.location.cell):
		if need.phase!="fallback_travel":
			need.phase = "fallback_travel"
			need.facility_id = ""
			need.queued_ticks = 0
			space.public_areas.changed(world)
		var local: Dictionary = space.public_areas.current_area(world,actor.id)
		# This is only a safe departure, never fresh facility-seeking time.
		var point: Dictionary = {}
		if not local.is_empty():
			var safety: Dictionary = need.duplicate()
			safety.area = local
			if space.public_areas.should_recheck(world,safety,[],[],{"safe_fallback":true}):
				point = space.public_areas.waiting_point(world,actor.id,local)
				if point.is_empty(): space.public_areas.remember_wait(world,safety,[],[],{"safe_fallback":true})
		if point.is_empty():
			point = space.public_areas.nearby_waiting_point(world,actor.id)
		if not point.is_empty():
			visit.waiting_reason = _request_need_move(world,need,actor.id,int(point.floor_id),point.cell)
		else:
			visit.waiting_reason = "附近暂无安全位置，等待通路空出"
		return
	need.facility_id = ""
	need.phase = "fallback"
	space.public_areas.changed(world)
	need.queued_ticks = 0
	need.remaining_ticks = _ticks(content.balance.amenity_flow.fallback_seconds)
	visit.waiting_reason = "使用随身生活用品，保留原票号"

func _complete_need(world: WorldState, visit: Dictionary, need: Dictionary) -> void:
	if world.facts.staff.has(visit.actor_id) or need.get("owner_kind","")=="visitor":
		if environment!=null: environment.record_use(world,str(need.purpose)+"_completed",need.facility_id,need.id)
		need.completed_tick=world.sim_tick
		need.phase="returning"
		need.remaining_ticks=0
		space.public_areas.changed(world)
		return
	if need.phase=="fallback":
		visit.anger = minf(100.0,float(visit.anger)+float(content.balance.amenity_flow.fallback_anger))
	elif environment!=null:
		environment.record_use(world,str(need.purpose)+"_completed",need.facility_id,need.id)
	need.phase = "returning"
	need.remaining_ticks = 0
	visit.waiting_reason = "生活服务结束，返回当前合法候诊区域"
	_dispatch_need(world,visit,need)

# Standing and lying bodies, and the convoy index, cover the point half a
# clearance square from each member's anchor. Exact distance uses the anchor.
func _condition_actors(world: WorldState, floor_id: int, cell: Array) -> Array:
	space._ensure_actor_index(world)
	var max_center_offset: float = ceilf(content.max_body_width_or_depth_m/HospitalSpace.CELL_METERS)*0.5
	var radius: float = float(content.balance.patient_behavior.crowd_radius_cells)+max_center_offset+0.001
	var center: Vector2 = Vector2(float(cell[0]),float(cell[1]))
	var ids: Dictionary = {}
	for owner: String in space._actor_index.candidates(floor_id,Rect2(center-Vector2.ONE*radius,Vector2.ONE*radius*2.0)):
		for id: String in space._convoy_members.get(owner,[owner]): ids[id] = true
	var actors: Array = []
	for id: String in ids:
		if not world.facts.staff.has(id): actors.append(world.facts.actors[id])
	return actors

# Purpose owners distinguish a stationary patient in service from an idle body.
# This view lives only within the existing synchronous seat-query scope.
func _busy_friend_actors(world: WorldState) -> Dictionary:
	var busy: Dictionary = {}
	for id: String in world.active_visit_ids(false):
		var patient: Dictionary = world.facts.visits[id]
		var ticket: Dictionary = world.facts.tickets.get(patient.get("ticket_id",""),{})
		if not _waiting_ticket(world,patient) or int(ticket.get("called_tick",-1))>=0 or world.facts.preparations.has(patient.id) or world.facts.get("waiting_life",{}).get("needs",{}).has(patient.id) or (floor_guidance!=null and floor_guidance.working(world,patient.id)):
			busy[patient.actor_id] = true
	for stay: Dictionary in world.facts.get("visitors",{}).get("stays",{}).values():
		if stay.phase!="waiting" or not stay.life_task.is_empty(): busy[stay.actor_id] = true
	return busy

func _idle_public_friend(world: WorldState, actor: Dictionary) -> bool:
	if actor.location.kind!="floor": return false
	# A convoy follower has no own moves key. Query its real owner without
	# cancelling, retargeting or otherwise changing the journey.
	if world.facts.moves.has(actor.id) or not space.movement._member_owner(world,actor.id).is_empty(): return false
	var busy: Dictionary = space.read_view(world,"waiting_busy_friends",_busy_friend_actors.bind(world))
	if busy.has(actor.id): return false
	var point:=Vector2i(roundi(actor.location.cell[0]),roundi(actor.location.cell[1]))
	return space.public_areas.public_point(world,int(actor.location.floor_id),point)

func _conditions(world: WorldState, visit: Dictionary, facility: Dictionary, cell: Array, observation: Dictionary) -> Dictionary:
	var nearby: int = 0
	var friendly: bool = false
	var radius: float = float(content.balance.patient_behavior.crowd_radius_cells)
	var crowded_at: int = int(content.balance.patient_behavior.crowded_neighbors_min)
	for actor: Dictionary in _condition_actors(world,int(facility.floor_id),cell):
		if actor.id==visit.actor_id or world.facts.staff.has(actor.id) or actor.location.kind!="floor" or int(actor.location.floor_id)!=int(facility.floor_id): continue
		if Vector2(float(actor.location.cell[0]),float(actor.location.cell[1])).distance_to(Vector2(float(cell[0]),float(cell[1])))>radius: continue
		var pair: Array = [visit.actor_id,actor.id]
		pair.sort()
		var relationship: Variant = world.facts.get("relationships",{}).get(":".join(pair),{})
		var possible_friend: bool = relationship is Dictionary and relationship.get("kind","")=="friend" and _idle_public_friend(world,actor)
		if nearby>=crowded_at and not possible_friend: continue
		if not space.nearby_reachable(world,visit.actor_id,int(facility.floor_id),Vector2i(int(cell[0]),int(cell[1])),Vector2i(roundi(actor.location.cell[0]),roundi(actor.location.cell[1])),radius): continue
		nearby += 1
		if possible_friend: friendly = true
		if nearby>=crowded_at and friendly: break
	var conditions: Dictionary = _seat_observation_conditions(visit,facility,observation)
	conditions.less_crowded = nearby<int(content.balance.patient_behavior.crowded_neighbors_min)
	conditions.friendly_neighbor = friendly
	return conditions

func _seat_observation_conditions(visit: Dictionary, facility: Dictionary, observation: Dictionary) -> Dictionary:
	return {"quiet":float(observation.noise)<=0,
		"calm_available":facility.definition_id=="core:FUR49" and float(visit.anger)>=float(content.balance.seat_choice.calm_minimum_anger) and not visit.get("chair_calm_claimed",false),
		"noise_reduction":facility.definition_id=="core:FUR50" and float(observation.noise)>0,"clean_ground":bool(observation.clean),
		"decor_nearby":observation.get("decor_nearby",false),"casual_scene_nearby":observation.get("casual_scene_nearby",false)}

func _preferred(_world: WorldState, visit: Dictionary, facility: Dictionary, observation: Dictionary) -> bool:
	var preferences: Array = content.definition("species",_world.facts.actors[visit.actor_id].species_id).get("preferences",[])
	if preferences.is_empty(): return true
	var function: String = str(content.facility_definition(facility.definition_id).get("environment_function",""))
	for preference: String in preferences:
		var sample: String = PREFERENCE_SAMPLES.get(preference,"")
		var matches: bool = bool(observation.get(sample,false))
		if function=="seat_shade" and sample in ["light","shade"]: matches = sample=="shade"
		elif function in ["seat_moist","seat_dry"] and sample in ["moist","dry"]: matches = function=="seat_"+sample
		elif function=="seat_cool" and sample=="cool": matches = true
		if preference in facility.get("preferences",[]) or matches: return true
	return false

func _environment(world: WorldState, actor_id: String, floor_id: int, cell: Array) -> Dictionary:
	# Seat consumers use values and preferences. Their reachable crowd/friend
	# conditions are computed separately, so do not acquire unused people detail.
	if environment!=null:
		return environment.sample_at(world,floor_id,cell,actor_id)
	return {"value":float(content.balance.environment.base)+float(content.balance.environment.clean_bonus),"noise":0.0,"dirt":false,"clean":true,"water":false}

func _chair(definition_id: String) -> Dictionary:
	for variant: Dictionary in content.catalog.get("chair_variants",[]):
		if variant.definition_id==definition_id: return variant
	return {}

func _amenity(purpose: String) -> Dictionary:
	return content.amenity_service(purpose)

func _scene(purpose: String, personality_id: String) -> String:
	return content.amenity_scene(purpose,personality_id)

func _ticks(seconds: Variant) -> int:
	return ceili(float(seconds)/WorldState.TICK_SECONDS)

func _natural(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value)>=0 and float(value)<=1000000000000.0 and float(value)==floor(float(value))

func _result(world: WorldState, accepted: bool, code: String, reason: String, changed: Array = []) -> CommandResult:
	return CommandResult.new(accepted,code,reason,changed,world.revision)
