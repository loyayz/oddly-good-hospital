extends RefCounted

const ROOM_PAYLOAD: Dictionary = {"floor_id":1,"room_type_id":"core:gp","origin":[34,66],"size":[4,4]}

func replay(content: HospitalContent) -> Dictionary:
	var x: Dictionary = _fixture(content)
	var before_build: Dictionary = x.world.freeze()
	var built: CommandResult = x.session.submit(x.command)
	var first: Dictionary = _result_record(built)
	var after_build: Dictionary = x.world.freeze()
	var stored: Dictionary = x.sim.receipt(x.command.id)
	var checks: Dictionary = {
		"accepted_current_record":built.accepted and built.code=="applied" and built.reason.is_empty() and not built.changed_ids.is_empty() and _complete(stored,x.command,first,0),
		"one_room_and_payment":after_build.rooms.size()==before_build.rooms.size()+1 and after_build.build_transactions.size()==1 and after_build.ledger.entries.size()==before_build.ledger.entries.size()+1 and after_build.entity_next>before_build.entity_next,
		"revision_published":built.new_revision==x.world.revision and built.new_revision>int(before_build.world_revision),
		"paused":x.world.sim_tick==0,
		"immediate_replay":_replay_unchanged(x.sim,x.command,first,after_build,stored)
	}
	if after_build.build_transactions.size()==1:
		var transaction_id: String = str(after_build.build_transactions.keys()[0])
		var transaction: Dictionary = after_build.build_transactions[transaction_id]
		checks.changed_entities = built.changed_ids==transaction.changed_ids+[transaction_id] and int(transaction.amount)<0
	else:
		checks.changed_entities = false
	var note: GameCommand = _note_command(x.world,"later_note")
	var advanced: CommandResult = x.session.submit(note)
	var after_advance: Dictionary = x.world.freeze()
	checks.independent_command_advances = advanced.accepted and advanced.code=="applied" and advanced.changed_ids.is_empty() and x.world.revision>built.new_revision and after_advance.economy.saving_note=="回执边界" and after_advance.economy.saving_target_amount==6000
	checks.note_keeps_entities_and_payment = after_advance.rooms==after_build.rooms and after_advance.ledger==after_build.ledger and after_advance.entity_next==after_build.entity_next
	checks.empty_changes_record = _complete(x.sim.receipt(note.id),note,_result_record(advanced),0)
	checks.replay_after_revision = _replay_unchanged(x.sim,x.command,first,after_advance,stored)
	checks.note_replay = _replay_unchanged(x.sim,note,_result_record(advanced),after_advance,x.sim.receipt(note.id))
	var restored: WorldState = WorldState.new(after_advance.duplicate(true))
	checks.valid_before_restore = restored.validate(content).is_empty()
	if checks.valid_before_restore:
		var second: HospitalSimulation = HospitalSimulation.new(restored,content)
		checks.restore_keeps_facts = restored.freeze()==after_advance
		checks.restored_first_revision = _replay_unchanged(second,x.command,first,after_advance,stored) and first.new_revision<restored.revision
		checks.restored_empty_changes = _replay_unchanged(second,note,_result_record(advanced),after_advance,x.sim.receipt(note.id))
		second.dispose()
	else:
		checks.restore_keeps_facts = false
		checks.restored_first_revision = false
		checks.restored_empty_changes = false
	var rejected: Dictionary = _runtime_rejection(content)
	checks.runtime_rejection = rejected.ok
	x.sim.dispose()
	return {"ok":_all(checks),"checks":checks,"first_result":first,"advanced_revision":after_advance.world_revision,"runtime_rejection":rejected}

func conflicts(content: HospitalContent) -> Dictionary:
	var x: Dictionary = _fixture(content)
	var built: CommandResult = x.session.submit(x.command)
	var first: Dictionary = _result_record(built)
	var advanced: CommandResult = x.session.submit(_note_command(x.world,"later_note"))
	var frozen: Dictionary = x.world.freeze()
	var original: Dictionary = x.sim.receipt(x.command.id)
	var checks: Dictionary = {"accepted_boundary":built.accepted and advanced.accepted and first.new_revision<x.world.revision,"valid_current_freeze":x.world.validate(content).is_empty()}
	var rows: Array = []
	rows.append(_conflicts_at(x.sim,x.command,first,original,"current"))
	var restored: WorldState = WorldState.new(frozen.duplicate(true))
	if restored.validate(content).is_empty():
		var second: HospitalSimulation = HospitalSimulation.new(restored,content)
		checks.restore_keeps_facts = restored.freeze()==frozen
		rows.append(_conflicts_at(second,x.command,first,original,"restored"))
		second.dispose()
	else:
		checks.restore_keeps_facts = false
	for row: Dictionary in rows:
		checks[row.label] = row.ok
	checks.both_boundaries = rows.size()==2
	x.sim.dispose()
	return {"ok":_all(checks),"checks":checks,"rows":rows}

func schema(content: HospitalContent) -> Dictionary:
	var x: Dictionary = _fixture(content)
	var built: CommandResult = x.session.submit(x.command)
	var note: GameCommand = _note_command(x.world,"empty_changes")
	var noted: CommandResult = x.session.submit(note)
	var frozen: Dictionary = x.world.freeze()
	var manifest: Dictionary = _manifest(x.world)
	var store: HospitalSnapshots = HospitalSnapshots.new(content,null)
	var good: WorldState = WorldState.new(frozen.duplicate(true))
	var good_before: Dictionary = good.freeze()
	var good_reason: String = good.validate(content)
	var good_dto: Dictionary = frozen.duplicate(true)
	var good_loaded: Dictionary = store._validate_world(good_dto,manifest)
	var checks: Dictionary = {
		"real_current_input":built.accepted and noted.accepted and built.changed_ids.size()>0 and noted.changed_ids.is_empty(),
		"current_world_readonly":good_reason.is_empty() and good.freeze()==good_before,
		"current_store_readonly":good_loaded.ok and good_loaded.world.freeze()==frozen and good_dto==frozen and manifest==_manifest(x.world)
	}
	var variants: Array = []
	for field: String in ["accepted","reason","tick","code","changed_ids","new_revision","command"]:
		variants.append({"label":"missing_"+field,"path":[field],"erase":true})
	var wrong_types: Dictionary = {"accepted":1,"reason":7,"tick":0.5,"code":7,"changed_ids":{},"new_revision":0.5,"command":[]}
	for field: String in wrong_types:
		variants.append({"label":"type_"+field,"path":[field],"value":wrong_types[field]})
	variants.append_array([
		{"label":"negative_tick","path":["tick"],"value":-1},
		{"label":"negative_revision","path":["new_revision"],"value":-1},
		{"label":"future_revision","path":["new_revision"],"value":int(frozen.world_revision)+1},
		{"label":"changed_id_type","path":["changed_ids"],"value":[7]},
		{"label":"other_hospital","path":["command","hospital_id"],"value":"other-hospital"},
		{"label":"empty_receipt_id","key":""},
		{"label":"typed_receipt_id","key":7},
		{"label":"receipt_type","receipt":[]}
	])
	for field: String in ["hospital_id","kind","typed_payload"]:
		variants.append({"label":"identity_missing_"+field,"path":["command",field],"erase":true})
		variants.append({"label":"identity_type_"+field,"path":["command",field],"value":[] if field=="typed_payload" else 7})
	var rows: Array = []
	for variant: Dictionary in variants:
		var bad: Dictionary = _bad_dto(frozen,x.command.id,variant)
		var world_dto: Dictionary = bad.duplicate(true)
		var bad_world: WorldState = WorldState.new(world_dto)
		var reason: String = bad_world.validate(content)
		var store_dto: Dictionary = bad.duplicate(true)
		var manifest_before: Dictionary = manifest.duplicate(true)
		var loaded: Dictionary = store._validate_world(store_dto,manifest)
		var row: Dictionary = {"label":variant.label,"world_rejected":not reason.is_empty(),"world_readonly":world_dto==bad and bad_world.freeze()==bad,"store_rejected":not loaded.ok and not loaded.has("world"),"store_readonly":store_dto==bad and manifest==manifest_before,"world_error":reason,"store_error":loaded.get("error","")}
		row.ok = row.world_rejected and row.world_readonly and row.store_rejected and row.store_readonly and not str(row.store_error).is_empty()
		rows.append(row)
		checks[variant.label] = row.ok
	checks.independent_variants = rows.size()==28
	checks.original_unchanged = x.world.freeze()==frozen
	x.sim.dispose()
	return {"ok":_all(checks),"checks":checks,"rows":rows,"input_revision":frozen.world_revision}

func _fixture(content: HospitalContent) -> Dictionary:
	var world: WorldState = HospitalFactory.create(HospitalSnapshots.uuid(),"当前命令回执",false,content)
	var sim: HospitalSimulation = HospitalSimulation.new(world,content)
	var session: GameSession = GameSession.new(sim,"current")
	var command: GameCommand = GameCommand.new("room",world.hospital_id,world.revision,"build_room",BusinessPayload.new(ROOM_PAYLOAD.duplicate(true)),"current")
	return {"world":world,"sim":sim,"session":session,"command":command}

func _note_command(world: WorldState, id: String) -> GameCommand:
	return GameCommand.new(id,world.hospital_id,world.revision,"finance_note",BusinessPayload.new({"text":"回执边界","target_amount":6000}),"current")

func _result_record(result: CommandResult) -> Dictionary:
	return {"accepted":result.accepted,"code":result.code,"reason":result.reason,"changed_ids":result.changed_ids.duplicate(),"new_revision":result.new_revision}

func _complete(record: Dictionary, command: GameCommand, result: Dictionary, tick: int) -> bool:
	var expected: Dictionary = result.duplicate(true)
	expected.tick = tick
	expected.command = {"hospital_id":command.hospital_id,"kind":command.kind,"typed_payload":command.typed_payload.to_record()}
	return record==expected and result==CommandResult.from_record(record).to_record()

func _replay_unchanged(sim: HospitalSimulation, command: GameCommand, first: Dictionary, frozen: Dictionary, original: Dictionary) -> bool:
	var replayed: CommandResult = sim.apply(command)
	return _result_record(replayed)==first and sim.world.freeze()==frozen and sim.receipt(command.id)==original

func _conflicts_at(sim: HospitalSimulation, command: GameCommand, first: Dictionary, original: Dictionary, label: String) -> Dictionary:
	var before: Dictionary = sim.world.freeze()
	var changed_payload: Dictionary = ROOM_PAYLOAD.duplicate(true)
	changed_payload.origin = [44,66]
	var conflicts: Array[GameCommand] = [
		GameCommand.new(command.id,sim.world.hospital_id,sim.world.revision,"build_room",BusinessPayload.new(changed_payload),"current"),
		GameCommand.new(command.id,sim.world.hospital_id,sim.world.revision,"finance_note",BusinessPayload.new({"text":"另一操作","target_amount":6000}),"current")
	]
	var rows: Array = []
	for conflict_command: GameCommand in conflicts:
		var conflict: CommandResult = sim.apply(conflict_command)
		rows.append({"kind":conflict_command.kind,"ok":not conflict.accepted and conflict.code=="command_id_conflict" and not conflict.reason.is_empty() and conflict.changed_ids.is_empty() and conflict.new_revision==int(before.world_revision) and sim.world.freeze()==before and sim.receipt(command.id)==original})
	var ok: bool = _replay_unchanged(sim,command,first,before,original)
	for row: Dictionary in rows:
		ok = ok and row.ok
	return {"label":label,"ok":ok,"conflicts":rows}

func _runtime_rejection(content: HospitalContent) -> Dictionary:
	var x: Dictionary = _fixture(content)
	var payload: Dictionary = ROOM_PAYLOAD.duplicate(true)
	payload.origin = [0,0]
	var rejected_command: GameCommand = GameCommand.new("rejected_room",x.world.hospital_id,x.world.revision,"build_room",BusinessPayload.new(payload),"current")
	var before: Dictionary = x.world.freeze()
	var rejected: CommandResult = x.session.submit(rejected_command)
	var first: Dictionary = _result_record(rejected)
	var original: Dictionary = x.sim.receipt(rejected_command.id)
	var checks: Dictionary = {"rejected_atomically":not rejected.accepted and rejected.code=="build_blocked" and not rejected.reason.is_empty() and rejected.changed_ids.is_empty() and rejected.new_revision==int(before.world_revision) and x.world.freeze()==before,"runtime_only":not x.world.facts.command_receipts.has(rejected_command.id),"complete_record":_complete(original,rejected_command,first,0),"immediate_replay":_replay_unchanged(x.sim,rejected_command,first,before,original)}
	var note: CommandResult = x.session.submit(_note_command(x.world,"after_rejection"))
	var advanced: Dictionary = x.world.freeze()
	checks.advanced = note.accepted and x.world.revision>rejected.new_revision
	checks.original_rejection_replayed = _replay_unchanged(x.sim,rejected_command,first,advanced,original)
	var changed: CommandResult = x.sim.apply(GameCommand.new(rejected_command.id,x.world.hospital_id,x.world.revision,"finance_note",BusinessPayload.new({"text":"另一操作","target_amount":1}),"current"))
	checks.conflict_keeps_rejection = not changed.accepted and changed.code=="command_id_conflict" and x.sim.receipt(rejected_command.id)==original and x.world.freeze()==advanced
	checks.replay_after_conflict = _replay_unchanged(x.sim,rejected_command,first,advanced,original)
	x.sim.dispose()
	return {"ok":_all(checks),"checks":checks,"first_result":first,"advanced_revision":advanced.world_revision}

func _manifest(world: WorldState) -> Dictionary:
	return {"hospital_id":world.hospital_id,"sim_tick":world.sim_tick,"world_revision":world.revision,"display_summary":{"display_name":world.facts.display_name,"mode":world.facts.mode,"present_actor_count":world.present_actor_count()}}

func _bad_dto(frozen: Dictionary, command_id: String, variant: Dictionary) -> Dictionary:
	var bad: Dictionary = frozen.duplicate(true)
	var record: Dictionary = bad.command_receipts[command_id]
	if variant.has("key"):
		bad.command_receipts.erase(command_id)
		bad.command_receipts[variant.key] = record
	elif variant.has("receipt"):
		bad.command_receipts[command_id] = variant.receipt
	else:
		var owner: Dictionary = record
		var path: Array = variant.path
		for index: int in path.size()-1:
			owner = owner[path[index]]
		if variant.get("erase",false):
			owner.erase(path[-1])
		else:
			owner[path[-1]] = variant.value
	return bad

func _all(checks: Dictionary) -> bool:
	for value: Variant in checks.values():
		if value!=true:
			return false
	return true
