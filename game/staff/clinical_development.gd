class_name HospitalClinicalDevelopment
extends RefCounted

const STAFF_DEFAULTS: Dictionary = {"training_job_id":"","cured_cases":0}

var content: HospitalContent
var space: HospitalSpace
var research: RefCounted
var scheduler: RefCounted
var _worked: Dictionary = {}
var _mentor_blocks: Dictionary = {}
var _busy_query: Dictionary = {}
var _office_basis: Array = []

func _init(database: HospitalContent, geometry: HospitalSpace) -> void:
	content = database
	space = geometry

func ensure(world: WorldState, staff_ids: Array = []) -> void:
	if not world.facts.has("training_jobs"):
		world.facts.training_jobs = {}
	if not world.facts.has("doctor_desks"): world.facts.doctor_desks={}
	for id: String in (world.ids("staff") if staff_ids.is_empty() else staff_ids):
		var staff: Dictionary = world.facts.staff[id]
		if staff.role!="doctor" and staff.role!="nurse":
			continue
		for key: String in STAFF_DEFAULTS:
			if not staff.has(key): staff[key] = STAFF_DEFAULTS[key]
		if not staff.has("growth_direction"): staff.growth_direction="treatment" if staff.role=="doctor" else "care"
		if not staff.has("completed_courses"): staff.completed_courses={}
		if not staff.has("growth_history"): staff.growth_history=[]
		if not staff.has("growth_goal"): staff.growth_goal={}
		if not staff.has("title_rate_changed_tick"): staff.title_rate_changed_tick=int(staff.get("hired_tick",0))

func execute(world: WorldState, kind: String, payload: Dictionary) -> CommandResult:
	var staff_id: String = str(payload.get("staff_id",""))
	if not world.facts.staff.has(staff_id) or not world.facts.staff[staff_id].role in ["doctor","nurse"]:
		return _result(world,false,"staff_missing","请选择在职医护")
	var staff: Dictionary = world.facts.staff[staff_id]
	if staff.get("departed",false) or staff.get("dismissal_requested",false): return _result(world,false,"staff_departing","离职员工不再安排培养")
	if kind=="set_growth_direction":
		var track: String = str(payload.get("track",""))
		if not track in tracks(staff):
			return _result(world,false,"invalid_track","只能选择本岗位适用能力")
		staff.growth_direction = track
		staff.growth_goal = {"kind":"course","track":track,"target_level":mini(int(content.balance.doctor_training.max_level),int(staff.abilities[track])+1)}
		return _result(world,true,"applied","",[staff_id])
	if kind=="cancel_training":
		var id: String = str(staff.training_job_id)
		if id.is_empty() or not world.facts.training_jobs.has(id):
			return _result(world,false,"training_missing","当前没有待取消的培养任务")
		_finish_cancel(world,world.facts.training_jobs[id],"cancelled")
		return _result(world,true,"applied","",[staff_id,id])
	if not kind in ["train_staff","promote_staff"]:
		return _result(world,false,"unknown_command","未知培养命令")
	if not str(staff.training_job_id).is_empty():
		return _result(world,false,"training_busy","每名医护同时只能有一项培养任务")
	var quote: Dictionary = preview(world,staff_id,str(payload.get("track",staff.growth_direction)),"promotion" if kind=="promote_staff" else "course")
	if not quote.ok:
		return _result(world,false,"prerequisite",quote.reason)
	if payload.has("confirmed_quote") and payload.confirmed_quote!=quote.basis:
		return _result(world,false,"material_change","能力、研究或费用已变化，请刷新培养预览")
	var desk_id: String = str(payload.get("desk_id",""))
	if not desk_id.is_empty() and (not world.facts.facilities.has(desk_id) or world.facts.facilities[desk_id].definition_id!="core:FUR05"):
		return _result(world,false,"desk_missing","指定研究桌已不存在")
	if desk_id.is_empty() and _desks(world).is_empty() and not bool(payload.get("queue_without_desk",false)):
		return _result(world,false,"desk_missing","没有研究桌，可明确保留已付培养待办")
	var mentor_id: String = str(payload.get("mentor_id",""))
	if not mentor_id.is_empty() and not _mentor_qualified(world,staff_id,mentor_id,str(quote.track)):
		return _result(world,false,"mentor_unqualified","导师岗位、职称或能力差距不满足条件")
	var job_id: String = "training_%08d" % (int(world.facts.entity_next)+1)
	var paid: CommandResult = HospitalLedger.post(world,LedgerEntry.new(job_id,"training",-int(quote.cost)))
	if not paid.accepted:
		return paid
	world.new_id("training")
	var total: int = int(quote.work_ticks)*1000
	world.facts.training_jobs[job_id] = {"id":job_id,"staff_id":staff_id,"kind":quote.kind,"track":quote.track,
		"target_level":quote.target_level,"target_title_id":quote.target_title_id,"cost":quote.cost,"total_work_milli":total,
		"remaining_work_milli":total,"state":"waiting","reason":"等待培训班、研究桌与安全交接","desk_id":"","preferred_desk_id":desk_id,
		"mentor_id":mentor_id,"created_tick":world.sim_tick,"finished_tick":-1,"refund":0,"basis":quote.basis}
	world.operation_records_changed("training_jobs")
	staff.training_job_id = job_id
	world.fact_record_changed("staff_availability",str(staff.id))
	staff.growth_goal = {"kind":quote.kind,"track":quote.track,"target_level":quote.target_level,"target_title_id":quote.target_title_id}
	return _result(world,true,"applied","",[staff_id,job_id])

func preview(world: WorldState, staff_id: String, track: String = "", kind: String = "course") -> Dictionary:
	if not world.facts.staff.has(staff_id):
		return {"ok":false,"reason":"医护不存在"}
	var staff: Dictionary = world.facts.staff[staff_id]
	if staff.get("departed",false) or staff.get("dismissal_requested",false): return {"ok":false,"reason":"离职员工不再安排培养"}
	if not staff.role in ["doctor","nurse"] or (kind=="course" and not track in tracks(staff)):
		return {"ok":false,"reason":"本岗位不能学习该能力"}
	var target: int = int(staff.abilities.get(track,0))+1
	var cost: int = 0
	var seconds: float = 0.0
	var title_id: String = ""
	if kind=="promotion":
		if staff.role!="doctor":
			return {"ok":false,"reason":"护士没有医生职称评估"}
		var title: Dictionary = _next_title(staff)
		if title.is_empty():
			return {"ok":false,"reason":"已达到最高职称"}
		var rules: Dictionary = title.promotion
		for research_id: String in rules.requires_research:
			if not research_id in world.facts.research:
				return {"ok":false,"reason":"职称评估所需研究尚未完成"}
		var primary: String = str(staff.get("growth_direction","treatment"))
		var secondary: int = 0
		for other: String in tracks(staff):
			if other!=primary:
				secondary = maxi(secondary,int(staff.abilities[other]))
		if int(staff.get("cured_cases",0))<int(rules.cured_case_count) or int(staff.abilities[primary])<int(rules.primary_level) or int(staff.abilities.diagnosis)<int(rules.diagnosis_level) or secondary<int(rules.secondary_level):
			return {"ok":false,"reason":"治愈病例、主方向、诊断或第二方向尚未达标"}
		title_id = title.id
		track = primary
		for row: Dictionary in content.balance.doctor_pay:
			if row.title_id==title_id:
				cost = int(row.promotion_cost)
				seconds = float(row.promotion_seconds)
	else:
		if target>int(content.balance.doctor_training.max_level):
			return {"ok":false,"reason":"该能力已达到最高等级"}
		if target>=2 and not str(content.balance.doctor_training.advanced_research) in world.facts.research:
			return {"ok":false,"reason":"进阶能力需要完成医护培养研究"}
		if track=="surgery" and target==1 and not str(content.balance.doctor_training.surgical_research) in world.facts.research:
			return {"ok":false,"reason":"手术入门需要完成手术研究"}
		for row: Dictionary in content.balance.doctor_training.courses:
			if int(row.target_level)==target:
				if int(staff.practice.get(track,0))<int(row.practice_required):
					return {"ok":false,"reason":"该方向真实实践次数不足"}
				cost = int(row.cost)
				seconds = float(row.work_seconds)
		if staff.role=="nurse" and track=="surgery" and target==1:
			cost = int(content.balance.doctor_training.nurse_or_cost)
			seconds = float(content.balance.doctor_training.nurse_or_seconds)
		if str(content.balance.doctor_training.discount_research) in world.facts.research:
			cost = ceili(cost*float(content.balance.doctor_training.discount_multiplier))
			seconds = ceilf(seconds*float(content.balance.doctor_training.discount_multiplier))
		for talent: Dictionary in content.catalog.get("staff_talents",[]):
			if talent.species_id==world.facts.actors[staff_id].species_id and talent.handler_id=="core:training_work" and talent.action=="course":
				seconds = ceilf(seconds*float(talent.value))
	var basis: Dictionary = {"staff_id":staff_id,"kind":kind,"track":track,"abilities":staff.abilities.duplicate(true),"practice":staff.practice.duplicate(true),
		"title_id":staff.title_id,"cured_cases":int(staff.get("cured_cases",0)),"target_level":target,"target_title_id":title_id,"cost":cost,"work_ticks":ceili(seconds/WorldState.TICK_SECONDS)}
	return {"ok":true,"reason":"","kind":kind,"track":track,"target_level":target,"target_title_id":title_id,"cost":cost,"work_ticks":basis.work_ticks,"basis":basis}

func dispatch(world: WorldState) -> void:
	_busy_query = busy_view(world)
	_worked.clear()
	_mentor_blocks.clear()
	var queue: Array = []
	for id: String in world.active_operation_ids("training_jobs","",["completed","cancelled","superseded"],true,"state"):
		var job: Dictionary = world.facts.training_jobs[id]
		if not terminal(job):
			queue.append({"kind":"training","job":job})
	if research!=null:
		for job_id: String in world.active_operation_ids("research_jobs","",["completed","cancelled"],false,"state"):
			var job: Dictionary = world.facts.research_jobs[job_id]
			if not HospitalResearch.terminal(job):
				queue.append({"kind":"research","job":job})
	# Both job kinds use the world's original entity sequence. A reordered
	# planning list never replaces a desk already held by an active task.
	queue.sort_custom(func(a: Dictionary,b: Dictionary) -> bool:
		if int(a.job.created_tick)!=int(b.job.created_tick): return int(a.job.created_tick)<int(b.job.created_tick)
		return int(str(a.job.id).rsplit("_",true,1)[1])<int(str(b.job.id).rsplit("_",true,1)[1]))
	var desks: Dictionary = {}
	if not queue.is_empty():
		desks = desk_view(world)
		if research!=null: desks.maintenance = research.call("desk_maintenance_view",world)
	for entry: Dictionary in queue:
		var prior_desk: String = str(entry.job.get("desk_id",""))
		if entry.kind=="research":
			research.call("dispatch_job",world,entry.job,desks)
		else:
			_dispatch_training_job(world,entry.job,desks)
		update_desk_view(desks,entry.job,prior_desk)
	_dispatch_offices(world)
	_dispatch_research_idle(world)
	_busy_query = {}

func _dispatch_offices(world: WorldState) -> void:
	var owners: Dictionary=world.facts.doctor_desks
	var basis: Array=[world.get_instance_id(),world.geometry_revision,world.fact_revision("staff_availability"),world.facts.staff.size()]
	if basis!=_office_basis:
		var assigned: Dictionary={}
		for desk_id: String in owners.keys():
			var staff_id: String=str(owners[desk_id].staff_id)
			if not world.facts.facilities.has(desk_id) and not world.facts.inventory.get("build_items",{}).has(desk_id) or not world.facts.staff.has(staff_id) or world.facts.staff[staff_id].get("departed",false): owners.erase(desk_id)
			else: assigned[staff_id]=true
		for staff_id: String in world.staff_ids("doctor"):
			if assigned.has(staff_id) or world.facts.staff[staff_id].get("departed",false): continue
			for desk_id: String in world.facility_ids("core:SE05"):
				var desk: Dictionary=world.facts.facilities[desk_id]
				if owners.has(desk_id) or world.facts.rooms.get(desk.get("room_id",""),{}).get("kind","")!="core:doctor_office": continue
				if space.facility_geometry_quote(world,desk_id,staff_id).ok:
					owners[desk_id]={"staff_id":staff_id}
					break
		_office_basis=basis.duplicate(true)
	var owned_rooms: Dictionary={}
	for desk_id: String in owners:
		if not world.facts.facilities.has(desk_id): continue
		var room_id: String=str(world.facts.facilities[desk_id].get("room_id",""))
		if world.facts.rooms.get(room_id,{}).get("kind","")=="core:doctor_office":
			owned_rooms.get_or_add(str(owners[desk_id].staff_id),[]).append(room_id)
	var offices: Array=space.room_use.rooms(world,"core:doctor_office")
	for staff_id: String in world.staff_ids("doctor"):
		var staff: Dictionary=world.facts.staff[staff_id]
		if not staff.get("on_shift",false) or staff.get("departed",false) or staff.get("life_task",{}).get("phase","idle")!="idle" or _busy(world,staff_id): continue
		var shift_ticks: int=ceili(float(content.balance.schedule.shift_seconds)/WorldState.TICK_SECONDS)
		var slot: int=(world.sim_tick/shift_ticks)%int(content.balance.schedule.shifts_per_day)
		var schedule: Dictionary=staff.schedule[slot]
		if int(staff.get("schedule_day",-1))==world.sim_tick/WorldState.TICKS_PER_DAY: schedule=staff.get("schedule_overrides",{}).get(str(slot),schedule)
		var clinical: bool=not schedule.get("pools",[]).is_empty() or schedule.kind in ["training","rest"]
		var move: Dictionary=world.facts.moves.get(staff_id,{})
		if clinical:
			if move.get("doctor_office_idle",false): space.cancel_ground_move(world,staff_id)
			continue
		if not move.is_empty(): continue
		var actor: Dictionary=world.facts.actors[staff_id]
		if actor.location.kind!="floor": continue
		var rooms: Array=owned_rooms.get(staff_id,[]).duplicate()
		for room_id: String in offices:
			if not room_id in rooms: rooms.append(room_id)
		var selected: Dictionary={}
		for room_id: String in rooms:
			var room: Dictionary=world.facts.rooms[room_id]
			if not room.get("structure_valid",true) or not room.get("open_intent",true): continue
			if int(actor.location.floor_id)==int(room.floor_id) and space.room_contains(room,space.body_rectangle(actor)) and space.public_areas.safe_wait(world,staff_id,int(room.floor_id),actor.location.cell):
				selected={"here":true}; break
			for cell: Array in space.room_use.standing_cells(world,room_id):
				if space.public_areas.safe_wait(world,staff_id,int(room.floor_id),cell) and space.can_reach(world,staff_id,int(room.floor_id),cell):
					selected={"floor_id":int(room.floor_id),"cell":cell}; break
			if not selected.is_empty(): break
		if selected.is_empty(): selected=_public_idle_point(world,staff_id)
		if selected.is_empty() or selected.get("here",false): continue
		if space.request_move(world,staff_id,int(selected.floor_id),selected.cell).is_empty() and world.facts.moves.has(staff_id): world.facts.moves[staff_id].doctor_office_idle=true

func _public_idle_point(world: WorldState, staff_id: String) -> Dictionary:
	var actor: Dictionary=world.facts.actors[staff_id]
	var floor_id: int=int(actor.location.floor_id)
	var point:=Vector2i(floori(actor.location.cell[0]),floori(actor.location.cell[1]))
	if space.room_use.public_point(world,floor_id,point) and space.public_areas.safe_wait(world,staff_id,floor_id,actor.location.cell): return {"here":true}
	var rooms: Dictionary={}
	for x: int in range(point.x-2,point.x+3):
		for y: int in range(point.y-2,point.y+3):
			var room_id: String=space.room_use.room_at(world,floor_id,Vector2i(x,y))
			if not room_id.is_empty(): rooms[room_id]=true
	for room_id: String in rooms:
		for cell: Vector2i in space.room_use.waiting_cells(world,room_id):
			var target: Array=[cell.x,cell.y]
			if space.public_areas.safe_wait(world,staff_id,floor_id,target) and space.can_reach(world,staff_id,floor_id,target): return {"floor_id":floor_id,"cell":target}
	return {}

func _dispatch_research_idle(world: WorldState) -> void:
	if scheduler==null: return
	for staff_id: String in world.staff_ids("researcher"):
		var staff: Dictionary=world.facts.staff[staff_id]
		if not staff.get("on_shift",false) or staff.get("departed",false) or _busy(world,staff_id) or world.facts.moves.has(staff_id) or staff.get("life_task",{}).get("phase","idle")!="idle": continue
		var assignment: Dictionary=scheduler.assignment(world,staff_id,scheduler.shift_index(world))
		if assignment.kind!="work" or assignment.pools.is_empty(): continue
		var room: Dictionary=world.facts.rooms.get(str(assignment.pools[0]),{})
		if room.get("kind","")!="core:research" or not room.get("structure_valid",true) or not room.get("open_intent",true): continue
		var actor: Dictionary=world.facts.actors[staff_id]
		if actor.location.kind!="floor" or int(actor.location.floor_id)==int(room.floor_id) and space.room_contains(room,space.body_rectangle(actor)): continue
		for cell: Array in space.room_use.standing_cells(world,room.id):
			if not space.public_areas.safe_wait(world,staff_id,int(room.floor_id),cell): continue
			if space.request_move(world,staff_id,int(room.floor_id),cell).is_empty(): break

func _dispatch_training_job(world: WorldState, job: Dictionary, desks: Dictionary = {}) -> void:
	if desks.is_empty(): desks = desk_view(world)
	var staff: Dictionary = world.facts.staff[job.staff_id]
	if _training_window(world,staff) and HospitalStaffWellbeing.yield_for_work(world,content,space,[str(job.staff_id)]):
		_pause(world,job,"等待公共娱乐候位者安全返回培训")
		return
	if not _training_window(world,staff) or _busy(world,job.staff_id) or staff.get("life_task",{}).get("phase","idle")!="idle":
		_pause(world,job,"等待培训班或当前安全任务结束")
		return
	if not staff.block_new_work:
		staff.block_new_work = true
		world.fact_record_changed("staff_availability",str(staff.id))
	if not str(job.desk_id).is_empty() and not _desk_available(world,job.desk_id,desks.get("maintenance",{})):
		_pause(world,job,"研究桌不可用，培养余量保留")
	if str(job.desk_id).is_empty():
		for desk_id: String in _desks(world,str(job.preferred_desk_id),desks.get("maintenance",{})):
			if desk_taken(world,desk_id,job.id,desks):
				continue
			var layout: Dictionary = space.facility_layout(world,desk_id)
			var route: Dictionary = space.route_cost(world,job.staff_id,int(layout.floor_id),_operator(layout))
			if route.ok:
				job.desk_id = desk_id
				break
	if str(job.desk_id).is_empty():
		job.reason = "等待可达的空闲研究桌"
		return
	var desk: Dictionary = space.facility_layout(world,job.desk_id)
	var resumed: bool = job.state=="paused"
	if not space.at(world,job.staff_id,int(desk.floor_id),_operator(desk)):
		job.erase("work_segment")
		job.state = "travelling"
		if resumed: world.operation_records_changed("training_jobs")
		job.reason = space.request_move(world,job.staff_id,int(desk.floor_id),_operator(desk))
		if world.facts.moves.has(job.staff_id):
			world.facts.moves[job.staff_id].owner_job_id = job.id
		return
	job.state = "working"
	if resumed: world.operation_records_changed("training_jobs")
	job.reason = ""
	if not str(job.mentor_id).is_empty() and _mentor_available(world,job):
		var adjacent: Array = [int(_operator(desk)[0])+space.clearance(world.facts.actors[job.staff_id]),int(_operator(desk)[1])]
		if not space.can_reach(world,job.mentor_id,int(desk.floor_id),adjacent):
			return
		_mentor_blocks[job.mentor_id] = job.id
		if not world.facts.staff[job.mentor_id].block_new_work:
			world.facts.staff[job.mentor_id].block_new_work = true
			world.fact_record_changed("staff_availability",str(job.mentor_id))
		if not space.at(world,job.mentor_id,int(desk.floor_id),adjacent):
			space.request_move(world,job.mentor_id,int(desk.floor_id),adjacent)

func advance(world: WorldState) -> void:
	_busy_query = busy_view(world)
	for job_id: String in world.active_operation_ids("training_jobs","",["completed","cancelled","superseded"],false,"state"):
		var job: Dictionary = world.facts.training_jobs[job_id]
		if job.state!="working" or not _desk_available(world,job.desk_id):
			continue
		if not _training_window(world,world.facts.staff[job.staff_id]) or _busy(world,job.staff_id) or world.facts.staff[job.staff_id].get("life_task",{}).get("phase","idle")!="idle":
			_pause(world,job,"等待培训班或当前安全任务结束")
			continue
		var mentor_present: bool = false
		var student_desk: Dictionary = space.facility_layout(world,job.desk_id)
		if not space.at(world,job.staff_id,int(student_desk.floor_id),_operator(student_desk)):
			_pause(world,job,"学员离开研究桌，培养余量保留")
			continue
		if _mentor_available(world,job):
			var desk: Dictionary = space.facility_layout(world,job.desk_id)
			var adjacent: Array = [int(_operator(desk)[0])+space.clearance(world.facts.actors[job.staff_id]),int(_operator(desk)[1])]
			if space.at(world,job.mentor_id,int(desk.floor_id),adjacent) and space.can_reach(world,job.mentor_id,int(desk.floor_id),adjacent):
				mentor_present = true
				_worked[job.mentor_id] = true
		var segment_mentor: String = str(job.mentor_id) if mentor_present else ""
		if not job.has("work_segment") or str(job.work_segment.mentor_id)!=segment_mentor:
			var solo: float = 1.0/_fatigue_multiplier(world.facts.staff[job.staff_id])
			var rate: float = solo
			if mentor_present:
				rate += 0.25*minf(solo,1.0/_fatigue_multiplier(world.facts.staff[job.mentor_id]))
			job.work_segment = {"mentor_id":segment_mentor,"rate_milli":1000.0*rate}
		var work: float = float(job.work_segment.rate_milli)+float(job.get("work_fraction_milli",0.0))
		var whole: int = floori(work)
		job.work_fraction_milli = work-float(whole)
		job.remaining_work_milli = maxi(0,int(job.remaining_work_milli)-whole)
		_worked[job.staff_id] = true
	_busy_query = {}

func settle(world: WorldState) -> void:
	# Courses that truly completed this tick precede practice-based growth.
	for job_id: String in world.active_operation_ids("training_jobs","",["completed","cancelled","superseded"],false,"state"):
		var job: Dictionary = world.facts.training_jobs[job_id]
		if terminal(job) or int(job.remaining_work_milli)>0:
			continue
		var staff: Dictionary = world.facts.staff[job.staff_id]
		if job.kind=="promotion":
			staff.title_id = job.target_title_id
			staff.title_rate_changed_tick = world.sim_tick
			staff.promoted_title = true
		else:
			staff.abilities[job.track] = maxi(int(staff.abilities[job.track]),int(job.target_level))
			world.fact_record_changed("staff_availability",str(staff.id))
			world.fact_record_changed("staff_growth",str(staff.id))
			staff.completed_courses[job.id] = {"track":job.track,"target_level":job.target_level,"tick":world.sim_tick}
		_finish(world,job,"completed")
		_history(staff,{"source":job.kind,"job_id":job.id,"track":job.track,"level":job.target_level,"title_id":job.target_title_id,"tick":world.sim_tick})
	for staff_id: String in world.pending_fact_ids("clinical_growth","staff_growth",world.facts.staff,self):
		if not world.facts.staff.has(staff_id): continue
		var staff: Dictionary = world.facts.staff[staff_id]
		if not staff.role in ["doctor","nurse"]:
			continue
		if str(content.balance.doctor_training.advanced_research) in world.facts.research:
			for track: String in tracks(staff):
				if int(staff.abilities[track])==0:
					continue
				var before: int = int(staff.abilities[track])
				for key: String in content.balance.clinical_ability_growth.auto_level_thresholds:
					if int(staff.practice.get(track,0))>=int(content.balance.clinical_ability_growth.auto_level_thresholds[key]):
						staff.abilities[track] = maxi(int(key),int(staff.abilities[track]))
				if before!=int(staff.abilities[track]):
					world.fact_record_changed("staff_availability",staff_id)
					_history(staff,{"source":"practice","track":track,"level":int(staff.abilities[track]),"tick":world.sim_tick})
		var job_id: String = str(staff.training_job_id)
		if not job_id.is_empty():
			var job: Dictionary = world.facts.training_jobs[job_id]
			if job.kind=="course" and int(staff.abilities[job.track])>=int(job.target_level):
				_finish_cancel(world,job,"superseded")
	_settle_cases(world)

func worked_staff() -> Dictionary:
	return _worked.duplicate()

func validate(world: WorldState) -> String:
	if not world.facts.get("doctor_desks",{}) is Dictionary: return "医生个人桌归属集合无效"
	var assigned_doctors: Dictionary={}
	for id: Variant in world.facts.get("doctor_desks",{}):
		var owner: Variant=world.facts.doctor_desks[id]
		if not id is String or not owner is Dictionary or not owner.get("staff_id") is String: return "医生个人桌归属无效"
		var staff: Dictionary=world.facts.staff.get(owner.staff_id,{})
		var desk: Dictionary=world.facts.facilities.get(id,world.facts.inventory.get("build_items",{}).get(id,{}))
		if staff.get("role","")!="doctor" or staff.get("departed",false) or desk.get("definition_id","")!="core:SE05" or assigned_doctors.has(owner.staff_id): return "医生个人桌不存在、重复归属或员工已离职"
		assigned_doctors[owner.staff_id]=true
	if not world.facts.get("training_jobs") is Dictionary or not world.facts.get("staff") is Dictionary or not world.facts.get("facilities") is Dictionary:
		return "培养任务集合缺失"
	var active: Dictionary = {}
	var desks: Dictionary = {}
	for id: Variant in world.facts.training_jobs:
		var job: Variant = world.facts.training_jobs[id]
		if not job is Dictionary or not job.get("id") is String or job.get("id")!=id or not job.get("staff_id") is String or not world.facts.staff.has(job.staff_id):
			return "培养任务身份或学员无效"
		if not world.facts.staff[job.staff_id] is Dictionary or not job.get("desk_id") is String or not job.get("mentor_id","") is String:
			return "培养学员、导师或研究桌字段类型无效"
		if not job.get("remaining_work_milli") is int or not job.get("total_work_milli") is int or int(job.remaining_work_milli)<0 or int(job.remaining_work_milli)>int(job.total_work_milli) or int(job.total_work_milli)<=0:
			return "培养工时余量无效"
		if job.has("work_fraction_milli") and (not (job.work_fraction_milli is float or job.work_fraction_milli is int) or not is_finite(float(job.work_fraction_milli)) or float(job.work_fraction_milli)<0.0 or float(job.work_fraction_milli)>=1.0):
			return "培养工时小数无效"
		if job.has("work_segment"):
			var segment: Variant = job.work_segment
			if not segment is Dictionary or not segment.get("mentor_id") is String or not (segment.get("rate_milli") is float or segment.get("rate_milli") is int) or not is_finite(float(segment.rate_milli)) or float(segment.rate_milli)<=0.0 or float(segment.rate_milli)>1250.0:
				return "培养工作段无效"
			if not str(segment.mentor_id).is_empty() and (segment.mentor_id!=job.get("mentor_id","") or not world.facts.staff.has(segment.mentor_id)):
				return "培养工作段导师引用无效"
		if not job.get("state") in ["waiting","paused","travelling","working","completed","cancelled","superseded"] or not job.get("cost") is int or int(job.cost)<0:
			return "培养终态或费用无效"
		if not str(job.get("mentor_id","")).is_empty() and not world.facts.staff.has(job.mentor_id):
			return "培养导师引用缺失"
		if not terminal(job):
			if active.has(job.staff_id) or world.facts.staff[job.staff_id].get("training_job_id")!=id:
				return "同一学员存在重复活动课程"
			active[job.staff_id] = id
			if not str(job.desk_id).is_empty():
				if desks.has(job.desk_id) or not world.facts.facilities.has(job.desk_id) or not world.facts.facilities[job.desk_id] is Dictionary or world.facts.facilities[job.desk_id].get("definition_id","")!="core:FUR05":
					return "培养研究桌不存在或重复占用"
				desks[job.desk_id] = id
	for staff_value: Variant in world.facts.staff.values():
		if not staff_value is Dictionary:
			return "医护成长员工记录无效"
		var staff: Dictionary = staff_value
		if staff.role in ["doctor","nurse"]:
			if not staff.get("id") is String or not staff.get("growth_direction","") is String or not staff.get("growth_direction","") in tracks(staff) or not staff.get("completed_courses") is Dictionary or not staff.get("growth_history") is Array or not staff.get("cured_cases") is int or int(staff.cured_cases)<0 or not staff.get("training_job_id","") is String:
				return "医护成长事实无效"
			if not str(staff.get("training_job_id","")).is_empty() and not active.has(staff.id):
				return "学员活动培养引用无效"
	return ""

static func tracks(staff: Dictionary) -> Array:
	return ["diagnosis","treatment","surgery"] if staff.role=="doctor" else ["diagnosis","care","surgery"]

static func terminal(job: Dictionary) -> bool:
	return str(job.get("state","")) in ["completed","cancelled","superseded"]

static func busy_view(world: WorldState) -> Dictionary:
	return world.clinical_busy_view()

static func safe_busy(world: WorldState, staff_id: String, view: Dictionary = {}) -> bool:
	var staff: Dictionary = world.facts.staff.get(staff_id,{})
	if staff.has("clinical_release") or not str(staff.get("active_job_id","")).is_empty(): return true
	if view.get("world_id",0)!=world.get_instance_id(): view = busy_view(world)
	return view.staff.has(staff_id)

func _busy(world: WorldState, staff_id: String) -> bool:
	return safe_busy(world,staff_id,_busy_query)

func _training_window(world: WorldState, staff: Dictionary) -> bool:
	var leave: Dictionary = staff.get("leave_plan",{})
	var leave_due: bool = not leave.is_empty() and world.sim_tick>=int(leave.get("requested_start_tick",0))
	return not staff.get("departed",false) and not staff.get("dismissal_requested",false) and bool(staff.get("on_shift",false)) and staff.get("scheduled_kind","")=="training" and HospitalStaffWellbeing.work_window(staff) and not staff.get("supply_strike",false) and float(staff.get("energy",0))>float(content.balance.wellbeing.recreation_max_energy_priority) and (staff.role!="doctor" or float(staff.get("fatigue",0))<float(content.balance.wellbeing.fatigue_stop_new_work)) and not staff.get("rest_obligation",false) and int(staff.get("rest_debt_ticks",0))==0 and not leave_due

func _fatigue_multiplier(staff: Dictionary) -> float:
	return 1.0+float(content.balance.wellbeing.fatigue_work_multiplier_per_point)*float(staff.get("fatigue",0)) if staff.role=="doctor" else 1.0

func _desks(world: WorldState, preferred_id: String = "", maintenance: Dictionary = {}) -> Array:
	var result: Array = []
	if maintenance.is_empty() and research!=null: maintenance = research.call("desk_maintenance_view",world)
	var candidates: Array = [preferred_id] if not preferred_id.is_empty() else world.facility_ids("core:FUR05")
	for id: String in candidates:
		if _desk_available(world,id,maintenance):
			result.append(id)
	return result

func _desk_available(world: WorldState, desk_id: String, maintenance: Dictionary = {}) -> bool:
	if research!=null:
		return str(research.call("desk_reason",world,desk_id,maintenance)).is_empty()
	var desk: Dictionary = world.facts.facilities.get(desk_id,{})
	return desk.get("definition_id","")=="core:FUR05" and not desk.get("failed",false) and not desk.get("pending_failure",false) and not desk.get("maintenance_block",false) and not HospitalRemodel.blocked(world,desk_id)

static func training_desk_taken(world: WorldState, desk_id: String, except_id: String = "", view: Dictionary = {}) -> bool:
	if view.is_empty(): view = training_desk_view(world)
	for id: String in view.owners.get(desk_id,{}):
		if id!=except_id and world.facts.get("training_jobs",{}).has(id): return true
	return false

static func training_desk_view(world: WorldState) -> Dictionary:
	var result: Dictionary = {"owners":{},"sessions":{}}
	for job_id: String in world.active_operation_ids("training_jobs","",["completed","cancelled","superseded"],false,"state"):
		var job: Dictionary = world.facts.training_jobs[job_id]
		update_desk_view(result,job,"")
	return result

static func desk_view(world: WorldState) -> Dictionary:
	var result: Dictionary = training_desk_view(world)
	for job_id: String in world.active_operation_ids("research_jobs","",["completed","cancelled"],false,"state"):
		update_desk_view(result,world.facts.research_jobs[job_id],"")
	for session: Dictionary in world.facts.sessions.values():
		result.sessions[str(session.get("facility_id",""))] = true
	return result

static func update_desk_view(view: Dictionary, job: Dictionary, prior_desk: String) -> void:
	if view.owners.has(prior_desk): view.owners[prior_desk].erase(job.id)
	var done: bool = HospitalResearch.terminal(job) if job.has("research_id") else terminal(job)
	var desk_id: String = str(job.get("desk_id",""))
	if done or desk_id.is_empty(): return
	if not view.owners.has(desk_id): view.owners[desk_id] = {}
	view.owners[desk_id][job.id] = true

static func desk_taken(world: WorldState, desk_id: String, except_id: String = "", view: Dictionary = {}) -> bool:
	if view.is_empty(): view = desk_view(world)
	var owners: Dictionary = view.owners.get(desk_id,{})
	return view.sessions.has(desk_id) or not owners.is_empty() and (owners.size()>1 or not owners.has(except_id))

func _mentor_qualified(world: WorldState, student_id: String, mentor_id: String, track: String) -> bool:
	if mentor_id==student_id or not world.facts.staff.has(mentor_id):
		return false
	var student: Dictionary = world.facts.staff[student_id]
	var mentor: Dictionary = world.facts.staff[mentor_id]
	if mentor.get("departed",false) or mentor.get("dismissal_requested",false): return false
	if mentor.role!=student.role or int(mentor.abilities.get(track,0))-int(student.abilities.get(track,0))<int(content.balance.doctor_training.mentor_level_gap):
		return false
	return mentor.role!="doctor" or int(content.definition("doctor_titles",mentor.title_id).get("rank",-1))>=int(content.definition("doctor_titles",str(content.balance.doctor_training.mentor_min_title_id)).rank)

func _mentor_available(world: WorldState, job: Dictionary) -> bool:
	if str(job.get("mentor_id","")).is_empty() or not _mentor_qualified(world,job.staff_id,job.mentor_id,job.track):
		return false
	var mentor: Dictionary = world.facts.staff[job.mentor_id]
	# This course also sets block_new_work while its mentor is travelling or
	# teaching. Availability comes from the original obligations below.
	if _mentor_blocks.has(job.mentor_id) and _mentor_blocks[job.mentor_id]!=job.id:
		return false
	return _training_window(world,mentor) and not _busy(world,job.mentor_id) and str(mentor.get("training_job_id","")).is_empty() and mentor.get("life_task",{}).get("phase","idle")=="idle"

func _next_title(staff: Dictionary) -> Dictionary:
	for title: Dictionary in content.catalog.doctor_titles:
		if title.get("promotion",{}) is Dictionary and title.get("promotion",{}).get("prior_title_id","")==staff.title_id:
			return title
	return {}

func suspend_facility(world: WorldState, facility_id: String, reason: String) -> void:
	for job_id: String in world.active_operation_ids("training_jobs","",["completed","cancelled","superseded"],false,"state"):
		var job: Dictionary = world.facts.training_jobs[job_id]
		if not terminal(job) and job.desk_id==facility_id:
			_pause(world,job,reason)

func _pause(world: WorldState, job: Dictionary, reason: String) -> void:
	var changed: bool = job.state!="paused" or not str(job.desk_id).is_empty()
	var movement: Dictionary = world.facts.moves.get(job.staff_id,{})
	var actor: Dictionary = world.facts.actors.get(job.staff_id,{})
	if movement.get("owner_job_id","")==job.id and actor.get("location",{}).get("kind","")=="floor" and movement.get("members",[]).is_empty():
		space.cancel_ground_move(world,str(job.staff_id))
	job.state = "paused"
	job.reason = reason
	job.desk_id = ""
	job.erase("work_segment")
	if changed: world.operation_records_changed("training_jobs")

func _finish(world: WorldState, job: Dictionary, state: String) -> void:
	_pause(world,job,"")
	job.state = state
	world.operation_records_changed("training_jobs")
	job.finished_tick = world.sim_tick
	job.desk_id = ""
	var staff: Dictionary = world.facts.staff[job.staff_id]
	staff.training_job_id = ""
	world.fact_record_changed("staff_availability",str(staff.id))
	staff.block_new_work = false
	world.fact_record_changed("staff_availability",str(staff.id))
	job.reason = "实操已掌握，退还未完成课程" if state=="superseded" else ("已取消并退还剩余学费" if state=="cancelled" else "培养完成")

func staff_departed(world: WorldState, staff_id: String) -> void:
	var active: Array = world.active_operation_ids("training_jobs","",["completed","cancelled","superseded"],false,"state").duplicate()
	for job_id: String in active:
		var job: Dictionary = world.facts.training_jobs[job_id]
		if job.staff_id==staff_id:
			_finish_cancel(world,job,"cancelled")
		elif job.get("mentor_id","")==staff_id:
			job.mentor_id = ""
			job.erase("work_segment")
			world.operation_records_changed("training_jobs")
	for desk_id: String in world.facts.doctor_desks.keys():
		if world.facts.doctor_desks[desk_id].staff_id==staff_id: world.facts.doctor_desks.erase(desk_id)

func _finish_cancel(world: WorldState, job: Dictionary, state: String) -> void:
	if terminal(job):
		return
	var numerator: int = maxi(0,int(job.cost)*int(job.remaining_work_milli)-ceili(float(job.cost)*float(job.get("work_fraction_milli",0.0))))
	var refund: int = numerator/int(job.total_work_milli)
	HospitalLedger.post(world,LedgerEntry.new(job.id,"training_refund",refund))
	job.refund = refund
	_finish(world,job,state)

func _history(staff: Dictionary, record: Dictionary) -> void:
	staff.growth_history.append(record)
	while staff.growth_history.size()>int(content.balance.ratings.staff_job_limit):
		staff.growth_history.pop_front()

func _settle_cases(world: WorldState) -> void:
	for id: String in world.pending_fact_ids("development_cases","visits",world.facts.visits,self):
		if not world.facts.visits.has(id): continue
		var visit: Dictionary = world.facts.visits[id]
		if visit.phase!="departed" or visit.get("final_result","")!="cured" or visit.get("development_case_settled",false):
			continue
		var participants: Dictionary = visit.get("clinical_participants",{}).duplicate()
		for attempt_id: String in visit.attempt_ids:
			for staff_id: String in world.facts.attempts[attempt_id].staff_ids:
				participants[staff_id] = true
		for staff_id: String in participants:
			if world.facts.staff.has(staff_id) and world.facts.staff[staff_id].role=="doctor":
				world.facts.staff[staff_id].cured_cases += 1
		visit.development_case_settled = true

static func _operator(layout: Dictionary) -> Array:
	return layout.operator_cells[0] if not layout.get("operator_cells",[]).is_empty() else layout.patient_cell

func _result(world: WorldState, accepted: bool, code: String, reason: String, changed: Array = []) -> CommandResult:
	return CommandResult.new(accepted,code,reason,changed,world.revision)
