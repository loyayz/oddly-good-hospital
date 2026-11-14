extends "res://tests/acceptance/staff_fixtures.gd"

const CASES: Dictionary = {
	"STAFF-82":"医院日常 §20；多人同到一张休息室沙发，实际入区后交接，实际到位才占用和入睡",
	"STAFF-81":"模拟经营§工资、临床团队§培养；离职请求后安全离院，途中读档，结清一次工资和未完成学费",
	"STAFF-80":"临床团队§2–3；新就诊创建与恢复一次初始化，真实离院同阶段结算病例且重复和恢复不重记",
	"STAFF-79":"临床团队§9、身心§4；稳定班表不重复发布资格变化，体力/劳累阈值与个人床排序保持实时",
	"STAFF-78":"docs/design/09-consultation-wellbeing.md §4；当前休班若等下次休班清醒将超1350秒则可提前真正睡450秒，保留本人床、安全交接与900秒闲时门槛",
	"STAFF-77":"docs/design/09-consultation-wellbeing.md §4–5；正式召回后旧点被占或失效可改往真实安全位置，保持他人占位、原义务与班表并恢复返岗",
	"STAFF-76":"docs/design/09-consultation-wellbeing.md §4、§5；真实到达院门后原移动安全结束才发布院外休整，恢复后不遗留移动，受阻返院等待且新路线正常返岗",
	"STAFF-01":"docs/design/07-clinical-team.md §1；医生与护士各三能力，五岗位单技能，资格不混用",
	"STAFF-02":"docs/design/07-clinical-team.md §3；实际完成按岗位能力归并一次，取消不成长，合格失败治疗仍成长",
	"STAFF-03":"docs/design/07-clinical-team.md §3；实践门槛20/50/100/180，保留未解锁经验且不绕过手术入门",
	"STAFF-04":"docs/design/07-clinical-team.md §3、§11；课程研究、实践和现金不足不产生部分效果",
	"STAFF-05":"docs/design/07-clinical-team.md §3、§11；课程费用、R17与人类工时及护士手术入门正确冻结",
	"STAFF-06":"docs/design/07-clinical-team.md §3、§11；真实桌位独占、实际带教工作率与课程完成唯一",
	"STAFF-07":"docs/design/07-clinical-team.md §3、§11；暂停恢复保留课程余量，取消按未完成比例只退款一次",
	"STAFF-08":"docs/design/07-clinical-team.md §3；实践掌握终结半程课程并退款，不冒充结课",
	"STAFF-09":"docs/design/07-clinical-team.md §3；同阶段真实结课优先实践，不重复升级退款",
	"STAFF-10":"docs/design/07-clinical-team.md §2；逐级评估500币120秒，日末按最终职称结算全天在职工资",
	"STAFF-11":"docs/design/07-clinical-team.md §1、§11；培养目标只提示，不清实践或取消原课程",
	"STAFF-12":"docs/design/07-clinical-team.md §8.1、§13；docs/design/08-hospital-life.md §10；护士上岗直接接班，无工作台排队或整理行程",
	"STAFF-13":"docs/design/07-clinical-team.md §9；1800秒一日与600秒三班边界一致",
	"STAFF-14":"docs/design/07-clinical-team.md §9、§10；至少一休且跨日最多连续两班，前日尾部统计保留，非法编辑原子拒绝",
	"STAFF-15":"docs/design/12-implementation-plan.md 第15阶段15.2；建议保留锁定，无关变化不拒绝，相关变化须重核",
	"STAFF-16":"docs/design/07-clinical-team.md §9；休息换班不强拆当前安全诊疗、手术或转床",
	"STAFF-17":"docs/design/07-clinical-team.md §9；欠休跨日保存，时间和能量双终点不能被改班绕过",
	"STAFF-18":"docs/design/09-consultation-wellbeing.md §5；带薪假从实际离院足额计时，取消召回不回滚恢复",
	"STAFF-19":"docs/design/09-consultation-wellbeing.md §4、§5；劳累90安全长休，55终点前不能召回接单",
	"STAFF-20":"docs/design/09-consultation-wellbeing.md §4；工作移动休息和待岗按实际速率积分，不复制护士劳累",
	"STAFF-21":"docs/design/09-consultation-wellbeing.md §4 空闲时自然短休；复用当前派工结果，无替手预测或每池限额，不抢断或强召回",
	"STAFF-22":"docs/design/09-consultation-wellbeing.md §4 找到能真正使用的休息位置；就近使用兼容空座，无座再喝茶",
	"STAFF-23":"docs/design/09-consultation-wellbeing.md §4 四类职员都需要真正睡觉；900秒无床自愿睡眠不等床或离院",
	"STAFF-24":"docs/design/09-consultation-wellbeing.md §4 四类职员都需要真正睡觉；清醒1350秒后无合法睡眠位置不离院；新有合法个人床才真实开始睡眠",
	"STAFF-25":"docs/design/09-consultation-wellbeing.md §4 四类职员都需要真正睡觉；睡25秒后移床20秒仍余425秒",
	"STAFF-26":"docs/design/09-consultation-wellbeing.md §4 四类职员都需要真正睡觉；四岗位实际450秒才清醒归零，恢复不叠加",
	"STAFF-27":"docs/design/09-consultation-wellbeing.md §6；娱乐开场才消耗次数冷却，30秒恢复有上限，双人不补搭档",
	"STAFF-28":"docs/design/09-consultation-wellbeing.md §6；合法非医生待岗可娱乐，工作覆盖与睡眠补休优先",
	"STAFF-29":"docs/design/08-hospital-life.md §17.2、§17.4；公共兼容空座优先，员工活动占用位不得被预占",
	"STAFF-30":"docs/design/08-hospital-life.md §17.4；取消时间硬筛选，保留环境差10与性格定点评分，手选保持目标",
	"STAFF-31":"docs/design/08-hospital-life.md §17.3；安抚椅真实连续20秒减怒3且每Visit一次，离位读档不重领",
	"STAFF-32":"docs/design/08-hospital-life.md §17.3；罩椅只减半当前噪声怒气分量，不改变环境和其他原因",
	"STAFF-33":"docs/design/08-hospital-life.md §17.3；阅览椅减压0.04与活力椅回能1.2替代普通同类速率",
	"STAFF-34":"docs/design/08-hospital-life.md §17；真实候诊随机产生生活需求，临床预约优先，暂离保留票序等时",
	"STAFF-35":"docs/design/08-hospital-life.md §17.1、§17.2；8秒安全使用或兜底，45秒寻找上限，需求效果与暂离原因唯一",
	"STAFF-36":"docs/design/11-growth-arrivals-recruitment.md §6.1、§6.2、§6.4；标准候选稳定、原价录用一次、序号递增，不赠本院实践",
	"STAFF-37":"docs/design/11-growth-arrivals-recruitment.md §6.2、§6.5；资金入口失败不收费，成功从1F真实录用tick付薪",
	"STAFF-38":"docs/design/11-growth-arrivals-recruitment.md §6.1、§6.4；寻访100币120秒三身份，冻结名额与随机结果，取消不退款",
	"STAFF-39":"docs/design/11-growth-arrivals-recruitment.md §6.2、§6.4；四岗位每日简历、两日到期与关注互斥，未录用不收费",
	"STAFF-40":"docs/design/11-growth-arrivals-recruitment.md §6.5、§6.6；真实完成与研究120秒余数成长，贡献最大者唯一领取，护士不发通用等级",
	"STAFF-41":"docs/design/09-consultation-wellbeing.md §4；个人床完整去返程与当前障碍，护理交接保持床位上限及实时排他",
	"STAFF-42":"docs/design/08-hospital-life.md §17.2、§17.4；选座邻居查询保留真实路线、朋友关系与候选顺序，手动目标到场竞争",
	"STAFF-43":"docs/design/07-clinical-team.md §3、§11；岗位候选、结算回执、茶位及招聘窄投影保留实时资格与唯一成长",
	"STAFF-44":"docs/design/07-clinical-team.md §8、§11；等候占用、共享桌位、办公室选位保留实时权限、预约与独占",
	"STAFF-45":"公共设施区域寻址规格 §2、§3；双区域自动出发无具体设施预约，真实到场本区取位",
	"STAFF-46":"公共设施区域寻址规格 §4、§5；手动固定繁忙设施，真实释放后接续",
	"STAFF-47":"公共设施区域寻址规格 §4；厕所短时排队、实际退出与精确45秒开用边界",
	"STAFF-48":"公共设施区域寻址规格 §1、§4；后请求但先实际到椅者取得最后空位，途中无预约且临床原票优先",
	"STAFF-49":"公共设施区域寻址规格 §5；双人最后到场前无预约收费，必要任务取消整组",
	"STAFF-50":"公共设施区域寻址规格 §7；公共意图保存恢复不刷新目标、起时或队序",
	"STAFF-51":"公共设施区域寻址规格 §3；手动目标移除停止，不静默改用另一设施",
	"STAFF-52":"公共设施区域寻址规格 §3、§4；员工区域短休，实际走路无恢复，到场本区取位",
	"STAFF-53":"公共设施区域寻址规格 §6；个人床自动分配、长期独占、恢复与睡眠失败依据在实际资源变化时重评",
	"STAFF-54":"公共设施区域寻址规格 §6；兼容最大匹配、缺床员工优先和稳定行程择优",
	"STAFF-55":"公共设施区域寻址规格 §6；同身份库存保归属，正式移除释放",
	"STAFF-56":"公共设施区域寻址规格 §6、§7；导入重映射床主、手动目标和区域身份",
	"STAFF-58":"公共设施区域寻址规格 §5；新清扫工作使未开场娱乐安全取消，完成原离位后接单",
	"STAFF-59":"公共设施区域寻址规格 §5；开场前重核压力和同时娱乐人数，失去资格整组取消且不消费",
	"STAFF-60":"公共设施区域寻址规格 §6；新人缺床不借，原主人离职结清且无实际使用后自动分配释放床",
	"STAFF-61":"公共设施区域寻址规格 §3；跨层入口下界与全部合法入口的精确行程一致，预算边界不丢候选",
	"STAFF-62":"公共设施区域寻址规格 §2、§7；实际占用与意图结束/保存后的身体退出保持合法所有者",
	"STAFF-63":"公共设施区域寻址规格 §4；厕所连续排队20秒怒气边界，走路/使用清零，饮水不叠排队怒气",
	"STAFF-64":"公共设施区域寻址规格 §3、§4；走向A的队首只竞争A，B可真实并行取位",
	"STAFF-65":"公共设施区域寻址规格 §3；本区固定几何全不适配时自动换区，原起点与累计额度保持",
	"STAFF-66":"docs/design/08-hospital-life.md §20；清洁行程由真实移动推进，途中不重复整程报价且不提前施工",
	"STAFF-67":"公共设施区域寻址规格 §6；无主床暂受身体阻挡，实际让出后在几何不变时重试分配",
	"STAFF-68":"公共设施区域寻址规格 §4；生活服务实际使用和返回期间不重算临床选址，真实返回后接续原票",
	"STAFF-69":"公共设施区域寻址规格 §1；未安排诊室的公共候诊到区选一次、腾空后抽签。体验更新读取真实就座状态",
	"STAFF-70":"公共设施区域寻址规格 §3、§5；已选短程目标到位后不全区重选，手动目标不执行自动排名",
	"STAFF-71":"公共设施区域寻址规格 §3、§4；早到者仅竞争当前目标，短休和娱乐可取得其他本区候选并真实开用",
	"STAFF-72":"公共设施区域寻址规格 §3、§4；用途失效重新选区，地面无路待重试不掩盖原45秒期限",
	"STAFF-73":"公共设施区域寻址规格 §6；单向可达但不可返回的无主个人床不分配，双向恢复后才建立长期归属",
	"STAFF-74":"公共设施区域寻址规格 §4、§7；期限后先真实离开门口或交通登离区，保存恢复后到安全点才开始8秒兜底",
	"STAFF-75":"公共设施区域寻址规格 §3；完整入口候选保留，整数/小数起点、实际身体阻挡及稳定平局与独立完整枚举一致"
}

func run(t) -> void:
	_content = HospitalContent.new()
	_recorder = t
	_cache = t.checkpoints(_content,"res://tests/acceptance/staff_fixtures.gd",self)
	for case_id: String in CASES:
		if not t.wants(case_id): continue
		t.begin_case(case_id)
		if not _content.error.is_empty():
			t.check(case_id,false,{"content_error":_content.error})
			continue
		if case_id=="STAFF-82":
			_case_82(t)
			continue
		if case_id=="STAFF-81":
			_case_81(t)
			continue
		if case_id=="STAFF-80":
			preload("res://tests/acceptance/staff_fact_boundaries.gd").new().run_lifecycle(t,_content)
			continue
		if case_id=="STAFF-79":
			preload("res://tests/acceptance/staff_fact_boundaries.gd").new().run(t,_content)
			continue
		if case_id=="STAFF-78":
			preload("res://tests/acceptance/staff_scheduled_sleep.gd").new().run_case(t,_content)
			continue
		if case_id=="STAFF-77":
			preload("res://tests/acceptance/staff_return_handoff.gd").new().run_case(t,_content)
			continue
		if case_id=="STAFF-76":
			_case_76(t)
			continue
		if int(case_id.right(2))>=69:
			preload("res://tests/acceptance/public_phase_use.gd").new().run(t,_content,case_id)
			continue
		if int(case_id.right(2))>=45:
			preload("res://tests/acceptance/public_area_use.gd").new().run(t,_content,case_id)
			continue
		await call("_case_"+case_id.right(2),t)


func _case_41(t) -> void:
	await preload("res://tests/acceptance/staff_query_batches.gd").new().run(t,_content)

func _case_42(t) -> void:
	preload("res://tests/acceptance/waiting_query_batches.gd").new().run(t,_content)

func _case_43(t) -> void:
	preload("res://tests/acceptance/staff_repeated_work.gd").new().run(t,_content)

func _case_44(t) -> void:
	preload("res://tests/acceptance/staff_repeated_work.gd").new().run_views(t,_content)

func _case_01(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor","nurse":"nurse","cleaner":"cleaner","researcher":"researcher"})
	var doctor: Dictionary = x.world.facts.staff.doctor
	var nurse: Dictionary = x.world.facts.staff.nurse
	var model_ok: bool = HospitalClinicalDevelopment.tracks(doctor)==["diagnosis","treatment","surgery"] and HospitalClinicalDevelopment.tracks(nurse)==["diagnosis","care","surgery"]
	model_ok = model_ok and doctor.abilities.diagnosis==1 and doctor.abilities.treatment==1 and doctor.abilities.surgery==0 and nurse.abilities.diagnosis==1 and nurse.abilities.care==1 and nurse.abilities.surgery==0
	for id: String in ["cleaner","researcher"]:
		model_ok = model_ok and x.world.facts.staff[id].skill==1 and x.world.facts.staff[id].has("job_practice")
	model_ok = model_ok and not nurse.certificates.has("q_gp") and not nurse.certificates.has("q_or") and not doctor.has("job_practice") and not nurse.has("job_practice")
	t.check("STAFF-01",model_ok,{"doctor":doctor,"nurse":nurse})

func _case_02(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor","nurse":"nurse"})
	_facility(x,"diagnosis","core:FUR02",[42,76])
	var visit: Dictionary = _visit(x)
	var gp_data: Dictionary = {"doctor_fee":12,"facility_fee":8}
	HospitalClinic.Flow.freeze_gp(x.c,x.world,visit,x.world.facts.staff.doctor,x.world.facts.facilities.diagnosis,gp_data)
	var session: Dictionary = x.c._start(x.world,visit,"gp","diagnosis",["doctor"],200,gp_data)
	session.remaining_ticks = 1
	x.c.advance(x.world)
	x.c._complete_service(x.world,session)
	x.c.settle_practice(x.world)
	var examination: Dictionary = x.c._start(x.world,visit,"spectrum","diagnosis",["nurse"],200,{"evidence":15.0,"facility_fee":6})
	examination.remaining_ticks = 1
	x.c.advance(x.world)
	x.c._complete_service(x.world,examination)
	x.c.settle_practice(x.world)
	var cancelled: Dictionary = x.c._start(x.world,visit,"spectrum","diagnosis",["nurse"],200,{"evidence":15.0,"facility_fee":6})
	x.world.facts.sessions.erase(cancelled.id)
	x.c._complete_service(x.world,cancelled)
	var attempt_id: String = "completed_failed_treatment"
	x.world.facts.attempts[attempt_id] = {"id":attempt_id,"visit_id":visit.id,"plan_id":visit.requested_plan_id,"staff_ids":["doctor"],"facility_fee":12,"cure_fee":30,"recovery_ticks":0,"result":false}
	visit.attempt_ids.append(attempt_id)
	var failed: Dictionary = x.c._start(x.world,visit,"outpatient","diagnosis",["doctor"],200,{"attempt_id":attempt_id})
	failed.remaining_ticks = 1
	x.c.advance(x.world)
	x.c.settle_practice(x.world)
	x.c.settle_practice(x.world)
	var doctor: Dictionary = x.world.facts.staff.doctor
	var nurse: Dictionary = x.world.facts.staff.nurse
	t.check("STAFF-02",doctor.practice.diagnosis==1 and doctor.practice.treatment==1 and nurse.practice.diagnosis==1 and nurse.practice.care==0 and nurse.completed_jobs.size()==1 and doctor.completed_jobs.size()==2,{"doctor_practice":doctor.practice,"nurse_practice":nurse.practice})

func _case_03(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor"})
	var doctor: Dictionary = x.world.facts.staff.doctor
	doctor.practice.treatment = 20
	doctor.practice.surgery = 180
	x.d.settle(x.world)
	var thresholds_ok: bool = doctor.abilities.treatment==1 and doctor.practice.treatment==20 and doctor.abilities.surgery==0
	x.world.facts.research.append("core:R11")
	for boundary: Array in [[20,2],[50,3],[100,4],[180,5]]:
		doctor.practice.treatment = boundary[0]
		x.world.fact_record_changed("staff_growth","doctor")
		x.d.settle(x.world)
		x.d.settle(x.world)
		thresholds_ok = thresholds_ok and doctor.abilities.treatment==boundary[1] and doctor.practice.treatment==boundary[0]
	x.c._practice(x.world,"doctor","treatment","cap_work")
	x.c.settle_practice(x.world)
	thresholds_ok = thresholds_ok and doctor.practice.treatment==180 and doctor.title_id=="core:DT01" and doctor.abilities.surgery==0 and doctor.completed_courses.is_empty()
	t.check("STAFF-03",thresholds_ok,{"abilities":doctor.abilities,"practice":doctor.practice})

func _case_04(t) -> void:
	var x: Dictionary = _training_fixture()
	x.world.facts.research.clear()
	var cash_before: int = HospitalLedger.balance(x.world)
	var gate_ok: bool = not x.d.execute(x.world,"train_staff",{"staff_id":"doctor","track":"treatment","desk_id":"desk"}).accepted
	gate_ok = gate_ok and not x.d.execute(x.world,"train_staff",{"staff_id":"nurse","track":"surgery","desk_id":"desk"}).accepted
	x.world.facts.research = ["core:R11","core:R34"]
	x.world.facts.staff.doctor.abilities.treatment = 2
	gate_ok = gate_ok and not x.d.execute(x.world,"train_staff",{"staff_id":"doctor","track":"treatment","desk_id":"desk"}).accepted
	gate_ok = gate_ok and HospitalLedger.balance(x.world)==cash_before and x.world.facts.training_jobs.is_empty()
	x.world.facts.staff.doctor.abilities.treatment = 1
	_cash(x,399)
	gate_ok = gate_ok and not x.d.execute(x.world,"train_staff",{"staff_id":"doctor","track":"treatment","desk_id":"desk"}).accepted and HospitalLedger.balance(x.world)==399 and x.world.facts.training_jobs.is_empty()
	t.check("STAFF-04",gate_ok,{"cash":HospitalLedger.balance(x.world),"jobs":x.world.facts.training_jobs})

func _case_05(t) -> void:
	var x: Dictionary = _training_fixture()
	var normal: Dictionary = x.d.preview(x.world,"doctor","treatment")
	var nurse_entry: Dictionary = x.d.preview(x.world,"nurse","surgery")
	var job: Dictionary = _enroll(x)
	x.world.facts.research.append("core:R17")
	var discounted: Dictionary = x.d.preview(x.world,"nurse","care")
	var quote_ok: bool = normal.ok and normal.cost==400 and normal.work_ticks==1080 and nurse_entry.ok and nurse_entry.cost==200 and nurse_entry.work_ticks==1080 and discounted.ok and discounted.cost==200 and discounted.work_ticks==540
	quote_ok = quote_ok and not job.is_empty() and job.cost==400 and job.total_work_milli==1080000 and HospitalLedger.balance(x.world)==24400
	t.check("STAFF-05",quote_ok,{"normal":normal,"nurse_entry":nurse_entry,"discounted":discounted,"frozen":job})

func _case_06(t) -> void:
	var x: Dictionary = _training_fixture()
	var job: Dictionary = _enroll(x)
	var busy: CommandResult = x.d.execute(x.world,"train_staff",{"staff_id":"doctor","track":"diagnosis","desk_id":"desk"})
	var second: Dictionary = _enroll(x,"nurse","care")
	x.d.dispatch(x.world)
	var desk_ok: bool = not busy.accepted and not job.is_empty() and not second.is_empty() and job.state=="working" and second.desk_id.is_empty()
	_training_ticks(x,1080)
	x.d.settle(x.world)
	var trained: Dictionary = x.world.facts.staff.doctor
	desk_ok = desk_ok and job.state=="completed" and trained.abilities.treatment==2 and trained.completed_courses.size()==1 and trained.growth_history.size()==1 and HospitalLedger.balance(x.world)==24000
	var mentor_fixture: Dictionary = _training_fixture()
	HospitalFactory._add_staff(mentor_fixture.world,"mentor","导师","doctor",[52,80],_content)
	for service: String in ["d","s","w","r","f"]:
		mentor_fixture[service].ensure(mentor_fixture.world)
	var mentor: Dictionary = mentor_fixture.world.facts.staff.mentor
	mentor.title_id = "core:DT03"
	mentor.abilities.treatment = 3
	mentor.scheduled_kind = "training"
	mentor.on_shift = true
	var desk_layout: Dictionary = mentor_fixture.space.facility_layout(mentor_fixture.world,"desk")
	var operator: Array = desk_layout.operator_cells[0]
	var teacher_cell: Array = [int(operator[0])+mentor_fixture.space.clearance(mentor_fixture.world.facts.actors.doctor),int(operator[1])]
	# A real approach from the free north cell avoids crossing the desk
	# use envelope or the trainee's independent operator position.
	_position(mentor_fixture,"mentor",[int(teacher_cell[0]),int(teacher_cell[1])-2])
	var taught: Dictionary = _enroll(mentor_fixture,"doctor","treatment","mentor")
	mentor_fixture.d.dispatch(mentor_fixture.world)
	var before_solo: int = int(taught.get("remaining_work_milli",0))
	mentor_fixture.d.advance(mentor_fixture.world)
	var solo_delta: int = before_solo-int(taught.get("remaining_work_milli",0))
	for _tick: int in 200:
		if mentor_fixture.space.at(mentor_fixture.world,"mentor",1,teacher_cell) and mentor_fixture.space.at(mentor_fixture.world,"doctor",1,operator) and not mentor_fixture.world.facts.moves.has("mentor"):
			break
		mentor_fixture.world.facts.sim_tick += 1
		mentor_fixture.space.advance(mentor_fixture.world)
		mentor_fixture.d.dispatch(mentor_fixture.world)
		mentor_fixture.d.advance(mentor_fixture.world)
	var teacher_at_desk: bool = mentor_fixture.space.at(mentor_fixture.world,"mentor",1,teacher_cell)
	var student_at_desk: bool = mentor_fixture.space.at(mentor_fixture.world,"doctor",1,operator)
	mentor_fixture.d.dispatch(mentor_fixture.world)
	mentor_fixture.world.facts.sim_tick += 1
	var before_joint: int = int(taught.get("remaining_work_milli",0))
	mentor_fixture.d.advance(mentor_fixture.world)
	var joint_delta: int = before_joint-int(taught.get("remaining_work_milli",0))
	mentor.on_shift = false
	mentor_fixture.world.facts.sim_tick += 1
	var before_absent: int = int(taught.get("remaining_work_milli",0))
	mentor_fixture.d.advance(mentor_fixture.world)
	var absent_delta: int = before_absent-int(taught.get("remaining_work_milli",0))
	desk_ok = desk_ok and teacher_at_desk and student_at_desk and solo_delta==1000 and joint_delta==1250 and absent_delta==1000 and taught.get("total_work_milli",0)==1080000
	t.check("STAFF-06",desk_ok,{"course":job,"second_course":second,"completed":trained.completed_courses,"teacher_at_desk":teacher_at_desk,"student_at_desk":student_at_desk,"mentored_course":taught,"operator":operator,"teacher_cell":teacher_cell,"teacher_location":mentor_fixture.world.facts.actors.mentor.location,"teacher_move":mentor_fixture.world.facts.moves.get("mentor",{}),"teacher_failure":mentor_fixture.space.movement_failure(mentor_fixture.world,"mentor"),"student_location":mentor_fixture.world.facts.actors.doctor.location,"solo_work":solo_delta,"joint_work":joint_delta,"absent_work":absent_delta})

func _case_07(t) -> void:
	var x: Dictionary = _training_checkpoint(540)
	var job: Dictionary = x.world.facts.training_jobs[x.world.facts.staff.doctor.training_job_id]
	var saved_id: String = str(job.get("id",""))
	var remaining: int = int(job.get("remaining_work_milli",-1))
	x.d.suspend_facility(x.world,"desk","移动研究桌")
	_training_ticks(x,1)
	x = _restore(x)
	job = x.world.facts.training_jobs.get(saved_id,{})
	var frozen_remaining: int = int(job.get("remaining_work_milli",-1))
	var cancel: CommandResult = x.d.execute(x.world,"cancel_training",{"staff_id":"doctor"})
	var balance_after: int = HospitalLedger.balance(x.world)
	var again: CommandResult = x.d.execute(x.world,"cancel_training",{"staff_id":"doctor"})
	t.check("STAFF-07",remaining==540000 and frozen_remaining==remaining and cancel.accepted and not again.accepted and job.get("refund",-1)==200 and job.state=="cancelled" and HospitalLedger.balance(x.world)==balance_after and balance_after==24600 and x.world.facts.staff.doctor.abilities.treatment==1 and x.d.validate(x.world).is_empty(),{"remaining":frozen_remaining,"job":job,"cash":balance_after})

func _case_08(t) -> void:
	var x: Dictionary = _training_checkpoint(540)
	var job: Dictionary = x.world.facts.training_jobs[x.world.facts.staff.doctor.training_job_id]
	x.world.facts.staff.doctor.practice.treatment = 20
	x.world.fact_record_changed("staff_growth","doctor")
	x.d.settle(x.world)
	var saved_id: String = job.id
	x = _restore(x)
	x.d.settle(x.world)
	job = x.world.facts.training_jobs[saved_id]
	var doctor: Dictionary = x.world.facts.staff.doctor
	t.check("STAFF-08",doctor.abilities.treatment==2 and job.state=="superseded" and job.refund==200 and doctor.completed_courses.is_empty() and doctor.training_job_id.is_empty() and HospitalLedger.balance(x.world)==24600 and doctor.growth_history.size()==1 and doctor.growth_history[0].source=="practice",{"job":job,"history":doctor.growth_history})

func _case_09(t) -> void:
	var x: Dictionary = _training_checkpoint(1079)
	var job: Dictionary = x.world.facts.training_jobs[x.world.facts.staff.doctor.training_job_id]
	x.world.facts.staff.doctor.practice.treatment = 20
	x.world.fact_record_changed("staff_growth","doctor")
	_training_ticks(x,1)
	x.d.settle(x.world)
	var doctor: Dictionary = x.world.facts.staff.doctor
	t.check("STAFF-09",job.state=="completed" and job.refund==0 and doctor.abilities.treatment==2 and doctor.completed_courses.size()==1 and doctor.growth_history.size()==1 and HospitalLedger.balance(x.world)==24400,{"job":job,"history":doctor.growth_history})

func _case_10(t) -> void:
	var x: Dictionary = _training_fixture()
	var doctor: Dictionary = x.world.facts.staff.doctor
	var premature: CommandResult = x.d.execute(x.world,"promote_staff",{"staff_id":"doctor","desk_id":"desk"})
	doctor.cured_cases = 20
	doctor.abilities.treatment = 2
	x.world.facts.research.append("core:R17")
	var promotion_quote: Dictionary = x.d.preview(x.world,"doctor","treatment","promotion")
	var promotion: CommandResult = x.d.execute(x.world,"promote_staff",{"staff_id":"doctor","desk_id":"desk"})
	x.d.dispatch(x.world)
	_training_ticks(x,1199)
	# The legal final-work boundary is the last tick of this hospital day.
	x.world.facts.sim_tick = 17998
	x.f.settle(x.world)
	var old_title: String = doctor.title_id
	_training_ticks(x,1)
	var day_numerator: int = x.f.pending_wage_numerator(doctor,17999)
	x.f.settle(x.world)
	var promotion_ok: bool = not premature.accepted and promotion.accepted and promotion_quote.cost==500 and promotion_quote.work_ticks==1200 and old_title=="core:DT01" and doctor.title_id=="core:DT02" and doctor.title_rate_changed_tick==17999 and doctor.wage_remainder==0 and day_numerator==180*18000
	var payment: Dictionary = x.world.facts.ledger.entries.get("doctor:wages_day_1",{})
	promotion_ok = promotion_ok and payment.get("cost",-1)==180
	t.check("STAFF-10",promotion_ok,{"quote":promotion_quote,"title":doctor.title_id,"rate_tick":doctor.title_rate_changed_tick,"day_end_payment":payment})

func _case_11(t) -> void:
	var x: Dictionary = _training_fixture()
	var job: Dictionary = _enroll(x)
	var doctor: Dictionary = x.world.facts.staff.doctor
	doctor.practice.diagnosis = 7
	var cash_before: int = HospitalLedger.balance(x.world)
	var changed: CommandResult = x.d.execute(x.world,"set_growth_direction",{"staff_id":"doctor","track":"diagnosis"})
	var invalid_goal: CommandResult = x.d.execute(x.world,"set_growth_direction",{"staff_id":"nurse","track":"treatment"})
	var nurse_promotion: Dictionary = x.d.preview(x.world,"nurse","care","promotion")
	t.check("STAFF-11",changed.accepted and not invalid_goal.accepted and not nurse_promotion.ok and doctor.growth_direction=="diagnosis" and doctor.practice.diagnosis==7 and doctor.training_job_id==job.id and job.track=="treatment" and job.state=="waiting" and HospitalLedger.balance(x.world)==cash_before and job.desk_id.is_empty(),{"goal":doctor.growth_goal,"course":job})

func _case_12(t) -> void:
	var x: Dictionary = _fixture({"nurse":"nurse"})
	var nurse: Dictionary = x.world.facts.staff.nurse
	x.s.boundaries(x.world)
	x.d.dispatch(x.world)
	var eligible: bool = nurse.on_shift and x.c._can_start(x.world,nurse)
	t.check("STAFF-12",eligible and not nurse.has("base_task") and not x.world.facts.moves.has("nurse"),{"on_shift":nurse.on_shift,"eligible":eligible})

func _case_13(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor"})
	var clock_ok: bool = true
	for item: Array in [[0,0],[5999,0],[6000,1],[11999,1],[12000,2],[17999,2],[18000,0]]:
		x.world.facts.sim_tick = item[0]
		x.s.boundaries(x.world)
		clock_ok = clock_ok and x.s.shift_index(x.world)==item[1] and int(x.world.facts.staff_schedule.day)==int(item[0])/18000
	t.check("STAFF-13",clock_ok,{"tick":x.world.sim_tick,"shift":x.s.shift_index(x.world)})

func _case_14(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor"})
	var original: Array = x.world.facts.staff.doctor.schedule.duplicate(true)
	var no_rest: CommandResult = x.s.execute(x.world,"apply_schedule",{"changes":[{"staff_id":"doctor","schedule":_schedule(["outpatient","outpatient","outpatient"])}]})
	var atomic: bool = not no_rest.accepted and x.world.facts.staff.doctor.schedule==original
	# Today's late override plus tomorrow's proposed early and middle is a real
	# three-shift chain even though the new cyclic template has a late rest.
	x.world.facts.sim_tick = 12000
	x.world.facts.staff.doctor.schedule_overrides["1"] = {"kind":"rest","pools":[],"locked":false}
	x.world.facts.staff.doctor.schedule_overrides["2"] = {"kind":"outpatient","pools":[],"locked":false}
	var across_day: CommandResult = x.s.execute(x.world,"apply_schedule",{"changes":[{"staff_id":"doctor","schedule":_schedule(["outpatient","outpatient","rest"])}]})
	atomic = atomic and not across_day.accepted and x.world.facts.staff.doctor.schedule==original
	x.world.facts.staff.doctor.schedule_overrides.erase("2")
	var legal: Array = _schedule(["outpatient","rest","outpatient"])
	var applied: CommandResult = x.s.execute(x.world,"apply_schedule",{"changes":[{"staff_id":"doctor","schedule":legal}]})
	x = _restore(x)
	var previous_day_ok: bool = true
	var previous_day_results: Array = []
	for boundaries_first: bool in [false,true]:
		var rollover: Dictionary = _fixture({"doctor":"doctor","colleague":"doctor"})
		for member: Dictionary in rollover.world.facts.staff.values():
			member.schedule = _schedule(["rest","outpatient","outpatient"])
		rollover.world.facts.sim_tick = 17999
		rollover.s.boundaries(rollover.world)
		rollover.world.facts.sim_tick = 18000
		if boundaries_first:
			rollover.s.boundaries(rollover.world)
		var before_preview: Dictionary = rollover.world.freeze()
		var rollover_preview: Dictionary = rollover.s.suggestion(rollover.world)
		var preview_readonly: bool = rollover.world.freeze()==before_preview
		var quoted_tail: int = int(rollover_preview.basis.doctor.get("previous_day_work_tail",-1))
		var before_rejection: Dictionary = rollover.world.freeze()
		# The first employee's edit is legal. A later invalid edit must not
		# roll either employee's day or partially apply the valid first change.
		var rollover_rejected: CommandResult = rollover.s.execute(rollover.world,"apply_schedule",{"basis":rollover_preview.basis,"changes":[
			{"staff_id":"colleague","schedule":_schedule(["rest","rest","outpatient"])},
			{"staff_id":"doctor","schedule":_schedule(["outpatient","outpatient","rest"])}]})
		var unchanged: bool = rollover.world.freeze()==before_rejection
		var legal_rollover: Array = _schedule(["rest","outpatient","rest"])
		var rollover_accepted: CommandResult = rollover.s.execute(rollover.world,"apply_schedule",{"basis":rollover_preview.basis,"changes":[{"staff_id":"doctor","schedule":legal_rollover}]})
		var continued: Dictionary = _restore(rollover)
		var preserved_tail: bool = continued.world.facts.staff.doctor.previous_day_work_tail==2 and continued.world.facts.staff.doctor.schedule_day==1 and continued.world.facts.staff.doctor.schedule==legal_rollover and continued.s.validate(continued.world).is_empty()
		previous_day_ok = previous_day_ok and preview_readonly and quoted_tail==2 and not rollover_rejected.accepted and rollover_rejected.code=="invalid_schedule" and unchanged and rollover_accepted.accepted and preserved_tail
		previous_day_results.append({"boundaries_first":boundaries_first,"preview_readonly":preview_readonly,"quoted_tail":quoted_tail,"rejected":rollover_rejected.code,"unchanged":unchanged,"legal_edit":rollover_accepted.code,"saved_tail":preserved_tail})
	var incomplete: WorldState = WorldState.new(x.world.freeze())
	incomplete.facts.staff.doctor.erase("previous_day_work_tail")
	var incomplete_before: Dictionary = incomplete.freeze()
	var incomplete_error: String = incomplete.validate(_content)
	var missing_tail_rejected: bool = not incomplete_error.is_empty() and incomplete.freeze()==incomplete_before
	var invalid_tails: Array = []
	for invalid_value: Variant in [null,-1,int(_content.balance.schedule.max_consecutive_work_shifts)+1,0.5,"0"]:
		var invalid: WorldState = WorldState.new(x.world.freeze())
		invalid.facts.staff.doctor.previous_day_work_tail = invalid_value
		var invalid_before: Dictionary = invalid.freeze()
		var invalid_reason: String = invalid.validate(_content)
		var rejected_readonly: bool = not invalid_reason.is_empty() and invalid.freeze()==invalid_before
		invalid_tails.append({"value":invalid_value,"rejected_readonly":rejected_readonly,"reason":invalid_reason})
		missing_tail_rejected = missing_tail_rejected and rejected_readonly
	t.check("STAFF-14",atomic and applied.accepted and x.world.facts.staff.doctor.schedule==legal and x.s.validate(x.world).is_empty() and previous_day_ok and missing_tail_rejected,{"no_rest":no_rest.code,"across_day":across_day.code,"schedule":x.world.facts.staff.doctor.schedule,"previous_day":previous_day_results,"missing_tail":{"validation_error":incomplete_error,"readonly_rejection":missing_tail_rejected},"invalid_tail_values":invalid_tails})

func _case_15(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor"})
	var locked: CommandResult = x.s.execute(x.world,"set_schedule_lock",{"staff_id":"doctor","shift":0,"locked":true})
	var locked_value: Dictionary = x.world.facts.staff.doctor.schedule[0].duplicate(true)
	var proposal: Dictionary = x.s.suggestion(x.world)
	var lock_ok: bool = locked.accepted
	for change: Dictionary in proposal.changes:
		lock_ok = lock_ok and change.schedule[0]==locked_value
	x.world.facts.display_name = "无关医院名称变更"
	var accepted: CommandResult = x.s.execute(x.world,"apply_schedule",proposal)
	var after: Array = x.world.facts.staff.doctor.schedule.duplicate(true)
	var cash: int = HospitalLedger.balance(x.world)
	x.s.execute(x.world,"apply_schedule",proposal)
	var duplicate_safe: bool = x.world.facts.staff.doctor.schedule==after and HospitalLedger.balance(x.world)==cash
	var stale: Dictionary = x.s.suggestion(x.world)
	x.world.facts.staff.doctor.abilities.diagnosis = 2
	var stale_result: CommandResult = x.s.execute(x.world,"apply_schedule",stale)
	t.check("STAFF-15",lock_ok and accepted.accepted and duplicate_safe and not stale_result.accepted and stale_result.code=="material_change" and x.world.facts.staff.doctor.schedule==after,{"proposal":proposal,"applied":accepted.code,"stale":stale_result.code})

func _case_16(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor","anesthetist":"doctor","nurse":"nurse"})
	_facility(x,"diagnosis","core:FUR02",[43,75])
	var visit: Dictionary = _visit(x)
	var gp_data: Dictionary = {"doctor_fee":12,"facility_fee":8}
	HospitalClinic.Flow.freeze_gp(x.c,x.world,visit,x.world.facts.staff.doctor,x.world.facts.facilities.diagnosis,gp_data)
	var current: Dictionary = x.c._start(x.world,visit,"gp","diagnosis",["doctor"],200,gp_data)
	current.remaining_ticks = 2
	var remaining: int = current.remaining_ticks
	var rest: CommandResult = x.s.execute(x.world,"apply_schedule",{"changes":[{"staff_id":"doctor","schedule":_schedule(["rest","outpatient","outpatient"])}]})
	x.s.boundaries(x.world)
	var safety_ok: bool = rest.accepted and x.world.facts.sessions.has(current.id) and current.remaining_ticks==remaining and x.world.facts.staff.doctor.on_shift and x.world.facts.staff.doctor.block_new_work
	x.world.facts.sim_tick += 1
	x.c.advance(x.world)
	x.world.facts.sim_tick += 1
	x.c.advance(x.world)
	x.s.boundaries(x.world)
	safety_ok = safety_ok and not x.world.facts.sessions.has(current.id) and not x.world.facts.staff.doctor.on_shift
	# A prepared full surgery team remains indivisible while its safe session exists.
	var operation: Dictionary = x.c._start(x.world,visit,"surgery","diagnosis",["doctor","anesthetist","nurse"],100,{"attempt_id":"committed_operation"})
	var team: Array = operation.staff_ids.duplicate()
	for id: String in team:
		x.world.facts.staff[id].schedule = _schedule(["rest","work","work"])
	x.s.boundaries(x.world)
	safety_ok = safety_ok and operation.staff_ids==team and operation.remaining_ticks==100 and x.world.facts.sessions.has(operation.id)
	x.world.facts.sessions.erase(operation.id)
	x.world.facts.ward_stays["transfer"] = {"phase":"transfer","escort_id":"nurse"}
	x.s.boundaries(x.world)
	safety_ok = safety_ok and HospitalClinicalDevelopment.safe_busy(x.world,"nurse") and x.world.facts.staff.nurse.block_new_work
	t.check("STAFF-16",safety_ok,{"team":operation.staff_ids,"current_service_completed":not x.world.facts.sessions.has(current.id),"nurse_blocked":x.world.facts.staff.nurse.block_new_work})

func _case_17(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor"})
	var room: String = _room(x)
	_facility(x,"rest_chair","core:FUR06",[43,75],room)
	_position(x,"doctor",x.space.facility_layout(x.world,"rest_chair").patient_cell)
	x.world.facts.staff.doctor.schedule = _schedule(["rest","outpatient","outpatient"])
	x.world.facts.staff.doctor.active_job_id = "already_committed_safe_work"
	x.s.boundaries(x.world)
	x.world.facts.sim_tick += 1
	x.s.boundaries(x.world)
	var debt: int = x.world.facts.staff.doctor.rest_debt_ticks
	x.world.facts.staff.doctor.erase("active_job_id")
	x.s.execute(x.world,"apply_schedule",{"changes":[{"staff_id":"doctor","schedule":_schedule(["outpatient","rest","outpatient"])}]})
	x.world.facts.staff.doctor.energy = 89.0
	x.w._begin(x.world,"doctor","rest")
	x.w.dispatch(x.world)
	x.world.facts.staff.doctor.energy = 90.0
	_life_ticks(x,1)
	var time_not_energy: bool = x.world.facts.staff.doctor.rest_debt_ticks==debt-1 and x.world.facts.staff.doctor.life_task.phase=="rest"
	x = _restore(x)
	_life_ticks(x,1)
	t.check("STAFF-17",debt==2 and time_not_energy and x.world.facts.staff.doctor.rest_debt_ticks==0 and x.world.facts.staff.doctor.energy>=90.0 and x.world.facts.staff.doctor.life_task.phase=="returning",{"original_debt":debt,"staff":x.world.facts.staff.doctor})

func _case_18(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor"})
	_facility(x,"diagnosis","core:FUR02",[43,75])
	var visit: Dictionary = _visit(x)
	var gp_data: Dictionary = {"doctor_fee":12,"facility_fee":8}
	HospitalClinic.Flow.freeze_gp(x.c,x.world,visit,x.world.facts.staff.doctor,x.world.facts.facilities.diagnosis,gp_data)
	var current: Dictionary = x.c._start(x.world,visit,"gp","diagnosis",["doctor"],200,gp_data)
	current.remaining_ticks = 2
	var requested_tick: int = x.world.sim_tick
	var leave: CommandResult = x.s.execute(x.world,"plan_leave",{"staff_id":"doctor","days":1,"start":"now"})
	x.w.dispatch(x.world)
	var waits_safe: bool = x.world.facts.staff.doctor.life_task.phase=="wait_safe" and x.world.facts.staff.doctor.leave_plan.actual_start_tick==-1
	for _tick: int in 2:
		x.world.facts.sim_tick += 1
		x.c.advance(x.world)
	var left: bool = _reach_life_phase(x,"doctor","offsite")
	var plan: Dictionary = x.world.facts.staff.doctor.leave_plan
	var full_leave_ticks: int = int(plan.get("end_tick",-1))-int(plan.get("actual_start_tick",-1))
	var paid_before: int = x.f.pending_wage_numerator(x.world.facts.staff.doctor,x.world.sim_tick)
	x.world.facts.sim_tick += 1
	x.f.settle(x.world)
	var paid_delta: int = x.f.pending_wage_numerator(x.world.facts.staff.doctor,x.world.sim_tick)-paid_before
	_life_ticks(x,1)
	var energy_after: float = x.world.facts.staff.doctor.energy
	var recalled: CommandResult = x.s.execute(x.world,"cancel_leave",{"staff_id":"doctor"})
	var leave_ok: bool = leave.accepted and waits_safe and left and full_leave_ticks==18000 and plan.actual_start_tick>requested_tick and plan.end_tick==x.world.sim_tick and recalled.accepted and x.world.facts.staff.has("doctor") and energy_after==x.world.facts.staff.doctor.energy and paid_delta==140
	var y: Dictionary = _fixture({"doctor":"doctor"})
	var original_cash: int = HospitalLedger.balance(y.world)
	y.s.execute(y.world,"plan_leave",{"staff_id":"doctor","days":1,"start":"next_day"})
	var cancelled: CommandResult = y.s.execute(y.world,"cancel_leave",{"staff_id":"doctor"})
	leave_ok = leave_ok and cancelled.accepted and y.world.facts.staff.doctor.leave_plan.is_empty() and HospitalLedger.balance(y.world)==original_cash
	t.check("STAFF-18",leave_ok,{"plan_after_recall":plan,"requested_tick":requested_tick,"left":left,"paid_delta":paid_delta})

func _case_19(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor"})
	x.world.facts.staff.doctor.fatigue = 90.0
	x.world.facts.staff.doctor.active_job_id = "safe_current_task"
	x.s.boundaries(x.world)
	var automatic: Dictionary = x.world.facts.staff.doctor.leave_plan
	var long_rest_ok: bool = automatic.get("kind","")=="automatic" and x.world.facts.staff.doctor.block_new_work and x.world.facts.staff.doctor.on_shift
	var cannot_recall: CommandResult = x.s.execute(x.world,"cancel_leave",{"staff_id":"doctor"})
	x.s.execute(x.world,"apply_schedule",{"changes":[{"staff_id":"doctor","schedule":_schedule(["outpatient","outpatient","rest"])}]})
	x.world.facts.staff.doctor.erase("active_job_id")
	x.s.boundaries(x.world)
	long_rest_ok = long_rest_ok and not x.world.facts.staff.doctor.on_shift and not cannot_recall.accepted
	var outside: bool = _reach_life_phase(x,"doctor","offsite")
	if outside:
		# A valid checkpoint immediately before the compulsory fatigue endpoint.
		x.world.facts.staff.doctor.fatigue = 55.008
		x.world.facts.staff.doctor.life_task.offsite_ticks = 4374
		x.world.facts.sim_tick = int(x.world.facts.staff.doctor.leave_plan.actual_start_tick)+4374
		_life_ticks(x,1)
	long_rest_ok = long_rest_ok and outside and x.world.facts.staff.doctor.fatigue<=55.00001 and x.world.facts.staff.doctor.life_task.phase=="returning" and x.world.facts.staff.doctor.abilities.treatment==1 and x.world.facts.staff.doctor.cured_cases==0
	t.check("STAFF-19",long_rest_ok,{"plan":automatic,"staff":x.world.facts.staff.doctor})

func _case_20(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor","nurse":"nurse"})
	for staff: Dictionary in x.world.facts.staff.values():
		staff.energy = 50.0
		staff.stress_milli = 50000
		staff.fatigue = 50.0 if staff.role=="doctor" else 0.0
	for _tick: int in 10:
		x.world.facts.sim_tick += 1
		x.w.advance(x.world,{"doctor":true,"nurse":true})
	var doctor: Dictionary = x.world.facts.staff.doctor
	var nurse: Dictionary = x.world.facts.staff.nurse
	var rates_ok: bool = _near(doctor.energy,49.92) and _near(doctor.fatigue,50.015) and doctor.stress_milli==50010 and _near(nurse.fatigue,0.0)
	var idle_energy: float = doctor.energy
	_life_ticks(x,10)
	rates_ok = rates_ok and _near(doctor.energy,idle_energy) and _near(doctor.fatigue,50.015) and doctor.stress_milli==50010
	var previous: Dictionary = {"doctor":x.world.facts.actors.doctor.location.duplicate(true)}
	_position(x,"doctor",[37,92])
	x.w.advance(x.world,{},previous)
	rates_ok = rates_ok and _near(doctor.energy,idle_energy-0.003) and _near(doctor.fatigue,50.015)
	var room: String = _room(x)
	_facility(x,"chair","core:FUR06",[43,75],room)
	_position(x,"doctor",x.space.facility_layout(x.world,"chair").patient_cell)
	doctor.energy = 35.0
	x.w.dispatch(x.world)
	x.w.dispatch(x.world)
	var rest_energy: float = doctor.energy
	var rest_stress: int = doctor.stress_milli
	var rest_fatigue: float = doctor.fatigue
	_life_ticks(x,10)
	rates_ok = rates_ok and _near(doctor.energy,rest_energy+1.0) and _near(doctor.fatigue,rest_fatigue-0.004) and doctor.stress_milli==rest_stress-15
	t.check("STAFF-20",rates_ok,{"doctor":doctor,"nurse_fatigue":nurse.fatigue})

func _case_21(t) -> void:
	# Legal start boundary: the original work dispatch has finished this tick.
	# Its idle result is an input, never a prediction about a replacement worker.
	var x: Dictionary = _fixture({"first":"doctor","second":"doctor"})
	var shared_room: String = _room(x)
	_facility(x,"first_chair","core:FUR06",[37,73],shared_room)
	_facility(x,"second_chair","core:FUR06",[44,73],shared_room)
	for staff: Dictionary in x.world.facts.staff.values():
		staff.scheduled_kind = "outpatient"
		staff.dispatch_idle = true
		staff.dispatch_idle_tick = x.world.sim_tick
	_position(x,"first",[37,74])
	_position(x,"second",[44,74])
	x.world.facts.staff.first.energy = 40.0
	x.world.facts.staff.second.energy = 42.0
	var input_validation: String = x.world.validate(_content)
	x.w.dispatch(x.world)
	var together: bool = x.world.facts.staff.first.life_task.get("early",false) and x.world.facts.staff.second.life_task.get("early",false)
	var solo: Dictionary = _fixture({"alone":"doctor"})
	var solo_room: String = _room(solo)
	_facility(solo,"chair","core:FUR06",[38,74],solo_room)
	_position(solo,"alone",solo.space.facility_layout(solo.world,"chair").patient_cell)
	var alone: Dictionary = solo.world.facts.staff.alone
	alone.scheduled_kind = "outpatient"
	alone.energy = 40.0
	alone.dispatch_idle = true
	alone.dispatch_idle_tick = solo.world.sim_tick
	input_validation += solo.world.validate(_content)
	solo.w.dispatch(solo.world)
	var no_replacement: bool = alone.life_task.get("early",false) and alone.life_task.phase=="rest"
	var before_energy: float = alone.energy
	# A new request cannot interrupt rest already begun; it later returns normally.
	alone.dispatch_idle = false
	solo.w.dispatch(solo.world)
	_life_ticks(solo,10,true)
	var actual_recovery: bool = alone.energy>before_energy and alone.life_task.phase=="rest"
	var returned: bool = _reach_life_phase(solo,"alone","idle",1600)
	var sleeping: Dictionary = _fixture({"sleeper":"doctor"})
	var sleep_room: String = _room(sleeping,"core:dormitory")
	_facility(sleeping,"bed","core:SE04",[43,75],sleep_room)
	_position(sleeping,"sleeper",[38,75])
	var sleeper: Dictionary = sleeping.world.facts.staff.sleeper
	sleeper.scheduled_kind = "outpatient"
	sleeper.awake_ticks = 9000
	sleeper.energy = 50.0
	sleeper.dispatch_idle = true
	sleeper.dispatch_idle_tick = sleeping.world.sim_tick
	input_validation += sleeping.world.validate(_content)
	sleeping.w.dispatch(sleeping.world)
	var selected_sleep: bool = sleeper.life_task.get("kind","")=="sleep" and sleeper.sleep_remaining_ticks==0
	var reached_sleep: bool = _reach_life_phase(sleeping,"sleeper","sleep")
	var actual_sleep_before: int = sleeper.sleep_remaining_ticks
	_life_ticks(sleeping,10,true)
	var voluntary_sleep: bool = selected_sleep and reached_sleep and sleeper.sleep_remaining_ticks==actual_sleep_before-10
	var guards: Dictionary = {}
	for mode: String in ["not_dispatched","stale_idle","moving"]:
		var y: Dictionary = _fixture({"worker":"doctor"})
		_room(y)
		_position(y,"worker",[38,75])
		var staff: Dictionary = y.world.facts.staff.worker
		staff.energy = 40.0
		staff.dispatch_idle = true
		staff.dispatch_idle_tick = y.world.sim_tick
		if mode=="not_dispatched": staff.dispatch_idle = false
		if mode=="stale_idle": staff.dispatch_idle_tick = y.world.sim_tick-1
		if mode=="moving": y.space.request_move(y.world,"worker",1,[44,80])
		y.w.dispatch(y.world)
		guards[mode] = staff.life_task.phase=="idle"
	t.check("STAFF-21",input_validation.is_empty() and together and no_replacement and actual_recovery and returned and voluntary_sleep and not guards.values().has(false),{"input_validation":input_validation,"sole_idle_worker_actual_early_sleep":voluntary_sleep,"both_idle_can_rest":together,"sole_worker_can_rest":no_replacement,"actual_recovery":actual_recovery,"returned_without_recall":returned,"new_rest_guards":guards})

func _case_22(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor"})
	var room: String = _room(x)
	_facility(x,"ordinary","core:FUR06",[40,70],room)
	# Both chairs must belong to the same local comparison, not distant
	# independent regions that the staff member does not scan from here.
	_facility(x,"vitality","core:FUR52",[44,70],room)
	_position(x,"doctor",[41,73])
	var doctor: Dictionary = x.world.facts.staff.doctor
	doctor.energy = 35.0
	x.w.dispatch(x.world)
	var no_advance_reservation: bool = x.world.facts.staff_life.reservations.is_empty()
	var selected: String = str(doctor.life_task.get("facility_id",""))
	var travel_before: float = doctor.energy
	_life_ticks(x,1)
	var no_early_recovery: bool = _near(doctor.energy,travel_before)
	_life_ticks(x,5,true)
	var travelling_energy: float = doctor.energy
	x = _restore(x)
	doctor = x.world.facts.staff.doctor
	var reached: bool = _reach_life_phase(x,"doctor","rest")
	var reservation_ok: bool = no_advance_reservation and selected=="ordinary" and no_early_recovery and travelling_energy<travel_before and reached and doctor.life_task.facility_id==selected and x.world.facts.staff_life.reservations.size()==1
	var original_recovery: float = doctor.energy
	x.world.facts.facilities.erase("ordinary")
	x.w.dispatch(x.world)
	reservation_ok = reservation_ok and doctor.life_task.phase=="returning" and _near(doctor.energy,original_recovery) and doctor.rest_obligation
	t.check("STAFF-22",reservation_ok,{"chosen":selected,"energy_before":travel_before,"energy_after_walk":travelling_energy,"task":doctor.life_task})

func _case_23(t) -> void:
	var roles: Dictionary = {"doctor":"doctor","nurse":"nurse","cleaner":"cleaner","researcher":"researcher"}
	var x: Dictionary = _fixture(roles)
	var room: String = _room(x)
	for staff: Dictionary in x.world.facts.staff.values():
		staff.awake_ticks = 9000
		staff.on_shift = false
	x.w.dispatch(x.world)
	var no_bed_early: bool = true
	for staff: Dictionary in x.world.facts.staff.values():
		no_bed_early = no_bed_early and staff.life_task.phase=="idle" and staff.sleep_remaining_ticks==0 and x.world.facts.actors[staff.id].location.kind=="floor"
	var occupied: Dictionary = _failed_sleep_trip(true)
	var broken: Dictionary = _failed_sleep_trip(false)
	t.check("STAFF-23",no_bed_early and occupied.ok and broken.ok,{"roles":roles.keys(),"occupied_sofa":occupied,"failed_after_arrival":broken})

func _failed_sleep_trip(occupied: bool) -> Dictionary:
	var walking: Dictionary = _fixture({"seeker":"doctor","sleeper":"doctor"})
	var staff: Dictionary = walking.world.facts.staff.seeker
	var original: Array = walking.world.facts.actors.seeker.location.cell.duplicate()
	var rest_room: String = _room(walking)
	_facility(walking,"sofa","core:FUR06",[43,74],rest_room)
	if occupied:
		_position(walking,"sleeper",walking.space.facility_layout(walking.world,"sofa").patient_cell)
		walking.world.facts.staff.sleeper.awake_ticks = 13500
		if not _reach_life_phase(walking,"sleeper","sleep"): return {"ok":false,"error":"sofa sleeper failed to arrive"}
	staff.awake_ticks = 9000
	staff.dispatch_idle = true
	staff.dispatch_idle_tick = walking.world.sim_tick
	walking.w.dispatch(walking.world)
	var arrived: bool = false
	var returning: bool = false
	for tick: int in 1000:
		_life_ticks(walking,1,true)
		var task: Dictionary = staff.life_task
		if not arrived and task.has("area") and walking.space.public_areas.contains(walking.world,task.area,"seeker"):
			arrived = true
			if not occupied:
				walking.world.facts.facilities.sofa.failed = true
				walking.world.fact_record_changed("facility_availability","sofa")
		walking.w.dispatch(walking.world)
		returning = returning or staff.life_task.phase=="returning"
		if staff.life_task.phase=="idle": break
	var came_back: bool = arrived and returning and walking.space.at(walking.world,"seeker",1,original) and staff.sleep_remaining_ticks==0
	return {"ok":came_back,"arrived_before_failure":arrived,"returned_after_failure":came_back}

func _case_24(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor"})
	_position(x,"doctor",[38,75])
	var doctor: Dictionary = x.world.facts.staff.doctor
	doctor.awake_ticks = 13500
	var old_energy: float = doctor.energy
	var unchanged: bool = true
	# A failed search neither teleports the worker nor advances sleep recovery.
	# Observe beyond the superseded 45-second automatic-departure deadline.
	for tick: int in 451:
		x.s.boundaries(x.world)
		x.w.boundaries(x.world)
		if tick>0:
			unchanged = unchanged and doctor.on_shift and x.c._can_start(x.world,doctor) and doctor.sleep_remaining_ticks==0
		x.w.dispatch(x.world)
		_life_ticks(x,1,true)
		unchanged = unchanged and doctor.life_task.phase=="idle" and x.world.facts.actors.doctor.location.kind=="floor" and not x.world.facts.moves.has("doctor") and doctor.awake_ticks==13501+tick and _near(doctor.energy,old_energy)
	var room: String = _room(x,"core:dormitory")
	_facility(x,"own_bed","core:SE04",[43,75],room)
	x.world.touch()
	var slept: bool = _reach_life_phase(x,"doctor","sleep")
	var lab: Dictionary = _fixture({"researcher":"researcher"})
	lab.world.facts.staff.researcher.awake_ticks = 13500
	lab.s.boundaries(lab.world)
	lab.w.boundaries(lab.world)
	lab.w.dispatch(lab.world)
	var research: HospitalResearch = HospitalResearch.new(_content,lab.space)
	var can_research: bool = research._worker_ready(lab.world,"researcher") and research._worker_ready(lab.world,"researcher","",true)
	var sleeping: Dictionary = _sleep_fixture("researcher")
	var sleep_research: HospitalResearch = HospitalResearch.new(_content,sleeping.space)
	sleeping.s.boundaries(sleeping.world)
	var cannot_research: bool = sleeping.world.facts.staff.sleeper.life_task.phase=="sleep" and not sleep_research._worker_ready(sleeping.world,"sleeper") and not sleep_research._worker_ready(sleeping.world,"sleeper","",true)
	t.check("STAFF-24",unchanged and slept and doctor.life_task.get("facility_id","")=="own_bed" and doctor.sleep_remaining_ticks==4500 and can_research and cannot_research,{"no_false_sleep_or_departure":unchanged,"legal_bed_retried":slept,"researcher_can_work":can_research,"sleeping_researcher_excluded":cannot_research,"task":doctor.life_task})

func _case_25(t) -> void:
	var x: Dictionary = _sleep_fixture("doctor")
	var doctor: Dictionary = x.world.facts.staff.sleeper
	var was_sleeping: bool = doctor.life_task.phase=="sleep"
	var studying: Dictionary = doctor.duplicate(true)
	studying.scheduled_kind = "training"
	studying.on_shift = true
	was_sleeping = was_sleeping and not x.d._training_window(x.world,studying)
	_life_ticks(x,250)
	var energy_slept: float = doctor.energy
	var interrupted: CommandResult = x.w.execute(x.world,"interrupt_staff_rest",{"staff_id":"sleeper","reason":"remodel"})
	x.world.facts.facilities.bed.failed = true
	x.world.fact_record_changed("facility_availability","bed")
	_life_ticks(x,200,true)
	var remaining_sleep: int = doctor.sleep_remaining_ticks
	x = _restore(x)
	var restored_sleep: int = x.world.facts.staff.sleeper.sleep_remaining_ticks
	var left_bed: bool = _reach_life_phase(x,"sleeper","idle")
	x.s.boundaries(x.world)
	x.w.boundaries(x.world)
	x.w.dispatch(x.world)
	var can_work: bool = left_bed and x.world.facts.staff.sleeper.life_task.phase=="idle" and x.world.facts.staff.sleeper.on_shift and x.c._can_start(x.world,x.world.facts.staff.sleeper)
	var student: Dictionary = x.world.facts.staff.sleeper.duplicate(true)
	student.scheduled_kind = "training"
	can_work = can_work and x.d._training_window(x.world,student)
	x.world.facts.facilities.bed.failed = false
	x.world.fact_record_changed("facility_availability","bed")
	var resumed: bool = _reach_life_phase(x,"sleeper","sleep")
	doctor = x.world.facts.staff.sleeper
	t.check("STAFF-25",was_sleeping and interrupted.accepted and remaining_sleep==4250 and restored_sleep==4250 and can_work and resumed and doctor.sleep_remaining_ticks==4250 and doctor.energy<=energy_slept+0.00001 and x.world.facts.staff_life.reservations.size()==1 and x.w.validate(x.world).is_empty(),{"remaining_after_move":remaining_sleep,"remaining_after_resume":doctor.sleep_remaining_ticks,"can_work_while_bed_failed":can_work,"resumed":resumed})

func _case_26(t) -> void:
	var x: Dictionary
	var sleep_ok: bool = true
	var sleep_details: Dictionary = {}
	for role: String in ["doctor","nurse","cleaner","researcher"]:
		x = _sleep_fixture(role)
		var sleeper: Dictionary = x.world.facts.staff.sleeper
		var entered: bool = sleeper.life_task.phase=="sleep"
		_life_ticks(x,10)
		var one_second: bool = _near(sleeper.energy,51.25) and sleeper.stress_milli==49950 and (role!="doctor" or _near(sleeper.fatigue,9.92))
		_life_ticks(x,4489)
		var not_early: bool = sleeper.sleep_remaining_ticks==1 and sleeper.life_task.phase=="sleep" and sleeper.energy==100.0
		_life_ticks(x,1)
		var completed: bool = sleeper.sleep_remaining_ticks==0 and sleeper.awake_ticks==0 and sleeper.life_task.phase=="returning"
		sleep_ok = sleep_ok and entered and one_second and not_early and completed
		sleep_details[role] = {"entered":entered,"rates":one_second,"last_tick":not_early,"completed":completed}
	var y: Dictionary = _fixture({"doctor":"doctor"})
	y.s.execute(y.world,"plan_leave",{"staff_id":"doctor","days":1,"start":"now"})
	var real_offsite: bool = _reach_life_phase(y,"doctor","offsite")
	var offsite: Dictionary = y.world.facts.staff.doctor
	if real_offsite:
		offsite.life_task.offsite_ticks = 4499
		y.world.facts.sim_tick = int(offsite.leave_plan.actual_start_tick)+4499
		offsite.awake_ticks = 7000
		offsite.energy = 20.0
		offsite.fatigue = 20.0
		offsite.stress_milli = 20000
		_life_ticks(y,1)
		sleep_ok = sleep_ok and offsite.awake_ticks==0 and offsite.sleep_remaining_ticks==0 and _near(offsite.energy,20.1) and _near(offsite.fatigue,19.992) and offsite.stress_milli==19990
		_life_ticks(y,1)
		sleep_ok = sleep_ok and offsite.awake_ticks==0
	t.check("STAFF-26",sleep_ok and real_offsite,{"roles":sleep_details,"offsite_credit":real_offsite})

func _case_27(t) -> void:
	var x: Dictionary = _fixture({"doctor":"doctor","partner":"nurse"})
	var room: String = _room(x)
	_facility(x,"game","core:RC03",[43,75],room)
	_position(x,"doctor",[43,83])
	_position(x,"partner",[48,83])
	for staff: Dictionary in x.world.facts.staff.values():
		staff.energy = 60.0
		staff.fatigue = 10.0 if staff.role=="doctor" else 0.0
		staff.stress_milli = 50000
		staff.on_shift = false
	var cash_before: int = HospitalLedger.balance(x.world)
	var recreation: CommandResult = x.w.execute(x.world,"staff_recreation",{"staff_ids":["doctor","partner"],"facility_id":"game"})
	var doctor: Dictionary = x.world.facts.staff.doctor
	var partner: Dictionary = x.world.facts.staff.partner
	var count_before_start: bool = doctor.recreation_count==0 and partner.recreation_count==0 and doctor.recreation_cooldown_tick==0 and partner.recreation_cooldown_tick==0
	var arrived: bool = _reach_life_phase(x,"doctor","recreation")
	var start_tick: int = x.world.sim_tick
	var started: bool = arrived and start_tick>0 and partner.life_task.phase=="recreation"
	for staff: Dictionary in [doctor,partner]:
		started = started and staff.recreation_count==1 and staff.last_recreation_tick==start_tick and staff.recreation_cooldown_tick==start_tick+1200
	var start_energy: float = doctor.energy
	var start_stress: int = doctor.stress_milli
	var start_fatigue: float = doctor.fatigue
	_life_ticks(x,300)
	var recreation_ok: bool = recreation.accepted and count_before_start and started and _near(doctor.energy,start_energy+12.0) and doctor.stress_milli==start_stress-4500 and _near(doctor.fatigue,start_fatigue-0.3) and x.world.facts.staff_life.reservations.get("game",{}).get("remaining_ticks",-1)==0 and HospitalLedger.balance(x.world)==cash_before
	var y: Dictionary = _fixture({"idle":"cleaner"})
	var idle: Dictionary = y.world.facts.staff.idle
	idle.energy = 60.0
	idle.stress_milli = 50000
	idle.dispatch_idle = true
	idle.dispatch_idle_tick = y.world.sim_tick
	idle.recreation_cooldown_tick = 1200
	y.world.facts.sim_tick = 1199
	idle.dispatch_idle_tick = 1199
	var cooling: bool = not y.w._can_recreate(y.world,"idle")
	y.world.facts.sim_tick = 1200
	idle.dispatch_idle_tick = 1200
	var cooled: bool = y.w._can_recreate(y.world,"idle")
	idle.recreation_count = 3
	var capped: bool = not y.w._can_recreate(y.world,"idle")
	t.check("STAFF-27",recreation_ok and cooling and cooled and capped,{"started":started,"start_tick":start_tick,"count_before_start":count_before_start,"doctor_phase":doctor.life_task.phase,"partner_phase":partner.life_task.phase,"energy":doctor.energy,"stress":doctor.stress_milli,"fatigue":doctor.fatigue,"cooldown_gate":cooling,"daily_cap":capped})

func _case_28(t) -> void:
	var x: Dictionary = _fixture({"idle":"cleaner","doctor":"doctor","nurse":"nurse"})
	for staff: Dictionary in x.world.facts.staff.values():
		staff.energy = 60.0
		staff.stress_milli = 50000
		staff.dispatch_idle = true
		staff.dispatch_idle_tick = x.world.sim_tick
	var gates: bool = x.w._can_recreate(x.world,"idle") and not x.w._can_recreate(x.world,"doctor")
	x.world.facts.ward_stays["actual_coverage"] = {"nurse_id":"nurse","phase":"recovery"}
	gates = gates and not x.w._can_recreate(x.world,"nurse")
	var idle: Dictionary = x.world.facts.staff.idle
	idle.rest_debt_ticks = 1
	gates = gates and not x.w._can_recreate(x.world,"idle")
	idle.rest_debt_ticks = 0
	idle.energy = 35.0
	gates = gates and not x.w._can_recreate(x.world,"idle")
	idle.energy = 60.0
	idle.awake_ticks = 13500
	gates = gates and not x.w._can_recreate(x.world,"idle")
	idle.awake_ticks = 0
	var no_slot: CommandResult = x.w.execute(x.world,"staff_recreation",{"staff_id":"idle"})
	gates = gates and not no_slot.accepted and no_slot.code=="no_recreation_slot" and idle.life_task.phase=="idle" and not idle.rest_obligation and idle.energy==60.0
	t.check("STAFF-28",gates,{"no_slot":no_slot.code,"idle_task":idle.life_task,"rest_obligation":idle.rest_obligation})

func _case_29(t) -> void:
	var x: Dictionary = _fixture()
	HospitalFactory._add_room(x.world,{"id":"staff_corner","type":"core:rest","anchor":[54,82],"size":[5,5],"door":{"definition_id":"core:DR01","offset":2}},_content)
	HospitalFactory._add_room(x.world,{"id":"activity_corner","type":"core:rest","anchor":[54,70],"size":[5,5],"door":{"definition_id":"core:DR01","offset":2}},_content)
	x.world.facts.rooms.activity_corner.kind = "activity"
	_facility(x,"public_free","core:FUR06",[42,75])
	_facility(x,"public_occupied","core:FUR06",[46,75])
	_facility(x,"staff_seat","core:FUR06",[55,83],"staff_corner")
	_facility(x,"activity_seat","core:FUR06",[55,71],"activity_corner")
	var visit: Dictionary = _visit(x)
	var visitor_cell: Array = x.space.facility_layout(x.world,"public_occupied").patient_cell
	x.world.facts.actors.visitor = {"id":"visitor","name":"陪诊者","species_id":"core:S49","location":{"kind":"floor","floor_id":1,"cell":visitor_cell,"height_m":0.0},"facing":0.0,"posture":"seated","support_facility_id":"public_occupied"}
	var choices: Array = x.l.seat_candidates(x.world,visit.id)
	var legal_only: bool = choices.size()==1 and choices[0].facility_id=="public_free"
	var chosen: CommandResult = x.l.execute(x.world,"waiting_select_seat",{"visit_id":visit.id,"facility_id":"public_free"})
	var forbidden: CommandResult = x.l.execute(x.world,"waiting_select_seat",{"visit_id":visit.id,"facility_id":"staff_seat"})
	t.check("STAFF-29",legal_only and chosen.accepted and not forbidden.accepted and x.world.facts.waiting_life.seats.size()==1 and x.world.facts.waiting_life.seats[visit.id].manual_facility_id=="public_free" and x.world.facts.actors.visitor.support_facility_id=="public_occupied",{"candidates":choices,"chosen":chosen.code,"forbidden":forbidden.code})

func _case_30(t) -> void:
	var x: Dictionary = _fixture()
	x.world.facts.floors.overrides["1"].plots.append([2,2])
	var visit: Dictionary = _visit(x,"choice",[32,70],"core:PP02")
	for item: Array in [["A",36],["B",48],["C",80],["D",94]]:
		_facility(x,item[0],"core:FUR06",[item[1],69])
		x.world.facts.facilities[item[0]].patient_cell = [item[1],70]
	# Four real nearby bodies make A crowded. None overlaps a seat's body,
	# operation area or the direct horizontal route to the candidate seats.
	for index: int in 4:
		var cell: Array = [[35,71],[36,72],[37,71],[36,73]][index]
		var id: String = "nearby_%d" % index
		x.world.facts.actors[id] = {"id":id,"name":"候诊者","species_id":"core:S49","location":{"kind":"floor","floor_id":1,"cell":cell,"height_m":0.0},"facing":0.0,"posture":"standing"}
	var observations: SeatObservations = SeatObservations.new()
	observations.cells = {"36:70":{"value":80.0,"noise":1.0,"clean":false,"water":false},
		"48:70":{"value":78.0,"noise":0.0,"clean":false,"water":false},
		"80:70":{"value":79.0,"noise":0.0,"clean":false,"water":false},
		"94:70":{"value":79.0,"noise":0.0,"clean":false,"water":false}}
	x.l.environment = observations
	var random_before: Dictionary = x.world.facts.rng.duplicate(true)
	var impatient: Array = x.l.seat_candidates(x.world,visit.id)
	visit.personality_id = "core:PP04"
	var shy: Array = x.l.seat_candidates(x.world,visit.id)
	var chosen_shy_again: Array = x.l.seat_candidates(x.world,visit.id)
	var bounded: bool = not impatient.is_empty() and not shy.is_empty() and impatient[0].facility_id=="A" and shy[0].facility_id=="B" and shy==chosen_shy_again
	for candidate: Dictionary in shy:
		bounded = bounded and candidate.facility_id in ["A","B","C","D"]
	bounded = bounded and shy.size()==4 and impatient.size()==4
	observations.cells["80:70"].value = 99.0
	observations.cells["94:70"].value = 99.0
	var environment_band: Array = x.l.seat_candidates(x.world,visit.id)
	bounded = bounded and environment_band.size()==2
	for candidate: Dictionary in environment_band:
		bounded = bounded and candidate.facility_id in ["C","D"]
	var manual: CommandResult = x.l.execute(x.world,"waiting_select_seat",{"visit_id":visit.id,"facility_id":"D"})
	t.check("STAFF-30",bounded and manual.accepted and x.world.facts.rng==random_before and x.world.facts.waiting_life.seats[visit.id].manual_facility_id=="D",{"impatient":impatient,"shy":shy,"manual":manual.code})

func _case_31(t) -> void:
	var x: Dictionary = _fixture()
	_facility(x,"calm","core:FUR49",[42,75])
	_facility(x,"calm_again","core:FUR49",[47,75])
	var visit: Dictionary = _visit(x)
	var original_ticket: String = visit.ticket_id
	var waited: int = x.world.facts.tickets[original_ticket].waited_ticks
	var original_service_tick: int = visit.last_service_tick
	var seated: bool = _seat_checkpoint(x,visit,"calm")
	for _tick: int in 199:
		x.world.facts.sim_tick += 1
		x.l.advance(x.world)
	var no_early_calm: bool = visit.anger==50.0 and not visit.get("chair_calm_claimed",false)
	x.l.execute(x.world,"waiting_release_seat",{"visit_id":visit.id})
	x.space.release_adaptations(x.world)
	seated = _seat_checkpoint(x,visit,"calm") and seated
	for _tick: int in 200:
		x.world.facts.sim_tick += 1
		x.l.advance(x.world)
	var once: bool = visit.anger==47.0 and visit.get("chair_calm_claimed",false)
	x.l.execute(x.world,"waiting_release_seat",{"visit_id":visit.id})
	x.space.release_adaptations(x.world)
	seated = _seat_checkpoint(x,visit,"calm_again") and seated
	x = _restore(x)
	for _tick: int in 200:
		x.world.facts.sim_tick += 1
		x.l.advance(x.world)
	visit = x.world.facts.visits.visit
	var calm_ok: bool = seated and no_early_calm and once and visit.anger==47.0 and visit.ticket_id==original_ticket and x.world.facts.tickets[original_ticket].waited_ticks==waited and x.world.facts.staff.is_empty()
	# A chair's small mood relief is not a completed clinical service.
	calm_ok = calm_ok and visit.last_service_tick==original_service_tick
	t.check("STAFF-31",calm_ok,{"anger":visit.anger,"claimed":visit.get("chair_calm_claimed",false),"last_service_tick":visit.last_service_tick,"original_service_tick":original_service_tick})

func _case_32(t) -> void:
	var x: Dictionary
	var visit: Dictionary
	var observations: SeatObservations
	var seated: bool
	var noise_results: Dictionary = {}
	var raw_observations: Dictionary = {}
	for chair_type: String in ["core:FUR06","core:FUR50"]:
		x = _fixture()
		_facility(x,"seat",chair_type,[42,75])
		visit = _visit(x)
		seated = _seat_checkpoint(x,visit,"seat")
		observations = SeatObservations.new()
		observations.fallback = {"value":50.0,"noise":10.0,"clean":true,"water":false,"status":"current"}
		x.l.environment = observations
		x.p.environment = observations
		x.world.facts.sim_tick = 10000
		x.world.facts.tickets[visit.ticket_id].waited_ticks = 0
		var before: float = float(visit.anger)
		x.p.sample(x.world)
		noise_results[chair_type] = {"seated":seated,"anger_change":float(visit.anger)-before,"multiplier":x.l.noise_multiplier(x.world,visit.id)}
		raw_observations[chair_type] = observations.sample_at(x.world,1,[42,76])
	var ordinary: Dictionary = noise_results["core:FUR06"]
	var shield: Dictionary = noise_results["core:FUR50"]
	var expected: float = 0.4*float(_content.definition("patient_personalities",visit.personality_id).anger_growth_multiplier)
	var noise_ok: bool = ordinary.seated and shield.seated and _near(float(ordinary.anger_change),expected) and _near(float(shield.anger_change),expected*0.5) and raw_observations["core:FUR06"]==raw_observations["core:FUR50"]
	x.l.execute(x.world,"waiting_release_seat",{"visit_id":visit.id})
	noise_ok = noise_ok and _near(x.l.noise_multiplier(x.world,visit.id),1.0)
	t.check("STAFF-32",noise_ok,{"ordinary":noise_results["core:FUR06"],"shield":noise_results["core:FUR50"],"environment":raw_observations})

func _case_33(t) -> void:
	var x: Dictionary
	var chair_results: Dictionary = {}
	for chair_type: String in ["core:FUR06","core:FUR51","core:FUR52"]:
		x = _fixture({"doctor":"doctor"})
		var room: String = _room(x)
		_facility(x,"seat",chair_type,[43,75],room)
		_position(x,"doctor",x.space.facility_layout(x.world,"seat").patient_cell)
		var doctor: Dictionary = x.world.facts.staff.doctor
		doctor.energy = 35.0
		doctor.stress_milli = 50000
		x.w.dispatch(x.world)
		x.w.dispatch(x.world)
		_life_ticks(x,10)
		chair_results[chair_type] = {"energy":doctor.energy,"stress":doctor.stress_milli,"awake":doctor.awake_ticks,"phase":doctor.life_task.phase}
	var chair_ok: bool = _near(chair_results["core:FUR06"].energy,36.0) and chair_results["core:FUR06"].stress==49985 and _near(chair_results["core:FUR51"].energy,36.0) and chair_results["core:FUR51"].stress==49960 and _near(chair_results["core:FUR52"].energy,36.2) and chair_results["core:FUR52"].stress==49985
	for result: Dictionary in chair_results.values():
		chair_ok = chair_ok and result.awake==10 and result.phase=="rest"
	t.check("STAFF-33",chair_ok,chair_results)

func _waiting_toilet(x: Dictionary) -> String:
	var room: String = _room(x,"core:toilet")
	_facility(x,"toilet","core:FUR07",[43,75],room)
	x.world.touch()
	return room

func _case_34(t) -> void:
	var x: Dictionary = _fixture()
	_waiting_toilet(x)
	var visit: Dictionary = _visit(x,"visit",[44,91])
	var original_ticket: String = visit.ticket_id
	AmenityInput.set_draws(x.world.facts,_content,["toilet"])
	var random_before: Dictionary = x.world.facts.rng.amenity.duplicate()
	x.world.facts.sim_tick = 49
	x.l.dispatch(x.world)
	var between_checks: bool = x.world.facts.waiting_life.needs.is_empty() and x.world.facts.rng.amenity==random_before
	x.world.facts.sim_tick = 50
	var ticket: Dictionary = x.world.facts.tickets[original_ticket]
	ticket.service_assigned = true
	ticket.called_tick = x.world.sim_tick
	x.l.dispatch(x.world)
	var clinical_first: bool = x.world.facts.waiting_life.needs.is_empty() and x.world.facts.rng.amenity==random_before
	ticket.service_assigned = false
	ticket.called_tick = -1
	x.l.dispatch(x.world)
	var need: Dictionary = x.world.facts.waiting_life.needs.get(visit.id,{})
	var random_patience: Dictionary = x.world.facts.rng.patience.duplicate(true)
	var original_wait: int = int(ticket.waited_ticks)
	for _tick: int in 10:
		x.world.facts.sim_tick += 1
		x.a.advance_wait(x.world)
		x.a.needs(x.world)
	var temporary: bool = not need.is_empty() and need.purpose=="toilet" and need.started_tick==50 and ticket.pause_reasons.has("need_service") and visit.ticket_id==original_ticket and ticket.waited_ticks==original_wait and x.world.facts.rng.patience==random_patience and not x.l.call_patient(x.world,visit.id)
	var missed: Dictionary = _fixture()
	_visit(missed,"long_wait",[44,91])
	missed.world.facts.sim_tick = 1800
	AmenityInput.set_draws(missed.world.facts,_content,[""])
	var miss_input: Dictionary = missed.world.facts.rng.amenity.duplicate()
	missed.l.dispatch(missed.world)
	var no_need: bool = missed.world.facts.waiting_life.needs.is_empty() and missed.world.facts.rng.amenity!=miss_input
	t.check("STAFF-34",between_checks and clinical_first and temporary and no_need,{"between_checks":between_checks,"clinical_first":clinical_first,"miss_after_180_seconds":no_need,"need":need,"ticket":ticket,"move":x.world.facts.moves.get(visit.actor_id,{})})

func _case_35(t) -> void:
	var x: Dictionary = _fixture()
	var visit: Dictionary = _visit(x,"no_toilet",[43,91])
	x.world.facts.sim_tick = 1800
	x.l._begin_need(x.world,visit,"toilet")
	var absent: Dictionary = x.world.facts.waiting_life.needs.get(visit.id,{})
	var no_facility_no_fake_service: bool = absent.get("phase","") in ["","returning"] and visit.anger==50.0 and x.world.facts.adaptations.is_empty()
	var y: Dictionary = _fixture()
	_waiting_toilet(y)
	var actual: Dictionary = _visit(y,"actual",[44,91])
	y.world.facts.sim_tick = 1800
	y.l._begin_need(y.world,actual,"toilet")
	for _tick: int in 300:
		if y.world.facts.waiting_life.needs.get(actual.id,{}).get("phase","")=="using":
			break
		y.world.facts.sim_tick += 1
		y.space.advance(y.world)
		y.l.dispatch(y.world)
	var use: Dictionary = y.world.facts.waiting_life.needs.get(actual.id,{})
	var facility_started: bool = use.get("phase","")=="using" and use.get("remaining_ticks",-1)==80 and not y.l.call_patient(y.world,actual.id)
	var quote_kept: bool = y.world.facts.adaptations.has("toilet")
	for _tick: int in 79:
		y.world.facts.sim_tick += 1
		y.l.advance(y.world)
	var use_safe: bool = use.get("phase","")=="using" and use.get("remaining_ticks",-1)==1 and y.world.facts.adaptations.has("toilet")
	y.world.facts.sim_tick += 1
	y.l.advance(y.world)
	var facility_done: bool = actual.anger==50.0 and use.get("phase","")=="returning" and use.remaining_ticks==0
	# An actual registered toilet search at its deadline still owes the
	# portable fallback, unlike a failed search with no candidate at all.
	var z: Dictionary = _fixture()
	_waiting_toilet(z)
	var timeout_visit: Dictionary = _visit(z,"timeout",[42,91])
	z.world.facts.sim_tick = 1800
	z.l._begin_need(z.world,timeout_visit,"toilet")
	var timeout_need: Dictionary = z.world.facts.waiting_life.needs.get(timeout_visit.id,{})
	var found_toilet: bool = timeout_need.get("toilet_room_id","")=="support_room" and timeout_need.get("phase","")!="using"
	var ticket: Dictionary = z.world.facts.tickets[timeout_visit.ticket_id]
	ticket.pause_reasons.event = "independent_event"
	z.world.facts.sim_tick = 2250
	z.l.dispatch(z.world)
	var timeout: bool = timeout_need.get("phase","")=="fallback" and timeout_need.get("remaining_ticks",-1)==80 and timeout_need.get("facility_id","missing")==""
	for _tick: int in 79:
		z.world.facts.sim_tick += 1
		z.l.advance(z.world)
	var safe_until_eight: bool = timeout_need.get("phase","")=="fallback" and timeout_need.get("remaining_ticks",0)==1 and timeout_visit.anger==50.0
	z.world.facts.sim_tick += 1
	z.l.advance(z.world)
	z.l.advance(z.world)
	var once_fallback: bool = timeout_visit.anger==55.0 and timeout_need.get("phase","")=="returning" and ticket.pause_reasons.get("event","")=="independent_event"
	t.check("STAFF-35",no_facility_no_fake_service and facility_started and quote_kept and use_safe and facility_done and found_toilet and timeout and safe_until_eight and once_fallback,{"no_facility":no_facility_no_fake_service,"actual_started":facility_started,"actual_safe":use_safe,"actual_finished":facility_done,"original_search":found_toilet,"deadline_fallback":timeout,"no_early_credit":safe_until_eight,"fallback_once":once_fallback,"actual":use,"deadline":timeout_need})

func _case_36(t) -> void:
	var x: Dictionary = _fixture()
	x.world.facts.sim_tick = 123
	var doctor_filter: Dictionary = {"role":"doctor","title_id":"core:DT01","primary_track":"treatment"}
	var card: Dictionary = x.r.standard_preview(x.world,doctor_filter)
	var again: Dictionary = x.r.standard_preview(x.world,doctor_filter)
	var rng: Dictionary = x.world.facts.rng.recruitment.duplicate(true)
	var cash: int = HospitalLedger.balance(x.world)
	x = _restore(x)
	var restored: Dictionary = x.r.standard_preview(x.world,doctor_filter)
	var payload: Dictionary = _hire_payload(card,doctor_filter)
	var hired: CommandResult = x.r.execute(x.world,"recruitment_hire",payload)
	var duplicate: CommandResult = x.r.execute(x.world,"recruitment_hire",payload)
	var next_card: Dictionary = x.r.standard_preview(x.world,doctor_filter)
	var doctor_id: String = "staff_"+str(card.get("id",""))
	var staff: Dictionary = x.world.facts.staff.get(doctor_id,{})
	x.d.ensure(x.world)
	var standard_ok: bool = card.ok and card==again and card==restored and x.world.facts.rng.recruitment==rng and card.hire==280 and card.wage_day==140 and hired.accepted and not duplicate.accepted and x.world.facts.staff.size()==1 and HospitalLedger.balance(x.world)==cash-280 and next_card.ordinal==card.ordinal+1 and next_card.id!=card.id
	standard_ok = standard_ok and not staff.is_empty() and staff.abilities==card.abilities and staff.practice=={"diagnosis":0,"treatment":0,"care":0,"surgery":0} and staff.cured_cases==0 and staff.completed_courses.is_empty()
	var nurse_card: Dictionary = x.r.standard_preview(x.world,{"role":"nurse"})
	standard_ok = standard_ok and nurse_card.ok and nurse_card.hire==200 and nurse_card.wage_day==100 and nurse_card.abilities.diagnosis==1 and nurse_card.abilities.care==1 and nurse_card.abilities.surgery==0
	t.check("STAFF-36",standard_ok,{"card":card,"hired":hired.code,"duplicate":duplicate.code,"next_id":next_card.get("id",""),"cash":HospitalLedger.balance(x.world)})

func _case_37(t) -> void:
	var doctor_filter: Dictionary = {"role":"doctor","title_id":"core:DT01","primary_track":"treatment"}
	var x: Dictionary = _fixture()
	x.world.facts.sim_tick = 321
	var card: Dictionary = x.r.standard_preview(x.world,doctor_filter)
	var payload: Dictionary = _hire_payload(card,doctor_filter)
	_cash(x,279)
	var no_cash: CommandResult = x.r.execute(x.world,"recruitment_hire",payload)
	var fail_atomic: bool = not no_cash.accepted and x.world.facts.staff.is_empty() and x.world.facts.actors.is_empty() and HospitalLedger.balance(x.world)==279 and x.world.facts.recruitment.standard_ordinals.is_empty()
	_cash(x,1000)
	for cx: int in range(47,50):
		for cy: int in range(93,96):
			x.world.facts.floors.overrides["1"].blocked.append([cx,cy])
	x.world.touch()
	var no_entry: CommandResult = x.r.execute(x.world,"recruitment_hire",payload)
	fail_atomic = fail_atomic and not no_entry.accepted and no_entry.code=="entry_blocked" and x.world.facts.staff.is_empty() and HospitalLedger.balance(x.world)==1000 and x.world.facts.recruitment.standard_ordinals.is_empty()
	x.world.facts.floors.overrides["1"].blocked.clear()
	x.world.touch()
	# The workplace can be absent; a legal entrance permits paid employment.
	var hired: CommandResult = x.r.execute(x.world,"recruitment_hire",payload)
	var doctor_id: String = "staff_"+str(card.get("id",""))
	var staff: Dictionary = x.world.facts.staff.get(doctor_id,{})
	x.f.ensure(x.world)
	x.f.settle(x.world)
	var first_wage: int = int(staff.get("wage_remainder",0))
	x.f.settle(x.world)
	var location: Dictionary = x.world.facts.actors.get(doctor_id,{}).get("location",{})
	var hired_at_entrance: bool = hired.accepted and staff.get("hired_tick",-1)==321 and staff.get("wage_settled_tick",-1)==320 and first_wage==0 and staff.wage_remainder==first_wage and x.f.pending_wage_numerator(staff,320)==0 and location.get("kind","")=="floor" and location.get("floor_id",-1)==1 and x.world.facts.facilities.is_empty() and HospitalLedger.balance(x.world)==720
	t.check("STAFF-37",fail_atomic and hired_at_entrance,{"funds_rejection":no_cash.code,"entry_rejection":no_entry.code,"hired":hired.code,"staff":staff,"location":location})

func _case_38(t) -> void:
	var x: Dictionary = _fixture()
	var filter: Dictionary = {"role":"nurse","species_id":"core:S49","ability":"care","min_ability":1}
	var cash: int = HospitalLedger.balance(x.world)
	var before_invalid: Dictionary = x.world.freeze()
	var invalid_atomic: bool = true
	for unusable: Dictionary in [{"min_ability":1.5},{"biography_id":"unknown"},{"social_personality_id":"unknown"}]:
		var rejected: CommandResult = x.r.execute(x.world,"recruitment_search",{"filter":unusable})
		invalid_atomic = invalid_atomic and not rejected.accepted and rejected.code=="invalid_filter" and x.world.freeze()==before_invalid
	var search: CommandResult = x.r.execute(x.world,"recruitment_search",{"filter":filter})
	var frozen: Dictionary = x.world.facts.recruitment.active_search.duplicate(true)
	var second_search: CommandResult = x.r.execute(x.world,"recruitment_search",{"filter":filter})
	var search_ok: bool = invalid_atomic and search.accepted and not second_search.accepted and frozen.get("candidates",[]).size()==3 and frozen.get("remaining_ticks",-1)==1200 and HospitalLedger.balance(x.world)==cash-100
	var rng: Dictionary = x.world.facts.rng.recruitment.duplicate(true)
	x = _restore(x)
	search_ok = search_ok and x.world.facts.recruitment.active_search==frozen and x.world.facts.rng.recruitment==rng
	for _tick: int in 1199:
		x.world.facts.sim_tick += 1
		x.r.advance(x.world)
	search_ok = search_ok and x.world.facts.recruitment.candidates.is_empty() and x.world.facts.recruitment.active_search.remaining_ticks==1
	x.world.facts.sim_tick += 1
	x.r.advance(x.world)
	var published_ids: Dictionary = {}
	for candidate: Dictionary in x.world.facts.recruitment.candidates.values():
		published_ids[candidate.id] = true
		search_ok = search_ok and candidate.role=="nurse" and candidate.species_id=="core:S49" and candidate.abilities.care>=1 and candidate.abilities.surgery==0
	search_ok = search_ok and published_ids.size()==3 and x.world.facts.recruitment.active_search.is_empty()
	var new_search: CommandResult = x.r.execute(x.world,"recruitment_search",{"filter":filter})
	var cancel: CommandResult = x.r.execute(x.world,"recruitment_cancel_search",{})
	search_ok = search_ok and new_search.accepted and cancel.accepted and x.world.facts.recruitment.active_search.is_empty() and x.world.facts.recruitment.candidates.size()==3 and HospitalLedger.balance(x.world)==cash-200
	x.r.execute(x.world,"recruitment_search",{"filter":filter})
	for _tick: int in 1200:
		x.world.facts.sim_tick += 1
		x.r.advance(x.world)
	var before_rejected: int = HospitalLedger.balance(x.world)
	var full: CommandResult = x.r.execute(x.world,"recruitment_search",{"filter":filter})
	var impossible: CommandResult = x.r.execute(x.world,"recruitment_search",{"filter":{"role":"nurse","ability":"surgery","min_ability":1}})
	search_ok = search_ok and x.world.facts.recruitment.candidates.size()==6 and not full.accepted and full.code=="candidate_capacity" and not impossible.accepted and HospitalLedger.balance(x.world)==before_rejected
	t.check("STAFF-38",search_ok,{"started":search.code,"published":published_ids.keys(),"cancel":cancel.code,"capacity":full.code,"impossible":impossible.code,"cash":HospitalLedger.balance(x.world)})

func _case_39(t) -> void:
	var x: Dictionary = _fixture()
	var cash: int = HospitalLedger.balance(x.world)
	x.r.boundaries(x.world)
	var candidates: Dictionary = x.world.facts.recruitment.candidates
	var roles: Dictionary = {}
	for candidate: Dictionary in candidates.values():
		roles[candidate.role] = true
	var first_day_ids: Array = candidates.keys()
	first_day_ids.sort()
	var bookmark_id: String = str(first_day_ids[0])
	var bookmark: CommandResult = x.r.execute(x.world,"recruitment_bookmark",{"candidate_id":bookmark_id,"enabled":true})
	var passive_ok: bool = candidates.size()==4 and roles.size()==4 and bookmark.accepted and candidates[bookmark_id].pool=="bookmarked"
	x.world.facts.sim_tick = 18000
	x.r.boundaries(x.world)
	var day_two_count: int = candidates.size()
	x = _restore(x)
	candidates = x.world.facts.recruitment.candidates
	x.world.facts.sim_tick = 36000
	x.r.boundaries(x.world)
	var passive_count: int = 0
	for candidate: Dictionary in candidates.values():
		if candidate.pool=="passive":
			passive_count += 1
	passive_ok = passive_ok and day_two_count==8 and passive_count==8 and candidates.has(bookmark_id) and candidates[bookmark_id].pool=="bookmarked"
	var unbookmark: CommandResult = x.r.execute(x.world,"recruitment_bookmark",{"candidate_id":bookmark_id,"enabled":false})
	passive_ok = passive_ok and unbookmark.accepted and not candidates.has(bookmark_id)
	var current_ids: Array = candidates.keys()
	current_ids.sort()
	for index: int in 4:
		passive_ok = passive_ok and x.r.execute(x.world,"recruitment_bookmark",{"candidate_id":current_ids[index],"enabled":true}).accepted
	var fifth: CommandResult = x.r.execute(x.world,"recruitment_bookmark",{"candidate_id":current_ids[4],"enabled":true})
	var before_repeat: Dictionary = candidates.duplicate(true)
	x.r.boundaries(x.world)
	passive_ok = passive_ok and not fifth.accepted and fifth.code=="bookmark_capacity" and candidates==before_repeat and candidates.size()<=24 and HospitalLedger.balance(x.world)==cash
	t.check("STAFF-39",passive_ok,{"day_two_count":day_two_count,"day_three_passive":passive_count,"fifth_bookmark":fifth.code,"candidate_count":candidates.size()})

func _case_40(t) -> void:
	var x: Dictionary = _fixture({"cleaner":"cleaner","researcher":"researcher","nurse":"nurse"})
	var practice_ok: bool = true
	var sources: Dictionary = {"cleaner":"cleanup_completed"}
	for id: String in sources:
		var last_receipt: Dictionary = {}
		for unit: int in 20:
			last_receipt = {"id":"completed_"+id+"_"+str(unit),"staff_id":id,"standard_work_milli":1000,"completed_tick":x.world.sim_tick,"practice_awarded":false}
			practice_ok = x.r.consume_completion(x.world,sources[id],last_receipt) and practice_ok
		practice_ok = practice_ok and x.world.facts.staff[id].skill==1 and x.world.facts.staff[id].job_practice==20 and not x.r.consume_completion(x.world,sources[id],last_receipt)
		var unfinished: Dictionary = {"id":"unfinished_"+id,"staff_id":id,"standard_work_milli":0}
		practice_ok = practice_ok and not x.r.consume_completion(x.world,sources[id],unfinished)
	x.world.facts.research.append("core:R11")
	x.r.settle(x.world)
	for id: String in sources:
		practice_ok = practice_ok and x.world.facts.staff[id].skill==2 and x.world.facts.staff[id].job_practice==0 and x.world.facts.staff[id].first_job_tick==0
	var active_a: Dictionary = {"id":"research_topic_a","qualified_active_research":true}
	x.r.research_work(x.world,"researcher",1199,active_a)
	practice_ok = practice_ok and x.world.facts.staff.researcher.job_practice==0 and x.world.facts.staff.researcher.research_practice_ticks==1199
	x = _restore(x)
	var active_b: Dictionary = {"id":"research_topic_b","qualified_active_research":true}
	x.r.research_work(x.world,"researcher",1,active_b)
	x.r.research_work(x.world,"researcher",1,active_b)
	practice_ok = practice_ok and x.world.facts.staff.researcher.job_practice==1 and x.world.facts.staff.researcher.research_practice_ticks==0
	var inactive: Dictionary = {"id":"waiting_for_desk","qualified_active_research":false}
	practice_ok = practice_ok and not x.r.research_work(x.world,"researcher",1200,inactive)
	for unit: int in 19:
		x.r.research_work(x.world,"researcher",1200,{"id":"active_research_"+str(unit),"qualified_active_research":true})
	practice_ok = practice_ok and x.world.facts.staff.researcher.skill==2 and x.world.facts.staff.researcher.job_practice==0
	_facility(x,"machine","core:FUR02",[43,75])
	x.m._receipt(x.world,"repair_completed","major",{"contractor_a":900,"contractor_b":100},1000,"machine")
	x.m._receipt(x.world,"repair_completed","tie",{"contractor_a":500,"contractor_b":500},1000,"machine")
	x.m._receipt(x.world,"repair_completed","departed",{"contractor_c":900,"contractor_b":100},1000,"machine")
	x.r.settle(x.world)
	x.r.settle(x.world)
	var receipts: Dictionary = x.world.facts.maintenance.receipts
	practice_ok = practice_ok and receipts["major:repair_completed"].staff_id.is_empty() and receipts["tie:repair_completed"].staff_id.is_empty() and receipts["departed:repair_completed"].staff_id.is_empty() and receipts["major:repair_completed"].worker_id=="contractor_a"
	var nurse_receipt: Dictionary = {"id":"nurse_actual_test","staff_id":"nurse","standard_work_milli":1000}
	x.r.consume_completion(x.world,"test_completed",nurse_receipt)
	practice_ok = practice_ok and not x.world.facts.staff.nurse.has("job_practice") and x.world.facts.staff.nurse.abilities.diagnosis==1 and x.world.facts.staff.nurse.completed_courses.is_empty()
	x.world.facts.staff.cleaner.skill = 4
	x.world.facts.staff.cleaner.job_practice = 19
	x.r.consume_completion(x.world,"cleanup_completed",{"id":"to_maximum","staff_id":"cleaner","standard_work_milli":1000})
	x.r.consume_completion(x.world,"cleanup_completed",{"id":"after_maximum","staff_id":"cleaner","standard_work_milli":1000})
	practice_ok = practice_ok and x.world.facts.staff.cleaner.skill==5 and x.world.facts.staff.cleaner.job_practice==0
	t.check("STAFF-40",practice_ok,{"maintenance_receipts":receipts,"researcher":x.world.facts.staff.researcher,"nurse":x.world.facts.staff.nurse})

func _case_76(t) -> void:
	preload("res://tests/acceptance/staff_exit_handoff.gd").new().run_case(t,_content)

func _case_82(t) -> void:
	var x: Dictionary = _fixture({"first":"doctor","second":"nurse","corner":"cleaner"})
	var world: WorldState = x.world
	HospitalFactory._add_room(world,{"id":"rest","type":"core:rest","anchor":[56,86],"size":[4,4],"door":{"edge":"south","definition_id":"core:DR01","offset":1}},_content)
	_facility(x,"sofa","core:FUR06",[57,87],"rest")
	_position(x,"first",[53,84])
	_position(x,"second",[51,84])
	_position(x,"corner",[56,86])
	var seekers: Array[String] = ["first","second"]
	var sleep_duration: int = roundi(float(_content.balance.staff_sleep.sleep_seconds)/WorldState.TICK_SECONDS)
	for id: String in seekers:
		world.facts.staff[id].awake_ticks = ceili(float(_content.balance.staff_sleep.awake_limit_seconds)/WorldState.TICK_SECONDS)
	world.touch()
	var initial_validation: String = world.validate(_content)
	var area: Dictionary = x.space.public_areas.for_facility(world,"sofa")
	var started_outside: bool = seekers.all(func(id: String) -> bool: return not x.space.public_areas.contains(world,area,id))
	var service_cell: Array = x.space.facility_layout(world,"sofa").patient_cell
	var entrance_targets: Dictionary = {}
	var entered: Dictionary = {}
	var winner: String = ""
	var loser_done: bool = false
	var legal_claim: bool = true
	var counted_only_during_sleep: bool = true
	for tick: int in 500:
		var at_sofa: Dictionary = {}
		for id: String in seekers:
			at_sofa[id] = x.space.at(world,id,1,service_cell)
			if x.space.public_areas.contains(world,area,id): entered[id] = true
		x.w.dispatch(world)
		var reservation: Dictionary = world.facts.staff_life.reservations.get("sofa",{})
		var owners: Array = reservation.get("staff_ids",[])
		if owners.size()>1: legal_claim = false
		for id: String in seekers:
			var staff: Dictionary = world.facts.staff[id]
			var task: Dictionary = staff.life_task
			var move: Dictionary = world.facts.moves.get(id,{})
			if task.phase=="area_travel" and not move.is_empty() and not entrance_targets.has(id):
				entrance_targets[id] = move.target_cell.duplicate()
			if id in owners and winner.is_empty():
				legal_claim = legal_claim and entered.has(id) and at_sofa[id]
			if task.phase=="sleep":
				var actor: Dictionary = world.facts.actors[id]
				legal_claim = legal_claim and owners==[id] and actor.posture=="lying" and actor.get("support_facility_id","")=="sofa" and (winner.is_empty() or winner==id)
				winner = id
			elif not winner.is_empty() and id!=winner and entered.has(id) and task.get("kind","")!="sleep" and not staff.block_new_work and move.is_empty():
				var location: Dictionary = world.facts.actors[id].location
				loser_done = location.kind=="floor" and x.space.public_areas.safe_wait(world,id,int(location.floor_id),location.cell)
			if id!=winner:
				counted_only_during_sleep = counted_only_during_sleep and int(staff.sleep_remaining_ticks) in [0,sleep_duration]
		if loser_done: break
		_life_ticks(x,1,true)
		world.touch(false)
		x.space.finish_boundary(world)
	var valid: String = world.validate(_content)
	var checks: Dictionary = {"input_valid":initial_validation.is_empty(),"both_started_from_outside":started_outside,"both_entered":entered.size()==2,"exclusive_real_use":legal_claim and not winner.is_empty(),"no_sleep_while_walking":counted_only_during_sleep,"loser_ended_attempt":loser_done,"valid":valid.is_empty()}
	var final_state: Dictionary = {}
	for id: String in seekers:
		final_state[id] = {"cell":world.facts.actors[id].location.cell,"inside":x.space.public_areas.contains(world,area,id),"target":world.facts.moves.get(id,{}).get("target_cell",[]),"task":world.facts.staff[id].life_task}
	t.check("STAFF-82",not checks.values().has(false),{"checks":checks,"entrance_targets":entrance_targets,"entered":entered.keys(),"winner":winner,"validation":[initial_validation,valid],"tick":world.sim_tick,"reservation":world.facts.staff_life.reservations.get("sofa",{}),"final_state":final_state})

func _case_81(t) -> void:
	var ctx: Dictionary = _fixture({"departing":"doctor"})
	var sim: HospitalSimulation = HospitalSimulation.new(ctx.world,_content)
	var world: WorldState = sim.world
	var id: String = "departing"
	world.facts.research.append("core:R11")
	var course: CommandResult = sim.apply(GameCommand.new("course",world.hospital_id,world.revision,"train_staff",BusinessPayload.new({"staff_id":id,"track":"treatment","queue_without_desk":true})))
	var job_id: String = str(world.facts.staff[id].training_job_id)
	var requested: CommandResult = sim.apply(GameCommand.new("dismiss",world.hospital_id,world.revision,"staff_dismiss",BusinessPayload.new({"staff_id":id})))
	var pending: bool = requested.accepted and world.facts.actors[id].location.kind=="floor" and not world.facts.staff[id].get("departed",false)
	var restored: bool = false
	for tick: int in 600:
		sim.step()
		if not restored and world.facts.moves.has(id) and world.facts.staff[id].life_task.phase=="exiting":
			var snapshot: Dictionary = world.freeze()
			sim.dispose()
			sim = HospitalSimulation.new(WorldState.new(snapshot),_content)
			world = sim.world
			restored = world.validate(_content).is_empty()
		if world.facts.staff[id].get("departed",false): break
	var ended: bool = world.facts.staff[id].get("departed",false) and world.facts.actors[id].location.kind=="outside" and not world.facts.moves.has(id)
	var job: Dictionary = world.facts.training_jobs.get(job_id,{})
	var refunded: bool = course.accepted and job.get("state","")=="cancelled" and job.refund==job.cost
	var paid: Dictionary = world.facts.ledger.entries.get(id+":wages_departure",{})
	var entries: Dictionary = world.facts.ledger.entries.duplicate(true)
	var duplicate: CommandResult = sim.apply(GameCommand.new("repeat",world.hospital_id,world.revision,"staff_dismiss",BusinessPayload.new({"staff_id":id})))
	var valid: String = world.validate(_content)
	t.check("STAFF-81",pending and restored and ended and refunded and not paid.is_empty() and duplicate.code=="duplicate" and entries==world.facts.ledger.entries and valid.is_empty(),{"pending":pending,"restored":restored,"ended":ended,"refunded":refunded,"course":course.code,"wages":paid,"validation":valid})
	sim.dispose()
