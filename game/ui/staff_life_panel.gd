class_name HospitalStaffLifePanel
extends HospitalActionPanel

var _staff: OptionButton
var _dismiss: Button

func build_controls() -> void:
	heading("员工生活")
	_staff = choice("员工",entity_choices("staff"))
	var facilities: Array = [{"id":"","name":"自动选择合适设施"}]
	for entry: Dictionary in entity_choices("facilities"):
		if not simulation.content.definition("staff_recreation_equipment",simulation.world.facts.facilities[entry.id].definition_id).is_empty():
			facilities.append(entry)
	var facility: OptionButton = choice("娱乐设施",facilities)
	action("安排娱乐",func() -> void: send("staff_recreation",{"staff_id":selected(_staff),"facility_id":selected(facility)}))
	note("休息、睡眠与休假按需求安排，当前工作先安全交接。本人床不可用时尝试休息室沙发；都无空位则本次不睡。")
	var settings: Dictionary = simulation.world.facts.get("staff_life",{}).get("settings",{})
	var maximum: SpinBox = number("同时娱乐人数上限",0,30,int(settings.get("maximum_recreation",2)))
	action("保存娱乐上限",func() -> void: send("set_staff_recreation",{"maximum":int(maximum.value),"roles":settings.get("roles",[])}))
	_dismiss = action("办理离职",_confirm_dismissal)
	_staff.item_selected.connect(func(_index: int) -> void: _summary.text = _status())
	report(_status)

func _confirm_dismissal() -> void:
	var staff_id: String = selected(_staff)
	var staff: Dictionary = simulation.world.facts.staff.get(staff_id,{})
	if staff.is_empty() or staff.get("departed",false) or staff.get("dismissal_requested",false): return
	var dialog := ConfirmationDialog.new()
	dialog.title = "办理离职"
	dialog.dialog_text = "为%s办理离职？完成安全交接并离院后结清工资，招聘费不退。" % simulation.world.facts.actors[staff_id].name
	dialog.ok_button_text = "确认办理"
	dialog.cancel_button_text = "返回"
	add_child(dialog)
	var opening_session: GameSession = session
	dialog.confirmed.connect(func() -> void:
		if session==opening_session and not staff.get("departed",false) and not staff.get("dismissal_requested",false):
			send("staff_dismiss",{"staff_id":staff_id}))
	dialog.visibility_changed.connect(func() -> void:
		if not dialog.visible: dialog.queue_free())
	dialog.popup_centered()

func _status() -> String:
	var staff: Dictionary = simulation.world.facts.staff.get(selected(_staff),{})
	_dismiss.disabled = staff.is_empty() or staff.get("departed",false) or staff.get("dismissal_requested",false)
	if staff.is_empty():
		return "暂无员工"
	if staff.get("departed",false): return "已离职"
	if staff.get("dismissal_requested",false): return "正在办理离职，等待安全交接并离院。"
	var task: Dictionary = staff.get("life_task",{})
	var activity: Dictionary = {"rest":"休息","sleep":"睡眠","leave":"休假","recreation":"娱乐","doctor_visit":"探望原患者","amenity":"如厕" if task.get("purpose","")=="toilet" else "饮水"}
	var own_bed: String = simulation.services.wellbeing.personal_beds.bed_for(simulation.world,selected(_staff))
	var bed_status: String = "未分配个人床" if own_bed.is_empty() else ("个人床："+own_bed if simulation.world.facts.facilities.has(own_bed) and not simulation.world.facts.facilities[own_bed].get("failed",false) else "本人床暂不可用")
	if task.get("phase","") in ["area_travel","local_wait","local_travel","manual_wait"]:
		var intent: Dictionary = simulation.world.facts.staff.get(task.get("group_leader_id",""),{}).get("life_task",task)
		activity[task.kind] = ("等待指定设施" if int(intent.get("arrived_tick",-1))>=0 else "前往指定设施") if intent.get("mode","auto")=="manual" else ("本区等待" if int(intent.get("arrived_tick",-1))>=0 else "前往娱乐区" if task.kind=="recreation" else "前往休息区")
		if task.get("kind","")=="amenity": activity.amenity="在卫生间门外排队" if task.get("purpose","")=="toilet" and task.get("phase","")=="local_wait" else "前往公共生活设施"
	return "精力 %.0f · 疲劳 %.0f · 压力 %.0f\n睡眠待补 %s\n%s\n%s\n%s" % [float(staff.get("energy",0)),float(staff.get("fatigue",0)),float(staff.get("stress",0)),hospital_duration(int(staff.get("sleep_remaining_ticks",0))),bed_status,activity.get(task.get("kind",""),"目前没有生活安排"),str(staff.get("life_reason",""))]
