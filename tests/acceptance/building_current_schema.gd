extends RefCounted

const RoomSuite = preload("res://tests/acceptance/room_construction.gd")
const ROOM: String = "current_schema_room"
const MACHINE: String = "current_schema_machine"
var content: HospitalContent

func run(database: HospitalContent, selected: Array = []) -> Dictionary:
	content = database
	var cases: Dictionary = {"BUILD-SCHEMA-01":_startup,"BUILD-SCHEMA-02":_required_facts,"BUILD-SCHEMA-03":_building_lifecycle}
	for id: String in selected:
		if not cases.has(id): return {"ok":false,"error":"unknown selector "+id}
	var rows: Array = []
	for id: String in (cases.keys() if selected.is_empty() else selected):
		var started: int = Time.get_ticks_usec()
		var row: Dictionary = cases[id].call()
		row.case = id
		row.elapsed_us = Time.get_ticks_usec()-started
		rows.append(row)
	return {"ok":rows.all(func(row: Dictionary)->bool:return row.ok),"cases":rows,"scope":"Current-format building facts and real command boundaries; functional validation only."}

func _startup() -> Dictionary:
	var checks: Dictionary = {}
	var details: Array = []
	for preset: bool in [false,true]:
		var suffix: String = "preset" if preset else "empty"
		var world: WorldState = HospitalFactory.create("11111111-1111-4111-8111-111111111111","当前建造格式-"+suffix,preset,content)
		var before: Dictionary = world.freeze()
		var initial_error: String = world.validate(content)
		checks[suffix+"_initial_current_format"] = initial_error.is_empty() and before==world.freeze()
		checks[suffix+"_current_room_fields"] = world.facts.rooms.values().all(func(room: Dictionary)->bool:return room.has("cells") and room.has("wall_edges") and room.has("paid_cost") and room.has("ownership"))
		checks[suffix+"_current_facility_fields"] = world.facts.facilities.values().all(func(facility: Dictionary)->bool:return facility.has("paid_cost") and facility.has("ownership"))
		checks[suffix+"_unused_gifts_remain_optional"] = not world.facts.inventory.build_items.is_empty() and world.facts.inventory.build_items.values().any(func(item: Dictionary)->bool:return item.ownership=="gift" and not item.has("used"))
		var sim: HospitalSimulation = HospitalSimulation.new(world,content)
		var frozen: Dictionary = world.freeze()
		var bound_error: String = world.validate(content)
		checks[suffix+"_first_service_binding"] = bound_error.is_empty() and world.sim_tick==0
		var restored: WorldState = WorldState.new(frozen.duplicate(true))
		var resumed: HospitalSimulation = HospitalSimulation.new(restored,content)
		var restored_error: String = restored.validate(content)
		checks[suffix+"_cold_current_dto_exact"] = restored_error.is_empty() and restored.freeze()==frozen
		details.append({"preset":preset,"initial_validation":initial_error,"bound_validation":bound_error,"restored_validation":restored_error})
		resumed.dispose()
		sim.dispose()
	return _result(checks,{"states":details})

func _fixture() -> Dictionary:
	var suite = RoomSuite.new()
	suite.content = content
	var x: Dictionary = suite._base()
	x.suite = suite
	x.starting_cash = HospitalLedger.balance(x.world)
	var room: CommandResult = suite._rect(x,ROOM,[34,66],[2,2])
	x.after_room_cash = HospitalLedger.balance(x.world)
	var machine: CommandResult = suite._do(x,"build_facility",{"id":MACHINE,"definition_id":"core:M37","floor_id":1,"cell":[46,80]})
	var validation: String = x.world.validate(content)
	x.ok = room.accepted and machine.accepted and validation.is_empty()
	x.precondition = {"room":room.to_record(),"machine":machine.to_record(),"validation":validation}
	return x

func _required_facts() -> Dictionary:
	var x: Dictionary = _fixture()
	if not x.ok: return {"ok":false,"precondition":x.precondition}
	var original: Dictionary = x.world.freeze()
	var inventory_ids: Array = x.world.facts.inventory.build_items.keys()
	inventory_ids.sort()
	if inventory_ids.is_empty(): return {"ok":false,"precondition":"current starter gift inventory"}
	var gift: String = str(inventory_ids[0])
	var probes: Array = [
		{"collection":"rooms","id":ROOM,"field":"cells"},
		{"collection":"rooms","id":ROOM,"field":"wall_edges"},
		{"collection":"rooms","id":ROOM,"field":"paid_cost"},
		{"collection":"rooms","id":ROOM,"field":"ownership"},
		{"collection":"facilities","id":MACHINE,"field":"paid_cost"},
		{"collection":"facilities","id":MACHINE,"field":"ownership"},
		{"collection":"inventory","id":gift,"field":"paid_cost"},
		{"collection":"inventory","id":gift,"field":"ownership"}
	]
	var checks: Dictionary = {"production_input_current":true}
	var details: Array = []
	for probe: Dictionary in probes:
		var world: WorldState = WorldState.new(original.duplicate(true))
		var record: Dictionary = world.facts.inventory.build_items[probe.id] if probe.collection=="inventory" else world.facts[probe.collection][probe.id]
		record.erase(probe.field)
		var input: Dictionary = world.freeze()
		var building_error: String = BuildService.new(content).validate(world)
		var world_error: String = world.validate(content)
		var name: String = str(probe.collection)+"_"+str(probe.field)
		checks[name+"_rejected"] = not building_error.is_empty() and not world_error.is_empty()
		checks[name+"_readonly_no_backfill"] = input==world.freeze()
		details.append({"probe":probe,"building_error":building_error,"world_error":world_error})
	checks.original_facts_unchanged = x.world.freeze()==original
	return _result(checks,{"probes":details})

func _building_lifecycle() -> Dictionary:
	var x: Dictionary = _fixture()
	if not x.ok: return {"ok":false,"precondition":x.precondition}
	var checks: Dictionary = {}
	var wall_length: int = 2*2+2*2
	var expected_room_price: int = wall_length*int(content.balance.wall_cost_edge)+int(content.definition("doors","core:DR01").price)
	checks.rectangular_draft_current_wall_door_price = int(x.starting_cash)-int(x.after_room_cash)==expected_room_price and x.world.facts.rooms[ROOM].paid_cost==0
	var paid: int = int(x.world.facts.facilities[MACHINE].paid_cost)
	checks.current_purchase_price = paid==int(content.facility_definition("core:M37").price) and x.world.facts.facilities[MACHINE].ownership=="purchased"
	var before_move: int = HospitalLedger.balance(x.world)
	var rotated: CommandResult = x.suite._do(x,"build_rotate",{"target_id":ROOM,"turns":1})
	var moved: CommandResult = x.suite._do(x,"build_move",{"target_id":ROOM,"floor_id":1,"cell":[40,66]})
	checks.current_room_move_rotation = rotated.accepted and moved.accepted and x.world.facts.rooms[ROOM].origin==[40,66] and x.world.facts.rooms[ROOM].cells==[[40,66],[41,66],[40,67],[41,67]]
	checks.room_move_keeps_current_payment_facts = x.world.facts.rooms[ROOM].paid_cost==0 and x.world.facts.rooms[ROOM].ownership=="purchased" and HospitalLedger.balance(x.world)==before_move
	var before_failure: Dictionary = x.world.freeze()
	var failed: CommandResult = x.suite._do(x,"build_move",{"target_id":ROOM,"floor_id":1,"cell":[90,0]})
	checks.failed_move_atomic = not failed.accepted and x.world.freeze()==before_failure
	var stored: CommandResult = x.suite._do(x,"build_store",{"target_id":MACHINE})
	checks.same_physical_inventory = stored.accepted and not x.world.facts.facilities.has(MACHINE) and x.world.facts.inventory.build_items.has(MACHINE) and x.world.facts.inventory.build_items[MACHINE].paid_cost==paid and x.world.facts.inventory.build_items[MACHINE].ownership=="purchased"
	var frozen: Dictionary = x.world.freeze()
	var world: WorldState = WorldState.new(frozen.duplicate(true))
	var validation: String = world.validate(content)
	checks.inventory_current_dto_restore = validation.is_empty() and world.freeze()==frozen
	var restored: Dictionary = {"world":world,"builder":BuildService.new(content),"results":[],"checks":{}}
	var before_place: int = HospitalLedger.balance(world)
	var replaced: CommandResult = x.suite._do(restored,"build_facility",{"definition_id":"core:M37","inventory_id":MACHINE,"floor_id":1,"cell":[47,81]})
	checks.inventory_placement_same_identity_price = replaced.accepted and world.facts.facilities.has(MACHINE) and not world.facts.inventory.build_items.has(MACHINE) and world.facts.facilities[MACHINE].paid_cost==paid and world.facts.facilities[MACHINE].ownership=="purchased" and HospitalLedger.balance(world)==before_place
	var demolish: Dictionary = {"target_id":MACHINE,"command_id":"current_schema_demolish"}
	var removed: CommandResult = x.suite._do(restored,"build_demolish",demolish)
	var after_remove: Dictionary = world.freeze()
	var replay: CommandResult = x.suite._do(restored,"build_demolish",demolish)
	var refund: int = floori(float(paid)*float(content.balance.refund_unused))
	checks.current_unused_refund = removed.accepted and not world.facts.facilities.has(MACHINE) and HospitalLedger.balance(world)==before_place+refund
	checks.refund_replay_once = replay.accepted and replay.code=="duplicate" and world.freeze()==after_remove
	checks.final_current_dto_valid = world.validate(content).is_empty() and WorldState.new(world.freeze()).validate(content).is_empty()
	return _result(checks,{"original_commands":x.results,"restored_commands":restored.results,"restored_validation":validation,"wall_door_price":expected_room_price,"paid":paid,"refund":refund})

func _result(checks: Dictionary, details: Dictionary = {}) -> Dictionary:
	return {"ok":checks.values().all(func(value: Variant)->bool:return value==true),"checks":checks,"details":details}
