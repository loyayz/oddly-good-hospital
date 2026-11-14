class_name HospitalWardPanel
extends HospitalActionPanel

signal locate_requested(entity_id: String)

var _visit_id: String = ""
var _visits: OptionButton
var _beds: OptionButton
var _bed_list_revision: Array = []
var _transfer: Button
var _refer: Button
var _allow: Button
var _decline: Button

const STATES: Dictionary = {
	"admitting":"已安排，患者在途", "waiting_surgery":"在病房等待手术安排", "to_surgery":"正在前往手术室", "return_preop":"准备中止，正在返回原床",
	"outside":"夜间已离院，白天返回", "walking":"家属正在实际行走",
	"reserved":"已承诺床位", "transfer":"护送转床", "recovery":"住院恢复",
	"release_wait":"等待安全离床",
	"referral_release":"等待安全转诊", "surgery":"手术中", "wake":"苏醒中",
	"waiting":"家属正在等候", "visiting":"在病房陪伴患者", "leaving":"正在离院"
}

func build_controls() -> void:
	heading("手术与住院")
	note("床位承诺沿原病例保留。恢复与必要护理完成后结算并安全离床；家属来院沿实际现场推进。")
	var entries: Array = []
	for id: String in simulation.world.ids("visits"):
		var visit: Dictionary = simulation.world.facts.visits[id]
		entries.append({"id":id,"name":_actor_name(str(visit.actor_id))+" · "+id})
	_visits = choice("病例",entries)
	_visits.fit_to_longest_item = false
	_visits.clip_text = true
	for index: int in _visits.item_count:
		if str(_visits.get_item_metadata(index))==_visit_id: _visits.select(index)
	_visit_id = selected(_visits)
	_visits.item_selected.connect(func(_index: int) -> void: _visit_id = selected(_visits))
	action("刷新床位与人员",rebuild)
	action("定位患者",func() -> void:
		var visit: Dictionary = simulation.world.facts.visits.get(_visit_id,{})
		if not visit.is_empty(): locate_requested.emit(str(visit.actor_id)))
	action("定位承诺床位",_locate_bed)
	_beds = choice("安全转床目标（提交时核验）",[])
	_bed_list_revision.clear()
	_beds.fit_to_longest_item = false
	_beds.clip_text = true
	_transfer = action("申请安全转床",func() -> void: send("clinical_transfer_bed",{"visit_id":_visit_id,"bed_id":selected(_beds)}),false)
	_refer = action("申请住院安全转诊",func() -> void: send("clinical_ward_refer",{"visit_id":_visit_id}),false)
	note("病房护士在排班面板按整个房间安排。")
	_allow = action("允许家属探视",func() -> void: send("clinical_visit_consent",{"visit_id":_visit_id,"allow":true}),false)
	_decline = action("婉拒探视（无惩罚）",func() -> void: send("clinical_visit_consent",{"visit_id":_visit_id,"allow":false}),false)
	report(_details)

func _refresh_beds() -> void:
	var revision := [simulation.world.geometry_revision,simulation.world.fact_revision("ward_stays")]
	if revision==_bed_list_revision: return
	_bed_list_revision=revision
	var beds: Array = []
	var incoming: Dictionary = {}
	for stay: Dictionary in simulation.world.facts.ward_stays.values():
		if stay.phase=="admitting": incoming[stay.bed_id]=true
	for id: String in simulation.world.ids("facilities"):
		var facility: Dictionary = simulation.world.facts.facilities[id]
		var definition: Dictionary = simulation.content.facility_definition(str(facility.definition_id))
		if "bed" in definition.get("integrated_functions",[]):
			var label := str(definition.get("name","病床"))+" · "+id
			if incoming.has(id): label+=" · "+str(STATES.admitting)
			beds.append({"id":id,"name":label})
	refresh_choices(_beds,beds)

func _actor_name(id: String) -> String:
	return str(simulation.world.facts.actors.get(id,{}).get("name",id))

func _locate_bed() -> void:
	var facts: Dictionary = simulation.world.facts
	for stay: Dictionary in facts.get("ward_stays",{}).values():
		if stay.get("visit_id","")==_visit_id:
			locate_requested.emit(str(stay.bed_id))
			return
	for preparation: Dictionary in facts.get("preparations",{}).values():
		if preparation.get("visit_id","")==_visit_id and not str(preparation.get("bed_id","")).is_empty():
			locate_requested.emit(str(preparation.bed_id))
			return

func _details() -> String:
	_refresh_beds()
	var facts: Dictionary = simulation.world.facts
	var visit: Dictionary = facts.get("visits",{}).get(_visit_id,{})
	_allow.disabled = visit.is_empty() or bool(visit.get("visitor_consent",true))
	_decline.disabled = visit.is_empty() or not bool(visit.get("visitor_consent",true))
	_transfer.disabled = true
	_refer.disabled = true
	if visit.is_empty(): return "尚无病例。手术、床位承诺和家属到场后会显示于此。"
	var queued: int = 0
	for ticket: Dictionary in facts.get("tickets",{}).values():
		if ticket.get("kind","")=="surgery": queued += 1
	var lines: Array[String] = ["手术候诊 %d 位 · 真实住院承诺 %d 项" % [queued,facts.get("ward_stays",{}).size()]]
	var sessions: Dictionary = facts.get("sessions",{})
	for active: Dictionary in sessions.values():
		if active.get("visit_id","")==_visit_id and active.get("kind","") in ["surgery","wake","care"]:
			var kind: String = str(active.kind)
			var label: String = "床边护理" if kind=="care" else str(STATES.get(kind,"医疗服务"))
			lines.append("%s · 剩余 %s\n设施：%s" % [label,hospital_duration(int(active.get("remaining_ticks",0))),str(active.get("facility_id",""))])
	for stay: Dictionary in facts.get("ward_stays",{}).values():
		if stay.get("visit_id","")!=_visit_id: continue
		var phase: String = str(stay.get("phase",""))
		_transfer.disabled = not phase in ["waiting_surgery","recovery"] or _beds.item_count==0
		_refer.disabled = not phase in ["waiting_surgery","recovery"]
		var nurse: Dictionary = facts.get("staff",{}).get(stay.get("nurse_id",""),{})
		var bed: Dictionary = facts.get("facilities",{}).get(stay.get("bed_id",""),{})
		lines.append("%s · %s" % [str(STATES.get(phase,"住院处理中")),str(stay.get("bed_id",""))])
		if phase=="recovery": lines.append("恢复剩余工作量 %s\n主动护理：%s" % [hospital_duration(int(stay.get("remaining_ticks",0))),"已完成" if stay.get("care_completed",false) else "尚未完成"])
		lines.append("覆盖护士：%s\n当班：%s · 分配于本病房：%s" % [_actor_name(str(stay.get("nurse_id",""))),"是" if nurse.get("on_shift",false) else "否","是" if not nurse.is_empty() and nurse.get("ward_id","")==bed.get("room_id","") else "否"])
		var nurse_actor: Dictionary = facts.get("actors",{}).get(stay.get("nurse_id",""),{})
		var location: Dictionary = nurse_actor.get("location",{})
		var ward: Dictionary = facts.get("rooms",{}).get(bed.get("room_id",""),{})
		if location.get("kind","")=="floor" and not ward.is_empty():
			var area: Rect2 = Rect2(float(ward.origin[0]),float(ward.origin[1]),float(ward.size[0]),float(ward.size[1]))
			var inside: bool = int(location.floor_id)==int(ward.floor_id) and area.has_point(Vector2(float(location.cell[0]),float(location.cell[1])))
			lines.append("护士现场："+("已在病房内" if inside else "尚未到本病房"))
	for pending: Dictionary in facts.get("preparations",{}).values():
		if pending.get("visit_id","")==_visit_id:
			lines.append("术前/治疗准备：%s\n承诺床位：%s" % [str(pending.get("facility_id","")),str(pending.get("bed_id","无住院床位"))])
	var reason: String = str(visit.get("waiting_reason",""))
	if not reason.is_empty(): lines.append("当前阻碍："+reason)
	lines.append("家属探视："+("允许" if visit.get("visitor_consent",true) else "已婉拒"))
	var relatives: Dictionary = facts.get("visitors",{})
	for request: Dictionary in relatives.get("requests",{}).values():
		if request.get("visit_id","")==_visit_id: lines.append("家属有到场意向，正在等待从医院入口入院。")
	for relative: Dictionary in relatives.get("stays",{}).values():
		if relative.get("visit_id","")!=_visit_id: continue
		lines.append("%s · %s\n%s%s" % [_actor_name(str(relative.actor_id)),"住院陪同" if relative.get("purpose","")=="companion" else "探视",str(STATES.get(str(relative.get("phase","")),"家属在院")),"\n"+str(relative.waiting_reason) if not str(relative.get("waiting_reason","")).is_empty() else ""])
	return "\n\n".join(lines)
