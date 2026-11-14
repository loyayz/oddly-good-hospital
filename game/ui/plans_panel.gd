class_name HospitalPlansPanel
extends HospitalActionPanel

var _visits: OptionButton
var _plans: OptionButton
var _visit_id: String = ""
var _plan_id: String = ""
var _apply: Button
var _auto: Button
var _show_all: CheckButton
var _shown_choice: Dictionary = {}

func build_controls() -> void:
	heading("治疗方案")
	note("默认由医生自主选择。当前报价随真实团队、设备和治疗包变化；开工前再次核验。")
	var entries: Array = []
	for id: String in simulation.world.ids("visits"):
		var visit: Dictionary = simulation.world.facts.visits[id]
		entries.append({"id":id,"name":str(simulation.world.facts.actors.get(visit.actor_id,{}).get("name",id))+" · "+id})
	_visits = choice("病例",entries)
	_visits.fit_to_longest_item = false
	_visits.clip_text = true
	for index: int in _visits.item_count:
		if str(_visits.get_item_metadata(index))==_visit_id: _visits.select(index)
	_visit_id = selected(_visits)
	_visits.item_selected.connect(func(_index: int) -> void:
		_visit_id = selected(_visits)
		_plan_id = ""
		_populate_plans()
		_summary.text = _details())
	_plans = choice("比较方案",[])
	_plans.fit_to_longest_item = false
	_plans.clip_text = true
	_plans.item_selected.connect(func(_index: int) -> void:
		_plan_id = selected(_plans)
		_summary.text = _details())
	_populate_plans()
	_show_all = CheckButton.new()
	_show_all.text = "展开所有方案及缺项"
	add_child(_show_all)
	_show_all.toggled.connect(func(_enabled: bool) -> void: _summary.text = _details())
	action("刷新病例与方案",rebuild)
	_apply = action("选择当前合法方案",_submit,false)
	_auto = action("恢复医生自主选择",func() -> void: send("clinical_auto_plan",{"visit_id":_visit_id}),false)
	report(_details)

func _populate_plans() -> void:
	_plans.clear()
	var visit: Dictionary = simulation.world.facts.visits.get(_visit_id,{})
	if visit.is_empty() or visit.get("diagnosis",{}).get("state","")!="diagnosed":
		_plan_id = ""
		return
	if _plan_id.is_empty(): _plan_id = str(visit.get("plan_decision",{}).get("plan_id",""))
	for plan: Dictionary in simulation.content.catalog.treatment_plans:
		if plan.disease_id!=visit.disease_id: continue
		var id: String = str(plan.id)
		_plans.add_item(str(plan.get("name",id)))
		_plans.set_item_metadata(_plans.item_count-1,id)
		if id==_plan_id: _plans.select(_plans.item_count-1)
	_plan_id = selected(_plans)

func _submit() -> void:
	if not _apply.disabled and not _shown_choice.is_empty():
		send("clinical_select_plan",_shown_choice)

func _details() -> String:
	var visit: Dictionary = simulation.world.facts.get("visits",{}).get(_visit_id,{})
	var diagnosed: bool=visit.get("diagnosis",{}).get("state","")=="diagnosed"
	var waiting: bool = diagnosed and str(visit.get("phase","")).begins_with("wait_")
	_auto.disabled = not waiting
	_apply.disabled = true
	_shown_choice = {}
	if visit.is_empty(): return "尚无病例。来院后可以比较适用于该病例的实际方案。"
	if not diagnosed: return "完成初诊及必要的检查复核后，可以比较治疗方案。"
	var decision: Dictionary = visit.get("plan_decision",{})
	var lines: Array[String] = ["当前决定："+("医生自主" if decision.is_empty() else str(simulation.content.definition("treatment_plans",str(decision.get("plan_id",""))).get("name","医生正在评估")))]
	if not str(decision.get("reason","")).is_empty(): lines.append(str(decision.reason))
	var quotes: Array = simulation.clinic.compare_plans(simulation.world,_visit_id)
	var legal: Array = quotes.filter(func(q: Dictionary) -> bool: return q.get("ok",false))
	var featured: Array = []
	for priority: String in [str(decision.get("plan_id","")),_plan_id]:
		for quote: Dictionary in legal:
			if quote.plan_id==priority and priority not in featured:
				featured.append(priority)
	for quote: Dictionary in legal:
		if featured.size()>=2: break
		if quote.plan_id not in featured: featured.append(quote.plan_id)
	if legal.is_empty(): lines.append("当前方案均缺少开工条件。")
	for quote: Dictionary in quotes:
		var id: String = str(quote.plan_id)
		var name: String = str(simulation.content.definition("treatment_plans",id).get("name",id))
		if id==_plan_id and waiting and quote.get("ok",false):
			_apply.disabled = false
			_shown_choice = {"visit_id":_visit_id,"plan_id":id,"probability_bp":int(quote.probability_bp)}
		if not _show_all.button_pressed and id not in featured and id!=_plan_id: continue
		if not quote.get("ok",false):
			lines.append(name+"\n当前不可开工："+str(quote.get("reason","等待资源")))
			continue
		if not quote.get("ready",true): lines.append(name+"\n方案可选；入住病房后等待手术安排。"+str(quote.get("reason","")))
		if quote.get("quote_basis","")=="standard_protocol": lines.append("以下为标准条件估计，实际术组到齐后重新核验效果与工时。")
		var probability: String = ("%.2f" % (float(quote.probability_bp)/100.0)).trim_suffix("0").trim_suffix("0").trim_suffix(".")
		lines.append("%s\n预计治疗成功率 %s%%\n治疗工作量 %s · 恢复工作量 %s\n治疗包 %d 包 · 设备收费 %d · 成功后治愈收费 %d" % [name,probability,hospital_duration(int(quote.get("work_ticks",0))),hospital_duration(int(quote.get("recovery_ticks",0))),int(quote.get("supply_units",0)),int(quote.get("facility_fee",0)),int(quote.get("cure_fee",0))])
	if not waiting: lines.append("当前安全医疗段完成后，才能更改方案。")
	return "\n\n".join(lines)
