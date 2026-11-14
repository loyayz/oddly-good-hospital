class_name HospitalExperience
extends RefCounted

const EMPTY_MAP: Dictionary = {}
const REST_PHASES: Array = ["rest","sleep","offsite"]
const GUIDANCE_WAITS: Array = ["wait_desk","desk_queue","to_counter","blocked_destination"]
const DOCTOR_WAITS: Array = ["gp","consult","outpatient"]

const REASON_PRIORITY: Dictionary = {"core:JC08":0,"core:JC04":0,"core:JC07":0,"core:JC06":2,"core:JC05":2}

var content: HospitalContent
var clinic: RefCounted
var waiting_life: HospitalWaitingLife
var environment: RefCounted
var sample_workers_enabled: bool = true
var sample_worker_tasks: int = 4
var sample_worker_diagnostics: bool = false
var _worker_sample_batch: RefCounted
var _pruned_boundary: Array = []
var _anger_causes: Dictionary = {}
var _sampled_experiences: Dictionary = {}
var _next_patient_sample: int = -1

func _init(database: HospitalContent) -> void:
	content = database
	for cause: Dictionary in content.balance.get("anger",{}).get("causes",[]):
		_anger_causes.get_or_add(cause.id,{"grace_ticks":_ticks(cause.grace_seconds),"per_update":float(cause.per_update)})

func ensure(world: WorldState, visit_ids: Array = []) -> void:
	if not world.facts.has("patient_experience"):
		world.facts.patient_experience = {"experience":{},"cases":[],"staff_jobs":{},"staff_consumed":{},"staff_days":{}}
	var state: Dictionary = world.facts.patient_experience
	for visit_id: String in (world.active_visit_ids() if visit_ids.is_empty() else visit_ids):
		if not state.experience.has(visit_id):
			var visit: Dictionary = world.facts.visits[visit_id]
			if visit.phase=="departed": continue
			state.experience[visit_id] = {"visit_id":visit_id,"phase":visit.phase,"phase_started_tick":world.sim_tick,
				"phase_totals":{},"details":[],"early_details_merged":false,"retired_tickets":{},"excess_wait_ticks":0,"environment_score":null,
				"helps":{},"unhandled":{},"broken_promises":{},"started_services":{},"completed_services":{},"staff_ids":[],
				"next_anger_tick":world.sim_tick+_ticks(content.balance.anger.update_seconds),"last_progress_tick":world.sim_tick,"closed_tick":-1}
			_next_patient_sample = mini(_next_patient_sample,int(state.experience[visit_id].next_anger_tick))

func sample(world: WorldState) -> void:
	var state: Dictionary = world.facts.patient_experience
	var experiences: Dictionary = state.experience
	var visits: Dictionary = world.facts.visits
	var now: int = world.sim_tick
	var due_visits: Array[String] = []
	var sample_ids: Array = world.pending_fact_ids("experience_phases","visit_phases",visits,self)
	if now>=_next_patient_sample or not is_same(_sampled_experiences,experiences):
		_sampled_experiences = experiences
		_next_patient_sample = now+_ticks(content.balance.anger.update_seconds)
		sample_ids = world.active_visit_ids()
	else:
		sample_ids.sort()
	for visit_id: String in sample_ids:
		var experience: Variant = experiences.get(visit_id)
		if experience==null or experience.is_empty() or int(experience.closed_tick)>=0 or not visits.has(visit_id): continue
		var visit: Dictionary = visits[visit_id]
		if visit.has("continuation_complaint") and not experience.unhandled.has("original_doctor_absent"):
			experience.unhandled.original_doctor_absent={"staff_id":str(visit.continuation_complaint.doctor_id),"tick":int(visit.continuation_complaint.tick),"reason":"第三日原医生仍未在班"}
		if experience.phase!=visit.phase: _track_phase(world,visit,experience)
		var due: int = int(experience.next_anger_tick)
		if now>=due: due_visits.append(visit_id)
		else: _next_patient_sample = mini(_next_patient_sample,due)
	if not due_visits.is_empty(): _sample_patients(world,due_visits)

	var staff_ids: Array = world.ids("staff")
	if staff_ids.is_empty(): return
	# All employees in this synchronous sample share the same hospital day.
	var day_key: String = str(now/WorldState.TICKS_PER_DAY)
	if not state.staff_days.has(day_key): state.staff_days[day_key] = {}
	var days: Dictionary = state.staff_days[day_key]
	var staff_records: Dictionary = world.facts.staff
	for staff_id: String in staff_ids:
		if not days.has(staff_id): days[staff_id] = {"energy_total":0.0,"ticks":0,"rest_ticks":0,"required_rest_ticks":0}
		var daily: Dictionary = days[staff_id]
		var staff: Dictionary = staff_records[staff_id]
		var energy: float = float(staff.energy)
		daily.energy_total += energy
		daily.ticks += 1
		var task: Dictionary = staff.get("life_task",EMPTY_MAP)
		if task.get("phase","") in REST_PHASES: daily.rest_ticks += 1
		if not staff.get("on_shift",false) or energy<=35.0: daily.required_rest_ticks += 1

func _sample_patients(world: WorldState, due_visits: Array[String]) -> void:
	if environment!=null: environment.begin_query(world)
	var visit_places: Array = []
	var use_batch: bool = sample_workers_enabled and environment!=null and environment.get_script()==preload("res://game/operations/environment_service.gd") and environment.space!=null and environment.space.get_script()==preload("res://game/building/hospital_space.gd")
	if use_batch:
		if _worker_sample_batch==null: _worker_sample_batch = preload("res://game/operations/environment_sample_batch.gd").new()
		use_batch = _worker_sample_batch.prepare(world,environment,due_visits,sample_worker_tasks,sample_worker_diagnostics,visit_places)
		if use_batch: _worker_sample_batch.begin_apply()
	var experiences: Dictionary = world.facts.patient_experience.experience
	var visits: Dictionary = world.facts.visits
	var tickets: Dictionary = world.facts.tickets
	var needs: Dictionary = world.facts.get("waiting_life",{}).get("needs",{})
	var incidents: Dictionary = world.facts.get("incidents",{})
	var next_tick: int = world.sim_tick+_ticks(content.balance.anger.update_seconds)
	var personalities: Dictionary = {}
	var observations: Dictionary = {}
	var first_text_cause: Dictionary = {"":""}
	for index: int in due_visits.size():
		var visit_id: String = due_visits[index]
		var visit: Dictionary = visits[visit_id]
		var experience: Dictionary = experiences[visit_id]
		var observation: Dictionary = EMPTY_MAP
		if use_batch:
			if visit_places[index]!=null: observation = _worker_sample_batch.consume(environment,visit_places[index])
		else:
			var geometry: HospitalSpace = environment.space if environment is HospitalEnvironment else (waiting_life.space if waiting_life!=null else null)
			var place: Variant = HospitalEnvironment.patient_observation_place(world,visit,geometry)
			if place!=null:
				if not observations.has(place): observations[place] = _environment(world,place.x,[place.y,place.z])
				observation = observations[place]
		experience.next_anger_tick = next_tick
		var personality_id: String = visit.personality_id
		if not personalities.has(personality_id): personalities[personality_id] = content.definition("patient_personalities",personality_id)
		var need: Dictionary = needs.get(visit_id,EMPTY_MAP)
		var ticket: Dictionary = tickets.get(visit.get("ticket_id",""),EMPTY_MAP)
		_apply_patient_sample(world,visit,observation,personalities[personality_id],need,ticket)
		if visit.phase in ["departed","leaving"]: continue
		var reason: String = str(visit.get("waiting_reason",""))
		var id: String = "core:JC06"
		if need.is_empty():
			if not first_text_cause.has(reason):
				var matches: Array[String] = _text_reason_ids(reason)
				first_text_cause[reason] = "" if matches.is_empty() else matches[0]
			id = first_text_cause[reason]
			if id.is_empty() and not incidents.get(visit.actor_id,EMPTY_MAP).is_empty(): id = "core:JC07"
			if id.is_empty() and not ticket.is_empty(): id = "core:JC05"
		if id.is_empty(): continue
		var details: Array = experience.details
		if not details.is_empty() and details[-1].kind=="cause" and details[-1].cause_id==id: continue
		var text: String = reason if not reason.is_empty() else content.definition("journey_reason_cards",id).name
		_detail(experience,{"kind":"cause","tick":world.sim_tick,"cause_id":id,"text":text})
	if use_batch: _worker_sample_batch.end_apply(environment)
	if environment!=null: environment.end_query()

func _moving(world: WorldState, actor_id: String) -> bool:
	return world.facts.moves.has(actor_id) or (waiting_life!=null and not waiting_life.space.movement._member_owner(world,actor_id).is_empty())

func settle(world: WorldState) -> void:
	for visit_id: String in world.pending_fact_ids("experience_departures","visits",world.facts.visits,self):
		if not world.facts.visits.has(visit_id): continue
		var visit: Dictionary = world.facts.visits[visit_id]
		if not world.facts.patient_experience.experience.has(visit_id): continue
		var experience: Dictionary = world.facts.patient_experience.experience[visit_id]
		if visit.phase=="departed" and int(experience.closed_tick)<0:
			_track_phase(world,visit,experience)
			experience.closed_tick = world.sim_tick
			experience.final_score = patient_rating(world,visit_id)
			experience.final_result = visit.final_result
			experience.staff_names = {}
			for staff_id: String in experience.staff_ids: experience.staff_names[staff_id] = world.facts.actors[staff_id].name
			experience.charges = _charges(world,visit)
			world.facts.patient_experience.cases.append({"visit_id":visit_id,"tick":world.sim_tick,"day":world.sim_tick/WorldState.TICKS_PER_DAY,
				"result":visit.final_result,"treated":not visit.attempt_ids.is_empty(),"rating":experience.final_score.duplicate(true)})
	for source: String in ["environment","maintenance"]:
		for receipt_id: String in world.completion_receipt_ids(source):
			var receipt: Dictionary = world.facts.get(source,{}).get("receipts",{}).get(receipt_id,{})
			if receipt.is_empty() or int(receipt.tick)/WorldState.TICKS_PER_DAY<maxi(0,world.sim_tick/WorldState.TICKS_PER_DAY-int(content.balance.ratings.window_days)): continue
			if world.facts.patient_experience.staff_consumed.has(str(receipt.get("staff_id",""))+":"+str(receipt.id)): continue
			if world.facts.staff.has(receipt.get("staff_id","")):
				var job: Dictionary = receipt.duplicate(true)
				job.success = true
				_record_staff_job(world,job)
	_prune(world)

func service_started(world: WorldState, session: Dictionary) -> void:
	var experience: Dictionary = world.facts.patient_experience.experience[session.visit_id]
	if experience.started_services.has(session.id): return
	experience.started_services[session.id] = {"kind":session.kind,"tick":world.sim_tick,"facility_id":session.facility_id,"staff_ids":session.staff_ids.duplicate()}
	var visit: Dictionary = world.facts.visits[session.visit_id]
	retire_ticket(world,session.visit_id)
	for staff_id: String in session.staff_ids:
		if not staff_id in experience.staff_ids: experience.staff_ids.append(staff_id)
	var stage_key: String = str(session.kind)+":"+str(session.get("attempt_id",""))
	if not experience.get("service_relief",{}).has(stage_key):
		if not experience.has("service_relief"): experience.service_relief = {}
		experience.service_relief[stage_key] = true
		visit.anger = maxf(0.0,float(visit.anger)-float(content.balance.anger.new_service_relief))
	experience.last_progress_tick = world.sim_tick

func service_completed(world: WorldState, session: Dictionary) -> void:
	var experience: Dictionary = world.facts.patient_experience.experience[session.visit_id]
	if experience.completed_services.has(session.id): return
	experience.completed_services[session.id] = {"kind":session.kind,"tick":world.sim_tick,"staff_ids":session.staff_ids.duplicate(),"facility_id":session.facility_id,"attempt_id":session.get("attempt_id","")}
	experience.last_progress_tick = world.sim_tick
	for staff_id: String in session.staff_ids:
		var success: bool = true
		if session.kind=="outpatient": success = bool(world.facts.attempts[session.attempt_id].result)
		_record_staff_job(world,{"id":session.id,"staff_id":staff_id,"visit_id":session.visit_id,"kind":session.kind,"tick":world.sim_tick,"success":success,"attempt_id":session.get("attempt_id","")})
		if session.kind=="care": _record_help(world,session.visit_id,staff_id,session.id,"care")

func retire_ticket(world: WorldState, visit_id: String) -> void:
	var visit: Dictionary = world.facts.visits[visit_id]
	var data: Dictionary = world.facts.patient_experience.experience.get(visit_id,{})
	var ticket: Dictionary = world.facts.tickets.get(visit.get("ticket_id",""),{})
	if data.is_empty() or ticket.is_empty() or data.retired_tickets.has(ticket.id): return
	data.retired_tickets[ticket.id] = true
	data.excess_wait_ticks += maxi(0,int(ticket.get("waited_ticks",0))-_grace_ticks(str(ticket.kind)))

func patient_rating(world: WorldState, visit_id: String) -> Dictionary:
	var visit: Dictionary = world.facts.visits[visit_id]
	var data: Dictionary = world.facts.get("patient_experience",{}).get("experience",{}).get(visit_id,{})
	if data.is_empty(): return {"score":null,"samples":0,"status":"积累评价中","parts":{}}
	if int(data.closed_tick)>=0 and data.has("final_score"): return data.final_score.duplicate(true)
	var parts: Dictionary = {}
	var outcome: Variant = null
	if visit.phase in ["leaving","departed"]:
		if visit.final_result=="cured": outcome = content.balance.ratings.outcome_scores.cured
		elif visit.final_result in ["abandoned","abandoned_wait","wait_departure"]: outcome = 50
		elif visit.attempt_ids.size()>=int(content.balance.max_treatment_attempts): outcome = content.balance.ratings.outcome_scores.failed_after_attempts
		else: outcome = content.balance.ratings.outcome_scores.safe_referral
	if outcome!=null: parts.outcome = float(outcome)
	var excess: int = int(data.excess_wait_ticks)
	var ticket: Dictionary = world.facts.tickets.get(visit.get("ticket_id",""),{})
	if not ticket.is_empty() and not data.retired_tickets.has(ticket.id): excess += maxi(0,int(ticket.get("waited_ticks",0))-_grace_ticks(str(ticket.kind)))
	parts.flow = clampf(100.0-float(excess)*WorldState.TICK_SECONDS/float(content.balance.ratings.flow_seconds_per_point)-data.broken_promises.size()*float(content.balance.ratings.broken_promise_penalty),0.0,100.0)
	parts.care = clampf(float(content.balance.ratings.care_base)+data.helps.size()*float(content.balance.ratings.care_help_bonus)-data.unhandled.size()*float(content.balance.ratings.care_unhandled_penalty),0.0,100.0)
	if data.environment_score!=null: parts.environment = float(data.environment_score)
	return {"score":_weighted(parts,content.balance.ratings.weights.patient),"samples":1,"parts":parts,"status":"已离院" if visit.phase=="departed" else "进行中"}

func aggregate_rating(world: WorldState) -> Dictionary:
	var cases: Array = _window_cases(world)
	var totals: Dictionary = {}
	var counts: Dictionary = {}
	var treated: int = 0
	var cured: int = 0
	for record: Dictionary in cases:
		for part: String in record.rating.parts:
			totals[part] = float(totals.get(part,0.0))+float(record.rating.parts[part])
			counts[part] = int(counts.get(part,0))+1
		totals.patient = float(totals.get("patient",0))+float(record.rating.score)
		if record.treated:
			treated += 1
			if record.result=="cured": cured += 1
	var parts: Dictionary = {}
	if not cases.is_empty(): parts.patient = float(totals.patient)/cases.size()
	for key: String in ["flow","environment"]:
		if counts.has(key): parts[key] = float(totals[key])/int(counts[key])
	if treated>0: parts.clinical = float(cured+int(content.balance.ratings.clinical_prior_success))/float(treated+int(content.balance.ratings.clinical_prior_total))*100.0
	var experience: Variant = _staff_experience(world)
	if experience!=null: parts.staff_experience = experience
	var weights: Dictionary = content.balance.ratings.weights.hospital
	var score: Variant = _weighted(parts,weights)
	return {"score":score,"parts":parts,"samples":cases.size(),"stars":_stars(score) if cases.size()>=int(content.balance.ratings.minimum_samples) and score!=null else null,"window_days":int(content.balance.ratings.window_days),"status":"积累评价中" if cases.is_empty() else "已结算医院日"}

func staff_rating(world: WorldState, staff_id: String) -> Dictionary:
	var jobs: Array = world.facts.get("patient_experience",{}).get("staff_jobs",{}).get(staff_id,[])
	var total: int = 0
	var successful: int = 0
	var feedback: Array = []
	var visited: Dictionary = {}
	var first_day: int = maxi(0,world.sim_tick/WorldState.TICKS_PER_DAY-int(content.balance.ratings.window_days))
	for job: Dictionary in jobs:
		if int(job.tick)/WorldState.TICKS_PER_DAY<first_day: continue
		total += 1
		if job.success: successful += 1
		var visit_id: String = str(job.get("visit_id",""))
		if not visit_id.is_empty() and not visited.has(visit_id):
			visited[visit_id] = true
			var data: Dictionary = world.facts.patient_experience.experience.get(visit_id,{})
			if not data.is_empty():
				var helped: int = 0
				var unhandled: int = 0
				for source: Dictionary in data.helps.values():
					if source.get("staff_id","")==staff_id: helped += 1
				for source: Dictionary in data.unhandled.values():
					if source.get("staff_id","")==staff_id: unhandled += 1
				feedback.append(clampf(80.0+5.0*helped-10.0*unhandled,0.0,100.0))
	var parts: Dictionary = {}
	if total>0:
		if world.facts.staff.get(staff_id,{}).get("role","")=="doctor":
			var outcomes: Array = []
			for record: Dictionary in _window_cases(world):
				var case_visit: Dictionary = world.facts.visits[record.visit_id]
				for attempt_id: String in case_visit.attempt_ids:
					if staff_id in world.facts.attempts[attempt_id].staff_ids: outcomes.append(bool(world.facts.attempts[attempt_id].result))
			if not outcomes.is_empty():
				var cures: int = outcomes.count(true)
				parts.quality = float(cures+int(content.balance.ratings.clinical_prior_success))/float(outcomes.size()+int(content.balance.ratings.clinical_prior_total))*100.0
		else:
			parts.quality = float(successful+int(content.balance.ratings.job_prior_success))/float(total+int(content.balance.ratings.job_prior_total))*100.0
	if not feedback.is_empty(): parts.personal_feedback = _mean(feedback)
	var staff: Dictionary = world.facts.staff.get(staff_id,{})
	var weights: Dictionary = content.balance.ratings.weights.doctor if staff.get("role","")=="doctor" else content.balance.ratings.weights.staff
	var score: Variant = _weighted(parts,weights)
	return {"score":score,"parts":parts,"samples":total,"stars":_stars(score) if score!=null and total>=int(content.balance.ratings.minimum_samples) else null,"status":"积累评价中" if total==0 else "最近实际完成任务"}

func reason_cards(world: WorldState, visit_id: String) -> Array:
	var visit: Dictionary = world.facts.visits.get(visit_id,{})
	if visit.is_empty() or visit.phase in ["departed","leaving"]: return []
	var reason: String = str(visit.get("waiting_reason",""))
	var cards: Array = []
	for id: String in _reason_ids(world,visit,reason):
		var definition: Dictionary = content.definition("journey_reason_cards",id)
		var card: Dictionary = definition.duplicate(true)
		card.visit_id = visit_id
		card.reason = reason if not reason.is_empty() else definition.name
		card.ticket_id = str(visit.get("ticket_id",""))
		card.actor_id = visit.actor_id
		cards.append(card)
	return cards

func _reason_ids(world: WorldState, visit: Dictionary, reason: String) -> Array[String]:
	var ids: Array[String] = _text_reason_ids(reason)
	var need: Dictionary = world.facts.get("waiting_life",{}).get("needs",{}).get(visit.id,{})
	if not need.is_empty(): ids.push_front("core:JC06")
	if not world.facts.get("incidents",{}).get(visit.actor_id,{}).is_empty(): ids.append("core:JC07")
	if ids.is_empty() and world.facts.tickets.has(visit.get("ticket_id","")): ids.append("core:JC05")
	return ids

func _text_reason_ids(reason: String) -> Array[String]:
	var ids: Array[String] = []
	if "治疗包" in reason or "耗材" in reason: ids.append("core:JC09")
	if "床" in reason or "护理覆盖" in reason: ids.append("core:JC04")
	if "故障" in reason or "检修" in reason or "设备暂停" in reason: ids.append("core:JC02")
	if "路线" in reason or "通路" in reason or "展开" in reason or "身体" in reason or "墙" in reason: ids.append("core:JC03")
	if "职员" in reason or "当班" in reason or "资格" in reason or "医生" in reason or "护士" in reason: ids.append("core:JC01")
	return ids

func hospital_reasons(world: WorldState) -> Array:
	var grouped: Dictionary = {}
	for visit_id: String in world.active_visit_ids():
		for card: Dictionary in reason_cards(world,visit_id):
			if not grouped.has(card.id): grouped[card.id] = {"id":card.id,"name":card.name,"target_panel":card.target_panel,"visit_ids":[],"reason":card.reason}
			grouped[card.id].visit_ids.append(visit_id)
	var cards: Array = grouped.values()
	cards.sort_custom(func(a: Dictionary,b: Dictionary) -> bool:
		var left: int = REASON_PRIORITY.get(a.id,1)
		var right: int = REASON_PRIORITY.get(b.id,1)
		if left!=right: return left<right
		if a.visit_ids.size()!=b.visit_ids.size(): return a.visit_ids.size()>b.visit_ids.size()
		return a.id<b.id)
	return cards.slice(0,3)

func receipt(world: WorldState, visit_id: String) -> Dictionary:
	var visit: Dictionary = world.facts.visits.get(visit_id,{})
	var data: Dictionary = world.facts.get("patient_experience",{}).get("experience",{}).get(visit_id,{})
	if visit.is_empty() or data.is_empty(): return {}
	var result: Dictionary = {"visit_id":visit_id,"actor_name":world.facts.actors[visit.actor_id].name,"phase":visit.phase,"phase_totals":data.phase_totals.duplicate(true),"details":data.details.duplicate(true),"early_details_merged":data.early_details_merged,"rating":patient_rating(world,visit_id),"reasons":reason_cards(world,visit_id),"closed_tick":data.closed_tick}
	if int(data.closed_tick)>=0:
		result.merge({"result":data.final_result,"staff_names":data.staff_names.duplicate(true),"charges":data.charges.duplicate(true)},true)
	else:
		result.phase_totals[data.phase] = int(result.phase_totals.get(data.phase,0))+maxi(0,world.sim_tick-int(data.phase_started_tick))
		result.charges = _charges(world,visit)
	return result

func summary(world: WorldState) -> Dictionary:
	return {"hospital_rating":aggregate_rating(world),"reasons":hospital_reasons(world)}

func patient_summary(world: WorldState, visit_id: String) -> Dictionary:
	var visit: Dictionary = world.facts.visits.get(visit_id,{})
	if visit.is_empty(): return {}
	var anger: float = float(visit.anger)
	var thresholds: Array = content.balance.anger.thresholds
	var environmental_reason: String = ""
	var location: Dictionary = world.facts.actors.get(visit.actor_id,{}).get("location",{})
	if location.get("kind","")=="floor" and not visit.phase in ["leaving","departed"]:
		var observation: Dictionary = _environment(world,int(location.floor_id),location.cell)
		if not bool(observation.get("clean",true)): environmental_reason = "附近有垃圾"
		elif int(observation.get("noise",0))>0: environmental_reason = "附近太吵"
	return {"personality_id":visit.personality_id,"anger":anger,"mood":clampf(100.0-anger,0.0,100.0),"expression":"平静" if anger<float(thresholds[0]) else "烦躁" if anger<float(thresholds[1]) else "生气" if anger<float(thresholds[2]) else "请求帮助","environment_reason":environmental_reason,"rating":patient_rating(world,visit_id),"reasons":reason_cards(world,visit_id)}

func validate(world: WorldState) -> String:
	var state: Variant = world.facts.get("patient_experience")
	if not state is Dictionary or not world.facts.get("floors") is Dictionary or not world.facts.floors.get("overrides") is Dictionary or not world.facts.get("rooms") is Dictionary or not world.facts.get("visits") is Dictionary or not world.facts.get("staff") is Dictionary: return "缺少就诊体验事实"
	for collection: String in ["experience","staff_jobs","staff_consumed","staff_days"]:
		if not state.get(collection) is Dictionary: return "就诊体验集合无效："+collection
	if not state.get("cases") is Array: return "医院评分窗口无效"
	for visit_id: Variant in state.experience:
		var data: Variant = state.experience[visit_id]
		if not visit_id is String or not world.facts.visits.has(visit_id) or not data is Dictionary or not data.get("details") is Array or data.details.size()>int(content.balance.journey_review.details_per_visit) or not data.get("phase_totals") is Dictionary or not _natural(data.get("excess_wait_ticks")): return "就诊体验进度无效"
		if not data.has("environment_score") or (data.environment_score!=null and (not _natural(data.environment_score) or int(data.environment_score)>100)): return "就诊环境分无效"
		for field: String in ["helps","unhandled","broken_promises","started_services","completed_services","retired_tickets"]:
			if not data.get(field) is Dictionary: return "体验来源集合无效："+field
	for staff_id: Variant in state.staff_jobs:
		if not staff_id is String or not world.facts.staff.has(staff_id) or not world.facts.staff[staff_id] is Dictionary or not state.staff_jobs[staff_id] is Array or state.staff_jobs[staff_id].size()>int(content.balance.ratings.staff_job_limit): return "员工评价窗口引用无效"
		for record: Variant in state.staff_jobs[staff_id]:
			if not record is Dictionary: return "员工评价窗口记录无效"
	var cases: Dictionary = {}
	for record: Variant in state.cases:
		if not record is Dictionary or not record.get("visit_id") is String or not world.facts.visits.has(record.get("visit_id","")) or cases.has(record.visit_id) or not _natural(record.get("tick")) or not _natural(record.get("day")) or not record.get("treated") is bool or not record.get("rating") is Dictionary: return "病例评分窗口无效"
		cases[record.visit_id] = true
	return ""

func _record_help(world: WorldState, visit_id: String, staff_id: String, source_id: String, stage: String) -> void:
	var data: Dictionary = world.facts.patient_experience.experience[visit_id]
	var key: String = stage+":"+staff_id
	if not data.helps.has(key): data.helps[key] = {"source_id":source_id,"staff_id":staff_id,"stage":stage,"tick":world.sim_tick}

func _apply_patient_sample(world: WorldState, visit: Dictionary, observation: Dictionary, personality: Dictionary = EMPTY_MAP, need: Variant = null, ticket: Variant = null) -> void:
	var facts: Dictionary = world.facts
	var balance: Dictionary = content.balance
	if need==null: need = facts.get("waiting_life",EMPTY_MAP).get("needs",EMPTY_MAP).get(visit.id,EMPTY_MAP)
	if ticket==null: ticket = facts.tickets.get(visit.get("ticket_id",""),EMPTY_MAP)
	var guidance_phase: String = ""
	var queued: bool = (need.is_empty() and not ticket.is_empty() and str(visit.phase).begins_with("wait_")
		and ticket.get("pause_reasons",EMPTY_MAP).is_empty()
		and (not ticket.get("service_assigned",false) or int(ticket.get("called_tick",-1))<0))
	if queued:
		var guidance: Dictionary = facts.get("floor_guidance",EMPTY_MAP).get("visits",EMPTY_MAP).get(visit.id,EMPTY_MAP)
		if guidance.get("ticket_id","")==ticket.id: guidance_phase = str(guidance.phase)
		queued = guidance_phase!="working"
	var anger_rules: Dictionary = balance.anger
	if personality.is_empty(): personality = content.definition("patient_personalities",visit.personality_id)
	var decay: float = float(anger_rules.natural_decay)*float(personality.anger_decay_multiplier)
	if observation.is_empty() and need.is_empty() and not queued:
		visit.anger = clampf(float(visit.anger)-decay,0.0,100.0)
		return
	var actor: Dictionary = facts.actors[visit.actor_id]
	var posture: String = actor.get("posture","standing")
	var standing_wait: bool = queued and posture=="standing"
	var observed_floor: bool = observation.get("status","")=="current"
	var eligible_for_score: bool = observed_floor and (queued or posture=="lying")
	var stationary: bool = (eligible_for_score or standing_wait) and actor.location.kind=="floor" and not _moving(world,visit.actor_id)
	if eligible_for_score and stationary:
		var rated: bool = queued
		if posture=="lying":
			var stay: Dictionary = world.ward_stay_for_visit(visit.id)
			rated = not stay.is_empty() and actor.get("support_facility_id","")==stay.bed_id
		if rated:
			facts.patient_experience.experience[visit.id].environment_score = int(observation.value)

	var waiting: float = 0.0
	if not need.is_empty():
		if need.purpose=="toilet" and need.phase=="local_wait" and not facts.moves.has(visit.actor_id):
			var toilet: Dictionary = _cause("wait_toilet")
			if int(need.queued_ticks)>=int(toilet.grace_ticks): waiting = float(toilet.per_update)
	elif queued:
		var guidance_wait: bool = guidance_phase in GUIDANCE_WAITS
		var cause_id: String = "wait_doctor" if ticket.kind in DOCTOR_WAITS else "wait_clinical"
		var wait_cause: Dictionary = _cause("wait_guidance" if guidance_wait else cause_id)
		if int(ticket.get("waited_ticks",0))>=int(wait_cause.grace_ticks): waiting = float(wait_cause.per_update)
		if standing_wait and stationary:
			waiting += float(_cause("no_compatible_seat").per_update)
	var dirty: float = 0.0 if bool(observation.get("clean",true)) else float(_cause("dirty").per_update)
	var noisy: float = 0.0
	if int(observation.get("noise",0))>0:
		noisy = float(_cause("construction_noise").per_update)
		if posture=="seated" and waiting_life!=null: noisy *= waiting_life.noise_multiplier(world,visit.id)
	if waiting>0.0 and dirty==0.0 and noisy==0.0 and not observation.is_empty():
		for buffer: Dictionary in balance.environment.anger_buffer:
			if float(observation.value)>=float(buffer.min_value):
				waiting *= float(buffer.multiplier)
				break
	var base: float = minf(waiting+maxf(dirty,noisy),float(anger_rules.continuous_base_cap))
	var change: float
	if base>0:
		change = base*float(personality.anger_growth_multiplier)
	else:
		change = -decay
		if posture=="seated" and need.is_empty() and waiting_life!=null and not observation.is_empty() and waiting_life.has_positive_seat_reason(world,visit.id,observation):
			change -= float(anger_rules.preferred_seat_decay)
	visit.anger = clampf(float(visit.anger)+change,0.0,100.0)

func _cause(id: String) -> Dictionary:
	return _anger_causes.get(id,EMPTY_MAP)

func _record_staff_job(world: WorldState, source: Dictionary) -> void:
	var state: Dictionary = world.facts.patient_experience
	if int(source.tick)/WorldState.TICKS_PER_DAY<maxi(0,world.sim_tick/WorldState.TICKS_PER_DAY-int(content.balance.ratings.window_days)): return
	var key: String = str(source.staff_id)+":"+str(source.id)
	if state.staff_consumed.has(key): return
	state.staff_consumed[key] = int(source.tick)
	if not state.staff_jobs.has(source.staff_id): state.staff_jobs[source.staff_id] = []
	state.staff_jobs[source.staff_id].append(source.duplicate(true))
	state.staff_jobs[source.staff_id].sort_custom(func(a: Dictionary,b: Dictionary) -> bool: return a.tick<b.tick if a.tick!=b.tick else a.id<b.id)
	while state.staff_jobs[source.staff_id].size()>int(content.balance.ratings.staff_job_limit): state.staff_jobs[source.staff_id].pop_front()

func _track_phase(world: WorldState, visit: Dictionary, data: Dictionary) -> void:
	if data.phase==visit.phase: return
	data.phase_totals[data.phase] = int(data.phase_totals.get(data.phase,0))+maxi(0,world.sim_tick-int(data.phase_started_tick))
	_detail(data,{"kind":"phase","phase":data.phase,"start_tick":data.phase_started_tick,"end_tick":world.sim_tick})
	data.phase = visit.phase
	data.phase_started_tick = world.sim_tick

func _detail(data: Dictionary, detail: Dictionary) -> void:
	data.details.append(detail)
	while data.details.size()>int(content.balance.journey_review.details_per_visit):
		data.details.pop_front()
		data.early_details_merged = true

func _charges(world: WorldState, visit: Dictionary) -> Array:
	var charges: Array = []
	for key: String in world.ledger_owner_ids([visit.id]+visit.attempt_ids):
		var entry: Dictionary = world.facts.ledger.entries[key]
		if entry.settled and (entry.owner_id==visit.id or entry.owner_id in visit.attempt_ids):
			charges.append({"id":key,"component":entry.component,"amount":entry.amount,"tick":entry.tick})
	return charges

func _window_cases(world: WorldState) -> Array:
	var current_day: int = world.sim_tick/WorldState.TICKS_PER_DAY
	var cases: Array = []
	for record: Dictionary in world.facts.get("patient_experience",{}).get("cases",[]):
		if int(record.day)>=current_day or int(record.day)<maxi(0,current_day-int(content.balance.ratings.window_days)): continue
		cases.append(record)
	return cases.slice(maxi(0,cases.size()-int(content.balance.ratings.case_window_limit)))

func _staff_experience(world: WorldState) -> Variant:
	var staff_values: Dictionary = {}
	var today: int = world.sim_tick/WorldState.TICKS_PER_DAY
	for day_key: String in world.facts.get("patient_experience",{}).get("staff_days",{}):
		if int(day_key)>=today or int(day_key)<maxi(0,today-int(content.balance.ratings.window_days)): continue
		for staff_id: String in world.facts.patient_experience.staff_days[day_key]:
			var daily: Dictionary = world.facts.patient_experience.staff_days[day_key][staff_id]
			if not staff_values.has(staff_id): staff_values[staff_id] = []
			var energy: float = float(daily.energy_total)/maxi(1,int(daily.ticks))
			var coverage: float = 100.0 if int(daily.required_rest_ticks)==0 else minf(1.0,float(daily.rest_ticks)/int(daily.required_rest_ticks))*100.0
			staff_values[staff_id].append(energy*float(content.balance.ratings.staff_energy_weight)+coverage*float(content.balance.ratings.staff_rest_coverage_weight))
	var means: Array = []
	for values: Array in staff_values.values(): means.append(_mean(values))
	return _mean(means) if not means.is_empty() else null

func _prune(world: WorldState) -> void:
	var state: Dictionary = world.facts.patient_experience
	var today: int = world.sim_tick/WorldState.TICKS_PER_DAY
	var boundary: Array = [world.get_instance_id(),today,state.cases.size()]
	if _pruned_boundary==boundary: return
	var oldest_day: int = maxi(0,today-int(content.balance.ratings.window_days))
	state.cases = state.cases.filter(func(record: Dictionary) -> bool: return int(record.day)>=oldest_day)
	var retained: Dictionary = {}
	var counts: Dictionary = {}
	var published: Dictionary = {}
	for index: int in range(state.cases.size()-1,-1,-1):
		var record: Dictionary = state.cases[index]
		for key: String in ["hospital"]:
			if int(counts.get(key,0))<int(content.balance.ratings.case_window_limit): retained[record.visit_id] = true
			counts[key] = int(counts.get(key,0))+1
			if int(record.day)<today:
				if int(published.get(key,0))<int(content.balance.ratings.case_window_limit): retained[record.visit_id] = true
				published[key] = int(published.get(key,0))+1
	state.cases = state.cases.filter(func(record: Dictionary) -> bool: return retained.has(record.visit_id))
	_pruned_boundary = [world.get_instance_id(),today,state.cases.size()]
	var closed: Array = []
	for id: String in state.experience:
		if int(state.experience[id].closed_tick)>=0: closed.append({"id":id,"tick":state.experience[id].closed_tick})
	closed.sort_custom(func(a: Dictionary,b: Dictionary) -> bool: return a.tick<b.tick if a.tick!=b.tick else a.id<b.id)
	while closed.size()>int(content.balance.journey_review.closed_receipts): state.experience.erase(closed.pop_front().id)
	for key: String in state.staff_consumed.keys():
		if int(state.staff_consumed[key])/WorldState.TICKS_PER_DAY<oldest_day: state.staff_consumed.erase(key)
	for key: String in state.staff_days.keys():
		if int(key)<oldest_day: state.staff_days.erase(key)
	for staff_id: String in state.staff_jobs:
		state.staff_jobs[staff_id] = state.staff_jobs[staff_id].filter(func(record: Dictionary) -> bool: return int(record.tick)/WorldState.TICKS_PER_DAY>=oldest_day)

func sample_worker_report() -> Dictionary:
	return _worker_sample_batch.report() if _worker_sample_batch!=null else {"batches":0,"jobs":0,"processed":0,"consumed":0,"failed_batches":0,"threads":{}}

func _environment(world: WorldState, floor_id: int, cell: Array) -> Dictionary:
	return {} if environment==null else environment.sample_at(world,floor_id,cell)

func _grace_ticks(kind: String) -> int:
	return int(_cause("wait_doctor" if kind in ["gp","consult","outpatient"] else "wait_clinical").grace_ticks)

func _weighted(parts: Dictionary, weights: Dictionary) -> Variant:
	var total: float = 0.0
	var weight: float = 0.0
	for key: String in weights:
		if parts.has(key):
			total += float(parts[key])*float(weights[key])
			weight += float(weights[key])
	return total/weight if weight>0 else null

func _mean(values: Array) -> float:
	var total: float = 0.0
	for value: Variant in values: total += float(value)
	return total/values.size()

func _stars(score: Variant) -> float:
	return roundf(float(score)/10.0)*0.5

func _natural(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value)>=0 and float(value)<=1000000000000.0 and float(value)==floor(float(value))

func _ticks(seconds: Variant) -> int:
	return ceili(float(seconds)/WorldState.TICK_SECONDS)
