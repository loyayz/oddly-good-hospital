extends RefCounted

func run(content: HospitalContent) -> Dictionary:
	var suite: RefCounted = preload("res://tests/acceptance/operations.gd").new()
	suite._content = content
	var f: Dictionary = suite._new("装修人员入口受阻后实际入院")
	if not suite._construction_tools(f): return _finish(suite,{"ok":false,"precondition":f.errors})
	var entry: Dictionary = f.w.facts.entry
	suite._staff(f,"entry_blocker","cleaner",entry.cell)
	var ordered: CommandResult = suite._command(f,"renovation_order",{"material_id":"core:MAT01","floor_id":int(entry.floor_id),"units":[{"cell":[43,83]}],"allow_waiting":true})
	if not ordered.accepted: return _finish(suite,{"ok":false,"precondition":ordered.reason})
	var environment: HospitalEnvironment = f.s.services.environment
	var order: Dictionary = f.w.facts.environment.orders[ordered.changed_ids[0]]
	var unit: Dictionary = order.units[0]
	var input_validation: String = f.w.validate(content)
	var unchanged: Dictionary = unit.duplicate(true)
	var actor_ids: Array = f.w.facts.actors.keys()
	var entity_next: int = int(f.w.facts.entity_next)
	var cash: int = HospitalLedger.balance(f.w)
	var routes: int = int(f.s.space.query_counts.routes)
	for attempt: int in 3: environment.dispatch(f.w)
	var blocked: bool = unit==unchanged and f.w.facts.actors.keys()==actor_ids and f.w.facts.maintenance.contractors.is_empty() and int(f.w.facts.entity_next)==entity_next and HospitalLedger.balance(f.w)==cash
	var no_planning: bool = int(f.s.space.query_counts.routes)==routes
	var reported: bool = order.reason=="等待入口实际空位，外部维修人员尚未入院"
	var blocker: Dictionary = f.w.facts.actors.entry_blocker
	var start: Vector2 = ConvoyTrail.point(blocker.location.cell)
	var reason: String = f.s.space.request_move(f.w,"entry_blocker",int(entry.floor_id),[entry.cell[0],float(entry.cell[1])-4.0])
	var ticks: int = 0
	for index: int in 100:
		suite._work_tick(f,"environment")
		ticks += 1
		if not str(unit.worker_id).is_empty(): break
	var moved: bool = ConvoyTrail.point(blocker.location.cell)!=start
	var worker: Dictionary = f.w.facts.actors.get(str(unit.worker_id),{})
	var admitted: bool = not worker.is_empty() and worker.location.kind=="floor" and int(worker.location.floor_id)==int(entry.floor_id) and worker.location.cell==entry.cell and f.w.facts.maintenance.contractors.get(unit.worker_id,{}).get("job_id","")==unit.id
	var separate: bool = admitted and not f.s.space.body_rectangle(worker).intersects(f.s.space.body_rectangle(blocker),false)
	var final_validation: String = f.w.validate(content)
	var checks: Dictionary = {"input_valid":input_validation.is_empty(),"blocked_entry_keeps_assignment_and_identity_atomic":blocked,"blocked_entry_does_not_plan_work_or_tools":no_planning,"reports_actual_entry_blocker":reported,"blocker_actually_walked":moved,"worker_admitted_after_space_freed":admitted,"no_body_overlap":separate,"same_frozen_unit_and_payment":int(unit.remaining_milli)==8000 and HospitalLedger.balance(f.w)==cash,"final_valid":final_validation.is_empty()}
	var ok: bool = true
	for passed: bool in checks.values(): ok = ok and passed
	return _finish(suite,{"ok":ok,"checks":checks,"ticks":ticks,"move_request_reason":reason,"input_validation":input_validation,"final_validation":final_validation,"unit":unit.duplicate(true),"errors":f.errors})

func _finish(suite: RefCounted, result: Dictionary) -> Dictionary:
	for sim: HospitalSimulation in suite._live: sim.dispose()
	return result
