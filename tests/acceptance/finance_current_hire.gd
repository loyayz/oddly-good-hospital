extends RefCounted

var content: HospitalContent

func run(database: HospitalContent, selected: Array = []) -> Dictionary:
	content = database
	var cases: Dictionary = {"FINANCE-CURRENT-01":_factory,"FINANCE-CURRENT-02":_hire,"FINANCE-CURRENT-03":_rescue,"FINANCE-CURRENT-04":_required_hire}
	for id: String in selected:
		if not cases.has(id): return {"ok":false,"error":"unknown selector "+id}
	var rows: Array = []
	for id: String in (cases.keys() if selected.is_empty() else selected):
		var started: int = Time.get_ticks_usec()
		var row: Dictionary = cases[id].call()
		row.case = id
		row.elapsed_us = Time.get_ticks_usec()-started
		rows.append(row)
	return {"ok":rows.all(func(row: Dictionary)->bool:return row.ok),"cases":rows,"scope":"Current hire facts, first wage binding and actual nonzero-tick commands; functional validation only."}

func _fresh(preset: bool = false) -> WorldState:
	return HospitalFactory.create("22222222-2222-4222-8222-222222222222","当前聘用事实",preset,content)

func _factory() -> Dictionary:
	var checks: Dictionary = {}
	var details: Array = []
	for preset: bool in [false,true]:
		var world: WorldState = _fresh(preset)
		var label: String = "preset" if preset else "empty"
		var before: Dictionary = world.freeze()
		var validation: String = world.validate(content)
		checks[label+"_raw_factory_valid"] = validation.is_empty() and world.freeze()==before
		checks[label+"_actual_initial_hire_time"] = world.facts.staff.values().all(func(staff: Dictionary)->bool:return staff.hired_tick is int and staff.hired_tick==0)
		checks[label+"_first_wage_state_not_required_yet"] = world.facts.staff.values().all(func(staff: Dictionary)->bool:return not staff.has("wage_remainder") and not staff.has("wage_settled_tick"))
		var finance: FinanceService = FinanceService.new(content,HospitalSpace.new(content))
		finance.ensure(world)
		checks[label+"_normal_wage_initialization"] = world.facts.staff.values().all(func(staff: Dictionary)->bool:return staff.hired_tick==0 and staff.wage_remainder==0 and staff.wage_settled_tick==-1)
		var initialized: Dictionary = world.freeze()
		var restored: WorldState = WorldState.new(initialized.duplicate(true))
		FinanceService.new(content,HospitalSpace.new(content)).ensure(restored)
		checks[label+"_current_initialized_restore"] = world.validate(content).is_empty() and restored.validate(content).is_empty() and restored.freeze()==initialized
		details.append({"preset":preset,"initial_validation":validation,"staff_count":world.facts.staff.size()})
	return _result(checks,{"states":details})

func _at_nonzero(label: String, cash: int = -1) -> Dictionary:
	var world: WorldState = _fresh()
	# A legal calculation boundary with the stated existing cash, before the
	# tested command. No cost, price or command rule is altered.
	if cash>=0: world.facts.ledger.opening_balance += cash-HospitalLedger.balance(world)
	var sim: HospitalSimulation = HospitalSimulation.new(world,content)
	var closed: CommandResult = sim.apply(GameCommand.new(label+"-close-intake",world.hospital_id,world.revision,"arrivals_intake",BusinessPayload.new({"open":false})))
	var steps: Array = []
	var complete: bool = closed.accepted
	for index: int in 2:
		var tick: int = world.sim_tick
		var result: TickResult = sim.step()
		steps.append({"before":tick,"after":world.sim_tick,"completed":result!=null and world.sim_tick==tick+1})
		complete = complete and result!=null and world.sim_tick==tick+1
	var validation: String = world.validate(content)
	return {"ok":complete and world.sim_tick==2 and validation.is_empty(),"world":world,"sim":sim,"precondition":{"closed":closed.to_record(),"steps":steps,"validation":validation}}

func _restore_exact(world: WorldState) -> Dictionary:
	var source: Dictionary = world.freeze()
	var restored: WorldState = WorldState.new(source.duplicate(true))
	var sim: HospitalSimulation = HospitalSimulation.new(restored,content)
	var error: String = restored.validate(content)
	var result: Dictionary = {"ok":error.is_empty() and restored.freeze()==source,"validation":error,"exact":restored.freeze()==source,"changed_collections":source.keys().filter(func(key: String)->bool:return source[key]!=restored.facts.get(key))}
	sim.dispose()
	return result

func _hire() -> Dictionary:
	var x: Dictionary = _at_nonzero("hire")
	if not x.ok:
		x.sim.dispose()
		return {"ok":false,"precondition":x.precondition}
	var world: WorldState = x.world
	var filter: Dictionary = {"role":"cleaner"}
	var before_preview: Dictionary = world.freeze()
	var preview: Dictionary = x.sim.services.recruitment.standard_preview(world,filter)
	if not preview.ok:
		x.sim.dispose()
		return {"ok":false,"precondition":"current standard hiring card","card":preview}
	var checks: Dictionary = {"actual_nonzero_tick":world.sim_tick==2,"card_readonly":world.freeze()==before_preview}
	var tick: int = world.sim_tick
	var cash: int = HospitalLedger.balance(world)
	var payload: Dictionary = {"standard_key":preview.standard_key,"ordinal":preview.ordinal,"quote_hash":preview.quote_hash,"filter":filter}
	var command: GameCommand = GameCommand.new("hire-current-once",world.hospital_id,world.revision,"recruitment_hire",BusinessPayload.new(payload))
	var hired: CommandResult = x.sim.apply(command)
	checks.actual_hire_accepted = hired.accepted and not hired.changed_ids.is_empty()
	if hired.accepted and not hired.changed_ids.is_empty():
		var id: String = str(hired.changed_ids[0])
		var staff: Dictionary = world.facts.staff[id]
		var receipt: Dictionary = world.facts.ledger.entries[id+":recruitment"]
		checks.hire_records_actual_command_tick = staff.hired_tick is int and staff.hired_tick==tick and staff.hired_tick>0 and receipt.tick==tick
		checks.new_hire_initial_wages = staff.wage_remainder==0 and staff.wage_settled_tick==tick-1
		checks.original_hiring_price = HospitalLedger.balance(world)==cash-int(preview.hire) and receipt.cost==int(preview.hire)
		var after: Dictionary = world.freeze()
		var replay: CommandResult = x.sim.apply(command)
		checks.same_command_no_second_hire = replay.accepted and world.freeze()==after
		checks.current_hire_restore = _restore_exact(world).ok
	checks.final_current_world = world.validate(content).is_empty()
	x.sim.dispose()
	return _result(checks,{"precondition":x.precondition,"command":hired.to_record(),"hired_tick":tick})

func _rescue() -> Dictionary:
	var x: Dictionary = _at_nonzero("rescue",2500)
	if not x.ok:
		x.sim.dispose()
		return {"ok":false,"precondition":x.precondition}
	var world: WorldState = x.world
	var tick: int = world.sim_tick
	var checks: Dictionary = {"actual_nonzero_tick":tick==2,"legal_rescue_boundary":world.facts.staff.is_empty() and world.facts.facilities.is_empty() and HospitalLedger.balance(world)==2500}
	var command: GameCommand = GameCommand.new("rescue-current-once",world.hospital_id,world.revision,"finance_rescue",BusinessPayload.new({}))
	var rescued: CommandResult = x.sim.apply(command)
	checks.actual_rescue_accepted = rescued.accepted
	var counts: Dictionary = {"doctor":0,"nurse":0}
	for staff: Dictionary in world.facts.staff.values():
		if counts.has(staff.role): counts[staff.role] += 1
	checks.only_actual_missing_roles = counts=={"doctor":2,"nurse":1} and world.facts.staff.size()==3
	checks.rescue_records_actual_command_tick = world.facts.staff.values().all(func(staff: Dictionary)->bool:return staff.hired_tick is int and staff.hired_tick==tick and staff.get("rescue_employee",false))
	checks.rescue_normal_wage_initial_state = world.facts.staff.values().all(func(staff: Dictionary)->bool:return staff.wage_remainder==0 and staff.wage_settled_tick==tick-1)
	var borrowed: Array = world.facts.inventory.build_items.values().filter(func(item: Dictionary)->bool:return item.ownership=="borrowed")
	checks.current_unused_borrowed_inventory = borrowed.size()==3 and borrowed.all(func(item: Dictionary)->bool:return item.paid_cost==0 and not item.has("used"))
	checks.cash_not_granted = HospitalLedger.balance(world)==2500
	var after: Dictionary = world.freeze()
	var replay: CommandResult = x.sim.apply(command)
	checks.same_command_once = replay.accepted and world.freeze()==after
	var restoration: Dictionary = _restore_exact(world)
	checks.current_rescue_restore = restoration.ok
	checks.final_current_world = world.validate(content).is_empty()
	x.sim.dispose()
	return _result(checks,{"precondition":x.precondition,"command":rescued.to_record(),"hired_tick":tick,"roles":counts,"restoration":restoration})

func _required_hire() -> Dictionary:
	var source: WorldState = _fresh(true)
	var validation: String = source.validate(content)
	if not validation.is_empty(): return {"ok":false,"precondition":validation}
	var input: Dictionary = source.freeze()
	var ids: Array = source.facts.staff.keys()
	ids.sort()
	if ids.is_empty(): return {"ok":false,"precondition":"current preset staff"}
	var id: String = str(ids[0])
	var probes: Dictionary = {"missing":null,"negative":-1,"future":1,"fraction":0.5,"integral_float":0.0,"text":"0","null":null}
	var checks: Dictionary = {"unbound_current_factory":not source.facts.has("economy") and source.facts.staff[id].hired_tick==0}
	var details: Dictionary = {}
	for name: String in probes:
		var world: WorldState = WorldState.new(input.duplicate(true))
		if name=="missing": world.facts.staff[id].erase("hired_tick")
		else: world.facts.staff[id].hired_tick = probes[name]
		var before: Dictionary = world.freeze()
		var error: String = world.validate(content)
		checks[name+"_rejected_readonly"] = not error.is_empty() and world.freeze()==before
		details[name] = {"error":error,"readonly":world.freeze()==before}
	checks.current_input_unchanged = source.freeze()==input
	return _result(checks,{"probes":details})

func _result(checks: Dictionary, details: Dictionary = {}) -> Dictionary:
	return {"ok":checks.values().all(func(value: Variant)->bool:return value==true),"checks":checks,"details":details}
