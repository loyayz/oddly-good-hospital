extends RefCounted

const CASES: Dictionary = {
	"PERF-01":"内容查询：命名空间身份、只读命中及独立缺失结果",
	"PERF-02":"医护默认字段：岗位差异、重复准备幂等及容器独立",
	"PERF-03":"活跃就诊：注册、离院结算、调用者隔离及恢复重建",
	"PERF-04":"门诊安排：同一步会话与释放、返原医生公平及精确超时后移",
	"PERF-05":"固定步补算：慢同步步保留完整欠账且逐帧有限发起",
	"PERF-06":"建造预览：分片只读、草案隔离、确认重检及一次收费",
	"PERF-07":"设备维护：空闲、逐日磨损、待生效故障及原随机抽取",
	"PERF-08":"导航缓存：冷热一致、假设来源隔离、真实失效及显式清理后重建",
	"PERF-09":"墙边批量规划：完整障碍、精确首错、停靠层、预约、调用隔离及移除无额外扫描",
	"PERF-10":"完整几何：合法唯一后矩形证明、原坐标类型、边界96、无孔连通及完整墙门连通分量",
	"PERF-12":"导航尺寸：完整身体、姿态与同行覆盖、精确边界及图键权限和驱逐",
	"PERF-13":"不可达反馈：真实调度、事实恢复、只读读取与布局失效；身体缓存姿态失效",
	"PERF-14":"同层点路线：短时预约、等待重试意图、交接原子性与实际许可",
	"PERF-15":"公共区域入口：近点排序、完整路线与时限、跨层和来源失效",
	"PERF-16":"设施类型：布局核对复用、等数量成员和类型变化、容器替换与事实恢复",
	"PERF-17":"清洁派工：责任层、同层多人、改派交接、任务优先级及实际操作位",
	"PERF-19":"设施报价：单次只读原事实身体观察复用，区域/人物首错、完整卧姿、事实替换及预约边界",
	"PERF-20":"固定四院开场：院门所在楼层、首次导诊行程及所选台与票的一致性"
}

class SlowSimulation extends HospitalSimulation:
	# A controller double supplies a predictably slow, completed fixed step.
	# Clinical work and movement remain covered by their real-flow cases.
	func step_nonblocking(_budget_usec: int = STEP_SLICE_USEC) -> TickResult:
		OS.delay_usec(GameSession.SYNCHRONOUS_BUDGET_USEC+1000)
		world.facts.sim_tick+=1
		world.touch(false)
		return TickResult.new(world.sim_tick,world.revision)

class FineSimulation extends HospitalSimulation:
	func step_nonblocking(_budget_usec: int = STEP_SLICE_USEC) -> TickResult:
		return super.step_nonblocking(1)

class MaintenanceProbe extends HospitalMaintenance:
	var class_queries: int = 0
	func _class(item: Dictionary) -> Dictionary:
		class_queries+=1
		return super._class(item)

class SourceIdentityProbe extends NavigationCache:
	var static_identity_calls: int = 0
	func _static_identity(world: WorldState, floor_id: int, current: Dictionary) -> Dictionary:
		static_identity_calls+=1
		return super._static_identity(world,floor_id,current)

func run(t) -> void:
	for id: String in CASES:
		if not t.wants(id): continue
		t.begin_case(id)
		var result: Dictionary=call("_case_"+id.right(2),HospitalContent.new())
		t.check(id,not result.checks.values().has(false),result)

func _world(content: HospitalContent, preset: bool = false) -> WorldState:
	return HospitalFactory.create(HospitalSnapshots.uuid(),"性能契约专项",preset,content)

func _case_20(_content: HospitalContent) -> Dictionary:
	var errors: Array[String] = []
	var amounts: Dictionary = {}
	for size: int in [80,160,320,480]:
		var file := FileAccess.open("res://script_templates/hospital-%d.bin" % size,FileAccess.READ)
		if file==null:
			errors.append("%d 人医院缺少开场输入" % size)
			continue
		var facts: Dictionary = file.get_var(false).facts
		var assigned := 0
		if facts.entry.floor_id!=1: errors.append("%d 人医院入口不在一楼" % size)
		for visit: Dictionary in facts.visits.values():
			if visit.phase not in ["arrival","wait_gp"]: continue
			var actor: Dictionary = facts.actors[visit.actor_id]
			var state: Dictionary = facts.floor_guidance.visits.get(visit.id,{})
			if visit.phase=="arrival":
				if actor.location.kind!="floor" or actor.location.floor_id!=1 or actor.location.cell!=facts.entry.cell:
					errors.append("%d/%s 新到院患者不在入口" % [size,visit.id])
				continue
			if state.get("initial_done",false): continue
			# All four openings have staffed desks. An admitted first-time
			# traveller carries the desk chosen at entry, including inside a lift.
			var desk: Dictionary = facts.facilities.get(state.get("desk_id",""),{})
			var ticket: Dictionary = facts.tickets.get(visit.ticket_id,{})
			var selected_desk: bool = state.get("floor_selected",false) and desk.get("definition_id","")=="core:SE01" and desk.get("floor_id")==state.get("guide_floor")
			var matching_ticket: bool = state.get("ticket_id")==visit.ticket_id and ticket.get("visit_id")==visit.id and ticket.get("kind")=="gp"
			if not selected_desk or not matching_ticket:
				errors.append("%d/%s 首次导诊的目标或票据无效" % [size,visit.id])
			else:
				assigned+=1
		amounts[size]=assigned
	return {"checks":{"valid_openings":errors.is_empty()},"assigned_first_visits":amounts,"errors":errors}

func _case_19(content: HospitalContent) -> Dictionary:
	return preload("res://tests/acceptance/facility_quote_raw_bodies.gd").new().run(content)

func _case_17(content: HospitalContent) -> Dictionary:
	return preload("res://tests/acceptance/cleanup_structural_fields.gd").new().run(content)

func _case_16(content: HospitalContent) -> Dictionary:
	var result: Dictionary = preload("res://tests/acceptance/public_select_type_index.gd").new().run_membership_case(content)
	var world: WorldState = _world(content,true)
	var sim: HospitalSimulation = HospitalSimulation.new(world,content)
	var root: Dictionary = world.facts
	var visits: Dictionary = world.facts.visits
	world.active_visit_ids()
	var active_count: int = world._active_visit_count
	sim.space.room_use.rooms(world,"core:gp")
	var geometry: int = world.geometry_revision
	var policy: CommandResult = sim.apply(GameCommand.new("local-policy",world.hospital_id,world.revision,"maintenance_policy",BusinessPayload.new({"policy_id":world.facts.maintenance.policy_id})))
	result.checks.non_layout_command_keeps_geometry = policy.accepted and world.geometry_revision==geometry
	var built: CommandResult = sim.apply(GameCommand.new("local-layout",world.hospital_id,world.revision,"build_facility",BusinessPayload.new({"id":"local_preview_desk","definition_id":"core:SE02","floor_id":1,"cell":[44,80]})))
	result.checks.local_commit_keeps_unedited_owners = built.accepted and is_same(root,world.facts) and is_same(visits,world.facts.visits) and world._active_visit_count==active_count and world.geometry_revision>geometry
	sim.dispose()
	return result

func _case_15(content: HospitalContent) -> Dictionary:
	var result: Dictionary = preload("res://tests/acceptance/public_selection_fields.gd").new().run(content)
	var world: WorldState = _world(content,true)
	var space: HospitalSpace = HospitalSpace.new(content)
	space.public_areas._facility_areas.refresh(world,space)
	var owners: Dictionary = space.room_use.cell_owners(world)
	result.checks.one_readonly_room_owner_map = is_same(owners,space.public_areas._facility_areas.room_cells) and owners.is_read_only() and owners.values().all(func(cells: Dictionary)->bool:return cells.is_read_only())
	world.invalidate_geometry()
	space.public_areas._facility_areas.refresh(world,space)
	result.checks.rebuild_replaces_shared_map_atomically = not is_same(owners,space.room_use.cell_owners(world)) and owners==space.room_use.cell_owners(world) and is_same(space.room_use.cell_owners(world),space.public_areas._facility_areas.room_cells)
	return result

func _case_14(content: HospitalContent) -> Dictionary:
	return preload("res://tests/acceptance/same_floor_structural_route.gd").new().run(content)

func _case_13(content: HospitalContent) -> Dictionary:
	return preload("res://tests/acceptance/navigation_failure_restore.gd").new().run(content)

func _case_09(content: HospitalContent) -> Dictionary:
	return preload("res://tests/acceptance/wall_batch_view.gd").new().run_case(content)

func _case_10(_content: HospitalContent) -> Dictionary:
	return preload("res://tests/acceptance/build_shape_contract.gd").new().run_case()

func _case_12(content: HospitalContent) -> Dictionary:
	var result: Dictionary=preload("res://tests/acceptance/traversal_shape_contract.gd").new().run_case(content)
	var suite: RefCounted=load("res://tests/acceptance/space.gd").new()
	suite.content=content
	var scope: Dictionary=preload("res://tests/acceptance/navigation_key_scope.gd").new().run_case(suite)
	result.checks.navigation_key_scope=scope.ok
	result.navigation_key_scope=scope
	return result

func _visit(world: WorldState, id: String, cell: Array) -> Dictionary:
	# A legal pre-service input boundary. These cases test scheduling and index
	# calculations, not the journey that brought a resident to this position.
	world.facts.actors[id]={"id":id,"name":id,"species_id":"core:S13","body_binding_id":"core:B_S13_D09_M09",
		"location":{"kind":"floor","floor_id":1,"cell":cell.duplicate(),"height_m":0.0},"facing":0.0,"posture":"standing"}
	var visit: Dictionary={"id":id,"actor_id":id,"disease_id":"core:D09","binding_id":"core:B_S13_D09_M09",
		"requested_plan_id":"core:P_D09_COMMON","expression":"clear","personality_id":"core:PP01","anger":0.0,
		"phase":"wait_gp","diagnosis":{},"attempt_ids":[],"plan_decision":{},"complex":false,"final_result":"",
		"waiting_reason":"","ticket_id":"ticket_"+id,"doctor_fee_quote":-1,"arrived_tick":world.sim_tick,
		"arrival_key":id,"last_progress_tick":world.sim_tick,"last_service_tick":world.sim_tick}
	world.facts.visits[id]=visit
	world.facts.tickets[visit.ticket_id]={"id":visit.ticket_id,"visit_id":id,"kind":"gp","created_tick":world.sim_tick,"sequence":world.facts.visits.size()}
	world.register_visit(id)
	return visit

func _case_01(content: HospitalContent) -> Dictionary:
	var checks: Dictionary={}
	var canonical: Dictionary=content.registry.definition("species","core:S13")
	checks.shared_definition=not canonical.is_empty() and is_same(canonical,content.definition("species","core:S13")) and canonical.id=="core:S13"
	checks.short_ids_rejected=content.definition("species","S13").is_empty() and content.facility_definition("FUR02").is_empty()
	checks.immutable_hit=canonical.is_read_only() and content.facility_definition("core:FUR02").is_read_only()
	var missing: Dictionary=content.registry.definition("species","missing")
	missing.caller=true
	var collection_missing: Dictionary=content.registry.definition("missing","core:S13")
	collection_missing.caller=true
	var content_missing: Dictionary=content.definition("species","missing")
	content_missing.caller=true
	var facility_missing: Dictionary=content.facility_definition("missing")
	facility_missing.caller=true
	checks.misses_are_independent=content.registry.definition("species","missing").is_empty() and content.registry.definition("missing","core:S13").is_empty() and content.definition("species","missing").is_empty() and content.facility_definition("missing").is_empty() and not canonical.has("caller")
	return {"checks":checks}

func _case_02(content: HospitalContent) -> Dictionary:
	var world: WorldState=_world(content,true)
	var development: HospitalClinicalDevelopment=HospitalClinicalDevelopment.new(content,HospitalSpace.new(content))
	var medical: Array=[]
	for staff: Dictionary in world.facts.staff.values():
		if staff.role not in ["doctor","nurse"]: continue
		medical.append(staff)
		for key: String in ["training_job_id","cured_cases","growth_direction","completed_courses","growth_history","growth_goal","title_rate_changed_tick","base_prepared","base_task"]: staff.erase(key)
	development.ensure(world)
	var roles: bool=true
	for staff: Dictionary in medical:
		roles=roles and staff.training_job_id=="" and staff.cured_cases==0 and staff.growth_direction==("treatment" if staff.role=="doctor" else "care")
		roles=roles and not staff.has("base_task") and not staff.has("base_prepared")
	var first: Dictionary=medical[0]
	first.completed_courses.historical_course={"track":"treatment","target_level":1,"tick":0}
	first.growth_history.append({"kind":"course","track":"treatment","target_level":1,"tick":0})
	first.growth_goal={"kind":"course","track":"treatment","target_level":2}
	first.cured_cases=7
	var isolated: bool=medical.size()>1
	for staff: Dictionary in medical.slice(1): isolated=isolated and staff.completed_courses.is_empty() and staff.growth_history.is_empty() and staff.growth_goal.is_empty()
	var before: Dictionary=world.freeze()
	for _repeat: int in 5: development.ensure(world)
	return {"checks":{"role_defaults":roles,"mutable_defaults_isolated":isolated,"warm_ensure_preserves_progress":world.freeze()==before},"medical_staff":medical.size()}

func _case_03(content: HospitalContent) -> Dictionary:
	var world: WorldState=_world(content)
	for sample: Array in [["visit_b",[40,86]],["visit_a",[43,86]],["visit_d",[46,86]]]: _visit(world,sample[0],sample[1])
	var before: Dictionary=world.freeze()
	var checks: Dictionary={"lexical_order":world.active_visit_ids()==["visit_a","visit_b","visit_d"]}
	var borrowed: Array=world.active_visit_ids()
	borrowed.reverse()
	borrowed.pop_back()
	checks.caller_does_not_edit_index=world.active_visit_ids()==["visit_a","visit_b","visit_d"] and world.freeze()==before
	_visit(world,"visit_c",[49,86])
	checks.same_step_registration=world.active_visit_ids()==["visit_a","visit_b","visit_c","visit_d"]
	world.facts.visits.visit_b.phase="departed"
	world.facts.actors.visit_b.location={"kind":"outside"}
	world.finish_visits()
	checks.departure_waits_for_settlement="visit_b" in world.active_visit_ids()
	world.facts.visits.visit_b.departure_recorded=true
	world.departure_settled("visit_b")
	world.finish_visits()
	checks.recorded_departure_removed=world.active_visit_ids()==["visit_a","visit_c","visit_d"] and world.facts.visits.has("visit_b")
	var restored: WorldState=WorldState.new(world.freeze())
	checks.restore_rebuild=restored.active_visit_ids()==world.active_visit_ids()
	world.facts=restored.freeze()
	checks.replacement_rebuild=world.active_visit_ids()==["visit_a","visit_c","visit_d"]
	return {"checks":checks}

func _case_04(content: HospitalContent) -> Dictionary:
	var world: WorldState=_world(content)
	var building: BuildService=BuildService.new(content)
	var room: CommandResult=building.execute(world,"build_room",_room("queue_room"))
	var station: CommandResult=building.execute(world,"build_facility",{"id":"queue_station","definition_id":"core:FUR02","room_id":"queue_room","cell":[36,69],"floor_id":1})
	var sim := HospitalSimulation.new(world,content)
	var guide: HospitalVisitQueues=sim.clinic.floor_guidance
	guide.ensure(world)
	var checks: Dictionary={"legal_room_setup":room.accepted and station.accepted}
	if not checks.legal_room_setup:
		sim.dispose()
		return {"checks":checks,"room":room.to_record(),"station":station.to_record()}
	for index: int in 8:
		var id: String="queue_"+str(index)
		_visit(world,id,[36+index*3,86])
		world.facts.floor_guidance.visits[id]={"visit_id":id,"request_key":"ticket_"+id+":gp","ticket_id":"ticket_"+id,
			"target_id":"queue_station","target_room_id":"queue_room","desk_id":"","reason":"",
			"phase":"ready","initial_done":true,"guide_floor":1,"arrived_seq":index,"receipts":[]}
	world.facts.floor_guidance.next_arrival=8
	var queue: Dictionary={"visit_ids":["queue_0","queue_1","queue_2","queue_3","queue_4"],"called_id":"","deadline_tick":-1}
	world.facts.floor_guidance.clinic_queues.queue_room=queue
	checks.tail_cannot_start_call=not guide.can_call(world,world.facts.visits.queue_1,{"kind":"gp"}) and queue.called_id.is_empty() and queue.deadline_tick==-1
	checks.fifo_head_only=guide.can_call(world,world.facts.visits.queue_0,{"kind":"gp"}) and not guide.can_call(world,world.facts.visits.queue_1,{"kind":"gp"})
	# The scheduling calculation observes a newly owned Session immediately.
	world.put("sessions","queue_service",{"id":"queue_service","visit_id":"queue_0","kind":"gp","facility_id":"queue_station","staff_ids":[],"resources":[],"remaining_ticks":1,"total_ticks":1})
	checks.same_step_session_blocks=not guide.can_call(world,world.facts.visits.queue_0,{"kind":"gp"})
	world.erase("sessions","queue_service")
	guide.release(world,"queue_0")
	checks.same_step_release_advances=guide.can_call(world,world.facts.visits.queue_1,{"kind":"gp"})
	checks.consult_and_plan_keep_tail=not guide.can_call(world,world.facts.visits.queue_3,{"kind":"consult"}) and not guide.can_call(world,world.facts.visits.queue_4,{"kind":"plan"}) and queue.visit_ids==["queue_1","queue_2","queue_3","queue_4"]
	# An owner-restoration boundary may contain an abandoned tail entry. It
	# never counts among the three live patients passed by a timed-out head.
	queue.visit_ids=["queue_1","queue_2","queue_5","queue_3","queue_6","queue_4","queue_7"]
	queue.called_id="queue_1"
	queue.deadline_tick=1300
	world.facts.visits.queue_5.phase="leaving"
	world.facts.visits.queue_6.phase="departed"
	world.facts.floor_guidance.visits.queue_1.phase="destination"
	world.facts.sim_tick=1299
	checks.before_exact_deadline=not guide.can_call(world,world.facts.visits.queue_2,{"kind":"gp"}) and queue.visit_ids[0]=="queue_1"
	world.facts.sim_tick=1300
	checks.exact_deadline_three_live=guide.can_call(world,world.facts.visits.queue_2,{"kind":"gp"}) and queue.visit_ids==["queue_2","queue_3","queue_4","queue_1","queue_7"]
	guide.release(world,"queue_2")
	checks.rotated_head_release_live=guide.can_call(world,world.facts.visits.queue_3,{"kind":"consult"})
	var newcomer: Dictionary=_visit(world,"queue_new",[60,86])
	world.facts.floor_guidance.visits.queue_new={"visit_id":"queue_new","request_key":"ticket_queue_new:plan","ticket_id":"ticket_queue_new","target_id":"queue_station","target_room_id":"queue_room","desk_id":"","reason":"","phase":"ready","initial_done":true,"guide_floor":1,"arrived_seq":8,"receipts":[]}
	queue.visit_ids.append("queue_new")
	checks.same_step_newcomer_joins_tail=not guide.can_call(world,newcomer,{"kind":"plan"}) and queue.visit_ids.back()=="queue_new"
	# A prior arrival stays ready while a life need owns movement. It must
	# obey the same 300-tick call timeout without losing that owner's facts.
	world.facts.floor_guidance.visits.queue_1.phase="ready"
	world.facts.waiting_life={"needs":{"queue_1":{"kind":"drinking","phase":"fallback_travel"}}}
	world.facts.moves.queue_1={"owner_id":"life_need:queue_1","target_cell":[60,86]}
	var need_before: Dictionary=world.facts.waiting_life.duplicate(true)
	var move_before: Dictionary=world.facts.moves.duplicate(true)
	var tickets_before: Dictionary=world.facts.tickets.duplicate(true)
	queue.visit_ids=["queue_1","queue_3","queue_5","queue_4","queue_6","queue_7","queue_new"]
	queue.called_id=""
	queue.deadline_tick=-1
	world.facts.sim_tick=2000
	guide.can_call(world,world.facts.visits.queue_1,{"kind":"gp"})
	checks.life_need_call_deadline=queue.called_id=="queue_1" and queue.deadline_tick==2300
	world.facts.sim_tick=2299
	checks.life_need_before_deadline=not guide.can_call(world,world.facts.visits.queue_3,{"kind":"gp"}) and queue.visit_ids[0]=="queue_1"
	world.facts.sim_tick=2300
	checks.life_need_exact_deadline=guide.can_call(world,world.facts.visits.queue_3,{"kind":"gp"}) and queue.visit_ids==["queue_3","queue_4","queue_7","queue_1","queue_new"]
	checks.life_need_owners_untouched=world.facts.waiting_life==need_before and world.facts.moves==move_before and world.facts.tickets==tickets_before and world.facts.floor_guidance.visits.queue_1.phase=="ready"
	# Fewer than three effective followers places the absent patient last.
	queue.visit_ids=["queue_1","queue_5","queue_4","queue_6","queue_7"]
	queue.called_id="queue_1"
	queue.deadline_tick=2300
	checks.life_need_short_queue=guide.can_call(world,world.facts.visits.queue_4,{"kind":"gp"}) and queue.visit_ids==["queue_4","queue_7","queue_1"]
	queue.visit_ids=["queue_1"]
	queue.called_id="queue_1"
	queue.deadline_tick=2300
	guide.can_call(world,world.facts.visits.queue_1,{"kind":"gp"})
	checks.life_need_single_keeps_waiting=queue.visit_ids==["queue_1"] and queue.called_id=="queue_1" and queue.deadline_tick==2300
	# Returning does not reclaim an old rank. Once called again at the live
	# head, a fresh 300 ticks applies and a ready patient is not demoted.
	queue.visit_ids=["queue_4","queue_1"]
	queue.called_id="queue_4"
	queue.deadline_tick=2600
	world.facts.waiting_life.needs.erase("queue_1")
	checks.return_keeps_rotated_rank=not guide.can_call(world,world.facts.visits.queue_1,{"kind":"gp"}) and queue.visit_ids==["queue_4","queue_1"]
	guide.release(world,"queue_4")
	world.facts.sim_tick=2400
	checks.return_recalled_new_deadline=guide.can_call(world,world.facts.visits.queue_1,{"kind":"gp"}) and queue.called_id=="queue_1" and queue.deadline_tick==2700
	queue.visit_ids.append("queue_7")
	world.facts.sim_tick=2700
	checks.return_ready_not_demoted=not guide.can_call(world,world.facts.visits.queue_7,{"kind":"gp"}) and queue.visit_ids==["queue_1","queue_7"]
	sim.dispose()
	return {"checks":checks,"queue":queue.duplicate(true)}

func _case_05(content: HospitalContent) -> Dictionary:
	var sim: SlowSimulation=SlowSimulation.new(_world(content),content)
	var session: GameSession=GameSession.new(sim,"slow_budget")
	session.set_speed(1)
	var frames: Array=[]
	frames.append(session.advance(0.9).size())
	var owed: bool=session.running_slow
	for _frame: int in 12:
		if not session.running_slow: break
		frames.append(session.advance(0.0).size())
	var checks: Dictionary={"slow_step_defers_next":frames[0]==1 and owed,"each_frame_bounded":frames.all(func(count: int)->bool:return count==1),"all_nine_steps_retained":sim.world.sim_tick==9 and frames.reduce(func(total: int,count: int)->int:return total+count,0)==9 and not session.running_slow}
	sim.dispose()
	# Resume the real domain pipeline, not a replacement stage implementation.
	var full: HospitalSimulation = HospitalSimulation.new(_world(content,true),content)
	var sliced: HospitalSimulation = HospitalSimulation.new(WorldState.new(full.world.freeze()),content)
	var whole_tick: TickResult = full.step()
	var piece: TickResult = sliced.step_nonblocking(1)
	checks.real_step_yields_without_publishing = piece==null and sliced.pending() and sliced.world.sim_tick==0
	var later: GameCommand = GameCommand.new("after-start",sliced.world.hospital_id,sliced.world.revision,"maintenance_policy",BusinessPayload.new({"policy_id":"core:MP02"}))
	var queued: CommandResult = sliced.apply(later)
	checks.direct_command_respects_boundary = queued.code=="queued" and sliced.receipt(later.id).is_empty()
	var slices: int = 1
	while piece==null and slices<10000:
		piece=sliced.step_nonblocking(1)
		if piece==null: OS.delay_usec(50)
		slices+=1
	checks.complete_facts_match = piece!=null and full.world.freeze()==sliced.world.freeze()
	checks.command_waits_for_next_boundary = sliced.receipt(later.id).is_empty()
	checks.events_match = piece!=null and whole_tick.facts.map(func(event: SimEvent)->Dictionary:return event.to_record())==piece.facts.map(func(event: SimEvent)->Dictionary:return event.to_record())
	full.enqueue(later.to_record())
	full.step(); sliced.step()
	checks.next_boundary_once = not sliced.receipt(later.id).is_empty() and full.world.freeze()==sliced.world.freeze() and sliced.world.sim_tick==2
	full.dispose(); sliced.dispose()
	var fine: FineSimulation = FineSimulation.new(_world(content),content)
	var clock: GameSession = GameSession.new(fine,"fine-budget")
	clock.set_speed(1)
	clock.advance(0.9)
	clock.advance(0.1)
	for _frame: int in 2000:
		if not clock.running_slow: break
		clock.advance(0.0)
		if fine.waiting_for_worker(): OS.delay_usec(100)
	checks.cpu_slices_keep_elapsed_backlog = fine.world.sim_tick==10 and not clock.running_slow
	fine.dispose()
	return {"checks":checks,"steps_per_frame":frames,"final_tick":sim.world.sim_tick,"frame_budget_usec":GameSession.SYNCHRONOUS_BUDGET_USEC,"real_step_slices":slices}

func _room(id: String) -> Dictionary:
	return {"kind":"build_room","id":id,"room_type_id":"core:gp","floor_id":1,"origin":[35,68],"size":[4,4],"door":{"definition_id":"core:DR01","edge":"south","offset":1}}

func _case_06(content: HospitalContent) -> Dictionary:
	var world: WorldState=_world(content)
	var building: BuildService=BuildService.new(content)
	building.ensure(world)
	var draft: Dictionary=_room("preview_room")
	var before: Dictionary=world.freeze()
	var job: BuildPreviewJob=BuildPreviewJob.new(building,world,draft)
	for _unit: int in 4096:
		if job.complete: break
		job.advance(world,2000,1)
	var checks: Dictionary={"preview_complete_readonly":job.complete and job.result.get("ok",false) and before==world.freeze()}
	if not checks.preview_complete_readonly: return {"checks":checks,"preview":job.result}
	var direct: Dictionary=BuildService.new(content).preview(world,draft)
	checks.complete_plan_matches_blocking=direct.get("ok",false) and job.result.quote==direct.quote and job.result.changed_ids==direct.changed_ids
	var quoted: Dictionary=draft.duplicate(true)
	quoted.quote=job.result.quote.duplicate(true)
	quoted.record_key="preview_confirm"
	var changed: Dictionary=quoted.duplicate(true)
	changed.size=[5,4]
	var refused: CommandResult=building.execute(world,"build_room",changed)
	checks.confirm_replans_current_draft=not refused.accepted and refused.code=="material_change" and before==world.freeze()
	job.result.draft.origin[0]=41
	var cash: int=HospitalLedger.balance(world)
	var accepted: CommandResult=building.execute(world,"build_room",quoted)
	checks.original_draft_and_fee=accepted.accepted and world.facts.rooms.preview_room.origin==[35,68] and cash-HospitalLedger.balance(world)==int(job.result.price)
	var committed: Dictionary=world.freeze()
	var duplicate: CommandResult=building.execute(world,"build_room",quoted)
	checks.idempotent_no_second_charge=duplicate.accepted and duplicate.code=="duplicate" and world.freeze()==committed
	var other: WorldState=_world(content)
	var other_before: Dictionary=other.freeze()
	var other_quote: Dictionary=building.preview(other,draft)
	checks.geometry_reuse_has_no_world_or_draft_alias=other_quote.get("ok",false) and int(other_quote.price)==int(job.result.price) and other.freeze()==other_before and draft.origin==[35,68]
	var occupied: WorldState=_world(content)
	_visit(occupied,"preview_occupant",[36,70])
	var occupied_before: Dictionary=occupied.freeze()
	var occupied_job: BuildPreviewJob=BuildPreviewJob.new(building,occupied,draft)
	for _unit: int in 4096:
		if occupied_job.complete: break
		occupied_job.advance(occupied,2000,1)
	checks.cached_shape_keeps_occupancy_rejection=occupied_job.complete and not occupied_job.result.get("ok",true) and occupied.freeze()==occupied_before
	return {"checks":checks,"price":job.result.price,"units":job.units_checked,"maximum_unit_usec":job.maximum_unit_usec,"maximum_unit_phase":job.maximum_unit_phase,"atomic_overruns":job.atomic_overruns,"refused":refused.to_record()}

func _category(content: HospitalContent, item: Dictionary) -> Dictionary:
	var definition: Dictionary=content.facility_definition(item.definition_id)
	if definition.is_empty(): definition=content.definition("vertical_connectors",item.definition_id)
	for category: Dictionary in content.balance.equipment.classes:
		if category.id==definition.get("equipment_class",""): return category
	return {}

func _case_07(content: HospitalContent) -> Dictionary:
	var world: WorldState=_world(content,true)
	var maintenance: MaintenanceProbe=MaintenanceProbe.new(content,HospitalSpace.new(content))
	maintenance.ensure(world)
	var before: Dictionary=world.freeze()
	maintenance.boundaries(world)
	var checks: Dictionary={"idle_needs_no_class_query":maintenance.class_queries==0 and world.freeze()==before}
	var equipment: Dictionary=maintenance._equipment(world)
	maintenance.dispatch(world)
	maintenance.advance(world)
	checks.one_live_readonly_equipment_view = is_same(equipment,maintenance._equipment(world)) and equipment.is_read_only() and world.freeze()==before
	checks.view_references_real_equipment = equipment.keys().all(func(id: String)->bool:return is_same(equipment[id],world.facts.facilities.get(id,world.facts.connectors.get(id,world.facts.inventory.build_items.get(id,{})))))
	var expected: Dictionary={}
	for id: String in equipment:
		if not world.facts.inventory.build_items.has(id): expected[id]=maxf(0.0,float(equipment[id].condition)-float(_category(content,equipment[id]).wear_per_day))
	checks.placed_equipment_present=not expected.is_empty()
	world.facts.sim_tick=WorldState.TICKS_PER_DAY
	world.facts.maintenance.next_scan_tick=world.sim_tick+int(content.balance.equipment.scan_seconds)*10
	var rng: Dictionary=world.facts.rng.duplicate(true)
	maintenance.boundaries(world)
	var daily: bool=not expected.is_empty()
	for id: String in expected: daily=daily and is_equal_approx(float(equipment[id].condition),float(expected[id])) and int(equipment[id].last_wear_day)==1
	checks.full_daily_wear_once=daily and world.facts.rng==rng
	maintenance.class_queries=0
	before=world.freeze()
	maintenance.boundaries(world)
	checks.same_day_idempotent=world.freeze()==before and maintenance.class_queries==0
	world.facts.maintenance.next_scan_tick=world.sim_tick
	var expected_rng: WorldState=WorldState.new(world.freeze())
	var faults: Array=[]
	var draws: int=0
	for id: String in equipment:
		var item: Dictionary=equipment[id]
		if item.failed or item.pending_failure or world.sim_tick<int(item.repair_grace_until) or world.facts.inventory.build_items.has(id): continue
		var multiplier: int=1
		for index: int in content.balance.equipment.risk_condition_bounds.size():
			if float(item.condition)>=float(content.balance.equipment.risk_condition_bounds[index]):
				multiplier=int(content.balance.equipment.risk_multipliers[index])
				break
		if expected_rng.draw("equipment",10000)<int(_category(content,item).base_failure_bp)*multiplier: faults.append(id)
		draws+=1
	maintenance.boundaries(world)
	var same_faults: bool=true
	for id: String in equipment:
		if not world.facts.inventory.build_items.has(id): same_faults=same_faults and (bool(equipment[id].failed) or bool(equipment[id].pending_failure))==(id in faults)
	checks.scheduled_scan_exact_draws_and_faults=draws==expected.size() and world.facts.rng==expected_rng.facts.rng and same_faults
	var pending: WorldState=_world(content,true)
	var pending_maintenance: MaintenanceProbe=MaintenanceProbe.new(content,HospitalSpace.new(content))
	pending_maintenance.ensure(pending)
	var pending_id: String=""
	for id: String in pending_maintenance._equipment(pending):
		if not pending.facts.inventory.build_items.has(id) and pending_maintenance._safe_free(pending,id): pending_id=id; break
	checks.safe_pending_fixture=not pending_id.is_empty()
	if not pending_id.is_empty():
		pending.facts.facilities[pending_id].pending_failure=true
		rng=pending.facts.rng.duplicate(true)
		pending_maintenance.boundaries(pending)
		var item: Dictionary=pending.facts.facilities[pending_id]
		checks.pending_fault_applies_without_scan=item.failed and not item.pending_failure and not item.maintenance_order_id.is_empty() and pending.facts.rng==rng
	return {"checks":checks,"placed_count":expected.size(),"scan_draws":draws,"faults":faults}

func _case_08(content: HospitalContent) -> Dictionary:
	var world: WorldState=_world(content)
	_visit(world,"navigation_visit",[44,80])
	var space: HospitalSpace=HospitalSpace.new(content)
	space._navigation=SourceIdentityProbe.new()
	var before: Dictionary=world.freeze()
	var first: Dictionary=space.route(world,"navigation_visit",1,[48,84],[],{},true)
	var repeated: Dictionary=space.route(world,"navigation_visit",1,[48,84],[],{},true)
	var cold: Dictionary=HospitalSpace.new(content).route(world,"navigation_visit",1,[48,84],[],{},true)
	var checks: Dictionary={"warm_and_cold_exact_route":first.get("ok",false) and first==repeated and first==cold,"queries_readonly":world.freeze()==before}
	var cache: SourceIdentityProbe=space._navigation as SourceIdentityProbe
	var graph: FloorNavigation = cache.graph(space,world,1,world.facts.actors.navigation_visit,[],{})
	var start := Vector2i(44,80)
	var goal := Vector2i(48,84)
	var bound := Rect2(46,82,5,5)
	var one_way := func(from: Vector2i,to: Vector2i)->bool:
		return to.distance_squared_to(goal)>1 or from.distance_squared_to(goal)<=1
	var trapped: Dictionary = graph.find_path(start,goal,graph.geometry,one_way,[],[],false,false,bound)
	var escaped: Dictionary = graph.find_path(goal,start,graph.geometry,one_way,[],[],false,false,bound)
	checks.enclosed_goal_has_no_incoming_path = not trapped.ok and trapped==graph.find_path(start,goal,graph.geometry,one_way)
	checks.outgoing_path_keeps_engine_order = escaped.ok and escaped==graph.find_path(goal,start,graph.geometry,one_way)
	var first_source: Dictionary=cache.floor_source(space,world,1)
	var resident_sources: int=cache._sources.size()
	var same_source: Dictionary=cache.floor_source(space,world,1)
	checks.source_hit_shares_resident_payload=is_same(first_source,same_source) and cache._sources.size()==resident_sources
	# An unowned floor is still a valid geometry-query boundary. Its cache
	# identity cannot alias the acquired floor, even when no graph is built.
	cache.floor_source(space,world,2)
	checks.source_keys_separate_floors=cache._sources.has(str(world.get_instance_id())+":1") and cache._sources.has(str(world.get_instance_id())+":2") and is_same(first_source,cache.floor_source(space,world,1))
	var other_world: WorldState=WorldState.new(world.freeze())
	var other_source: Dictionary=cache.floor_source(space,other_world,1)
	checks.source_keys_separate_worlds=other_source==first_source and cache._sources[str(other_world.get_instance_id())+":1"].world.get_ref()==other_world and cache._sources[str(world.get_instance_id())+":1"].world.get_ref()==world
	# This is a hypothetical actor-only input, not a performed movement. Its
	# static floor facts are unchanged; live occupancy remains query-owned.
	other_world.facts.actors.navigation_visit.location.cell=[45,80]
	var identity_calls: int=cache.static_identity_calls
	cache.inherit_projection(world,other_world)
	var parent_record: Dictionary=cache._sources[str(world.get_instance_id())+":1"]
	var projected_record: Dictionary=cache._sources[str(other_world.get_instance_id())+":1"]
	checks.actor_projection_keeps_static_identity=projected_record.static_version==parent_record.static_version and projected_record.static_source==parent_record.static_source and projected_record.graphs==parent_record.graphs
	checks.actor_projection_reuses_sealed_source=is_same(projected_record.static_source,parent_record.static_source) and projected_record.static_source.is_read_only() and cache.static_identity_calls==identity_calls
	cache._trim_source_payloads(1)
	checks.key_memo_retains_no_evicted_source=cache._sources.is_empty() and cache._source_charged==0
	checks.source_key_rebuild_after_eviction=cache.floor_source(space,world,1)==first_source and world.freeze()==before
	var actual: FloorStaticGeometry=cache.floor_geometry(space,world,1)
	var hypothetical: Dictionary=cache.floor_source(space,world,1).duplicate(true)
	hypothetical.layout.blocked.append([48,84])
	var alternative: FloorStaticGeometry=cache.floor_geometry(space,world,1,hypothetical)
	checks.hypothetical_source_isolation=alternative._blocked.has(Vector2i(48,84)) and not actual._blocked.has(Vector2i(48,84)) and world.freeze()==before
	world.facts.floors.overrides["1"].blocked.append([48,84])
	world.touch()
	var blocked: Dictionary=space.route(world,"navigation_visit",1,[48,84],[],{},true)
	checks.real_geometry_invalidates=not blocked.get("ok",true)
	world.facts.floors.overrides["1"].blocked.erase([48,84])
	world.touch()
	before=world.freeze()
	cache._trim(1)
	var rebuilt: Dictionary=space.route(world,"navigation_visit",1,[48,84],[],{},true)
	var rebuilt_cold: Dictionary=HospitalSpace.new(content).route(world,"navigation_visit",1,[48,84],[],{},true)
	checks.evicted_borrower_and_rebuild=not actual._blocked.has(Vector2i(48,84)) and rebuilt.get("ok",false) and rebuilt==rebuilt_cold and world.freeze()==before
	var charge: int=cache.total_charge()
	checks.cache_observation_retained=charge>0
	return {"checks":checks,"route":rebuilt,"cache_charge":charge}
