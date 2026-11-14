extends "res://tests/acceptance/floor_guidance.gd"

func run_current_desk_queue(database: HospitalContent, selected: Array = []) -> Dictionary:
	_content=database
	var cases: Dictionary={"DESK-CURRENT-INIT":_initialization,"DESK-CURRENT-RESTORE":_restore_queue,"DESK-CURRENT-REMOVE-RETURN":_remove_return}
	var rows: Array=[]
	for id: String in (cases.keys() if selected.is_empty() else selected):
		if not cases.has(id):return {"ok":false,"error":"unknown selector "+id}
		rows.append(cases[id].call())
	return {"ok":rows.all(func(row: Dictionary)->bool:return row.ok),"cases":rows}

func _initialization() -> Dictionary:
	var x: Dictionary=_base()
	var before: Dictionary=x.world.freeze()
	var checks: Dictionary={"fresh_no_desk_record":x.world.facts.floor_guidance.desks.is_empty(),"absent_query_empty_readonly":x.g._desk_queue(x.world,"not-a-desk").is_empty() and x.world.freeze()==before}
	x.g.dispatch(x.world)
	checks.new_desk_has_current_array=x.world.facts.floor_guidance.desks.guide.get("queue") is Array and x.world.facts.floor_guidance.desks.guide.queue.is_empty()
	checks.current_valid=x.world.validate(_content).is_empty()
	var current: Dictionary=x.world.freeze()
	var rejections: Array=[]
	for kind: String in ["missing","dictionary","text"]:
		var bad: WorldState=WorldState.new(current.duplicate(true))
		if kind=="missing":bad.facts.floor_guidance.desks.guide.erase("queue")
		elif kind=="dictionary":bad.facts.floor_guidance.desks.guide.queue={}
		else:bad.facts.floor_guidance.desks.guide.queue=""
		var bad_before: Dictionary=bad.freeze()
		var local: String=HospitalVisitQueues.validate_state(bad)
		var full: String=bad.validate(_content)
		x.g.ensure(bad)
		var rejected: bool=not local.is_empty() and not full.is_empty() and bad.freeze()==bad_before
		rejections.append({"kind":kind,"ok":rejected,"guidance_error":local,"world_error":full})
	checks.partial_current_records_rejected_readonly=rejections.all(func(row: Dictionary)->bool:return row.ok)
	checks.original_unchanged=x.world.freeze()==current
	_dispose(x)
	return {"case":"DESK-CURRENT-INIT","ok":_all_checks(checks),"checks":checks,"rejections":rejections}

func _blocked_boundary() -> Dictionary:
	# A blocked patient keeps the clinical ticket while leaving the desk free.
	var x: Dictionary=_base()
	# _base adds the current facilities after binding its services. Finish
	# their normal maintenance initialization before preserving this boundary.
	x.m.ensure(x.world)
	var visit: Dictionary=_visit(x,"blocked_current",[40,88])
	x.boundary_start=x.world.facts.actors[visit.actor_id].location.duplicate(true)
	var actual_ticks: int=0
	for tick: int in 900:
		_step(x)
		actual_ticks=tick+1
		var current: Dictionary=x.g.state(x.world,visit.id)
		if current.get("phase","")=="blocked_destination":
			var observed: Dictionary=_boundary_observation(x)
			if _all_checks(observed.required):break
	x.boundary_ticks=actual_ticks
	x.boundary=_boundary_observation(x)
	x.boundary_ok=_all_checks(x.boundary.required)
	return x

func _boundary_observation(x: Dictionary) -> Dictionary:
	var before: Dictionary=x.world.freeze()
	var visit: Dictionary=x.world.facts.visits.blocked_current
	var current: Dictionary=x.g.state(x.world,visit.id)
	var actor: Dictionary=x.world.facts.actors[visit.actor_id]
	var queue: Array=x.g._desk_queue(x.world,"guide").duplicate()
	var validation: String=x.world.validate(_content)
	var required: Dictionary={"blocked_destination":current.get("phase","")=="blocked_destination","desk_released":queue.is_empty() and not current.has("queue_seq") and not current.has("queue_desk_id"),"ticket_retained":current.get("ticket_id","")==visit.ticket_id and x.world.facts.tickets.has(visit.ticket_id),"actor_actually_walked":x.boundary_start!=actor.location,"world_valid":validation.is_empty(),"observation_readonly":x.world.freeze()==before}
	var additional: Dictionary={"guide_adaptation_absent":not x.world.facts.adaptations.has("guide"),"patient_move_absent":not x.world.facts.moves.has(visit.actor_id)}
	return {"tick":x.world.sim_tick,"required":required,"additional_exit_observations":additional,"row":current.duplicate(true),"patient":actor.duplicate(true),"all_actor_locations":_actor_locations(x.world),"moves":x.world.facts.moves.duplicate(true),"guide_adaptation":x.world.facts.adaptations.get("guide",{}).duplicate(true),"desk_record":x.world.facts.floor_guidance.desks.get("guide",{}).duplicate(true),"desk_queue":queue,"world_validation":validation}

func _actor_locations(world: WorldState) -> Dictionary:
	var result: Dictionary={}
	for id: String in world.facts.actors:result[id]=world.facts.actors[id].location.duplicate(true)
	return result

func _restore_queue() -> Dictionary:
	var x: Dictionary=_blocked_boundary()
	var checks: Dictionary={"real_blocked_queue_boundary":x.boundary_ok}
	var boundary: Dictionary=x.boundary
	var before: Dictionary=x.world.freeze()
	var ticks: int=x.boundary_ticks
	if not x.boundary_ok:
		var failed: Dictionary={"case":"DESK-CURRENT-RESTORE","ok":false,"checks":checks,"boundary":boundary,"ticks":ticks,"state":x.g.state(x.world,"blocked_current").duplicate(true),"validation":x.world.validate(_content)}
		_dispose(x)
		return failed
	var old_order: Array=x.g._desk_queue(x.world,"guide").duplicate()
	var world: WorldState=WorldState.new(before.duplicate(true))
	var restore_diffs: Dictionary={"copy":_restore_fact_differences(before,world.freeze())}
	checks.valid_before_binding=world.validate(_content).is_empty()
	restore_diffs.validation=_restore_fact_differences(before,world.freeze())
	if not checks.valid_before_binding:
		_dispose(x)
		return {"case":"DESK-CURRENT-RESTORE","ok":false,"checks":checks,"boundary":boundary,"restore_diffs":restore_diffs,"validation":world.validate(_content)}
	_dispose(x)
	x=_guide_bind(world)
	var rebound: Dictionary=x.world.freeze()
	restore_diffs.binding=_restore_fact_differences(before,rebound)
	checks.current_restore_exact=rebound==before
	var before_query: Dictionary=x.world.freeze()
	checks.array_keeps_real_order=x.g._desk_queue(x.world,"guide")==old_order
	var after_query: Dictionary=x.world.freeze()
	checks.queue_query_readonly=after_query==before_query
	restore_diffs.queue_query=_restore_fact_differences(before_query,after_query)
	_step(x)
	var row: Dictionary=x.g.state(x.world,"blocked_current")
	checks.wait_retained=x.g._desk_queue(x.world,"guide").is_empty() and not row.has("queue_seq") and row.ticket_id==before.floor_guidance.visits.blocked_current.ticket_id and x.world.validate(_content).is_empty()
	_dispose(x)
	return {"case":"DESK-CURRENT-RESTORE","ok":_all_checks(checks),"checks":checks,"boundary":boundary,"restore_diffs":restore_diffs,"actual_queue_ticks":ticks,"order":old_order}

func _remove_return() -> Dictionary:
	var x: Dictionary=_blocked_boundary()
	var checks: Dictionary={"real_blocked_queue_boundary":x.boundary_ok}
	var boundary: Dictionary=x.boundary
	var queue_ticks: int=x.boundary_ticks
	if not x.boundary_ok:
		var failed: Dictionary={"case":"DESK-CURRENT-REMOVE-RETURN","ok":false,"checks":checks,"boundary":boundary,"ticks":queue_ticks,"state":x.g.state(x.world,"blocked_current").duplicate(true),"validation":x.world.validate(_content)}
		_dispose(x)
		return failed
	var old_order: Array=x.g._desk_queue(x.world,"guide").duplicate()
	var ticket: String=x.g.state(x.world,"blocked_current").ticket_id
	var next_arrival: int=int(x.world.facts.floor_guidance.next_arrival)
	var original: Dictionary=x.world.facts.facilities.guide.duplicate(true)
	var build: BuildService=BuildService.new(_content,x.space)
	var stored: CommandResult
	var store_observations: Array=[]
	var store_rejections_atomic: bool=true
	var prior_rejection: String=""
	var wait_ticks: int=0
	var attempts: int=0
	for attempt: int in 300:
		var before_attempt: Dictionary=x.world.freeze()
		stored=build.execute(x.world,"build_store",{"target_id":"guide"})
		attempts=attempt+1
		var signature: String=stored.code+":"+stored.reason
		if stored.accepted or attempt==0 or attempt==299 or signature!=prior_rejection:
			store_observations.append({"attempt":attempts,"tick":x.world.sim_tick,"result":stored.to_record(),"boundary":_boundary_observation(x)})
		if stored.accepted:break
		store_rejections_atomic=store_rejections_atomic and x.world.freeze()==before_attempt
		prior_rejection=signature
		# The production store guard decides when bodies and reservations are
		# safe. Only actual movement and service advancement may release them.
		_step(x)
		wait_ticks+=1
	checks.store_rejections_atomic=store_rejections_atomic
	checks.actual_store=stored.accepted and x.world.facts.inventory.build_items.has("guide") and not x.world.facts.facilities.has("guide")
	if not checks.actual_store:
		var failed: Dictionary={"case":"DESK-CURRENT-REMOVE-RETURN","ok":false,"checks":checks,"boundary":boundary,"store":stored.to_record(),"store_observations":store_observations,"store_attempts":attempts,"actual_store_wait_ticks":wait_ticks,"queue_ticks":queue_ticks,"final_boundary":_boundary_observation(x),"same_id_return_chain":"not_reached_store_rejected"}
		_dispose(x)
		return failed
	var missing_ticks: int=0
	for tick: int in 30:
		_step(x)
		missing_ticks=tick+1
		if not x.world.facts.floor_guidance.desks.has("guide") and x.world.facts.floor_guidance.releases.is_empty():break
	var missing: Dictionary=x.world.freeze()
	var blocked: Dictionary=missing.floor_guidance.visits.blocked_current
	checks.absent_record_is_current_boundary=not missing.floor_guidance.desks.has("guide") and blocked.phase=="blocked_destination" and blocked.ticket_id==ticket and not blocked.has("queue_seq") and x.world.validate(_content).is_empty()
	var world: WorldState=WorldState.new(missing.duplicate(true))
	var restore_diffs: Dictionary={"copy":_restore_fact_differences(missing,world.freeze())}
	checks.absent_current_restore_valid=world.validate(_content).is_empty()
	restore_diffs.validation=_restore_fact_differences(missing,world.freeze())
	if not checks.absent_current_restore_valid:
		_dispose(x)
		return {"case":"DESK-CURRENT-REMOVE-RETURN","ok":false,"checks":checks,"boundary":boundary,"restore_diffs":restore_diffs,"validation":world.validate(_content)}
	_dispose(x)
	x=_guide_bind(world)
	var rebound: Dictionary=x.world.freeze()
	restore_diffs.binding=_restore_fact_differences(missing,rebound)
	checks.absent_current_restore_exact=rebound==missing
	var before_query: Dictionary=x.world.freeze()
	checks.absent_record_query_preserves_current_members=x.g._desk_queue(x.world,"guide")==old_order and x.world.freeze()==before_query
	restore_diffs.queue_query=_restore_fact_differences(before_query,x.world.freeze())
	build=BuildService.new(_content,x.space)
	var placed: CommandResult=build.execute(x.world,"build_facility",{"definition_id":original.definition_id,"inventory_id":"guide","floor_id":original.floor_id,"cell":original.cell.duplicate(),"rotation":original.rotation})
	checks.same_physical_id_returned=placed.accepted and x.world.facts.facilities.has("guide") and not x.world.facts.inventory.build_items.has("guide")
	if placed.accepted:
		x.g.dispatch(x.world)
		checks.recreated_record_has_current_queue=x.world.facts.floor_guidance.desks.guide.get("queue") is Array and x.g._desk_queue(x.world,"guide")==old_order
		checks.no_new_arrival_or_sequence=x.world.facts.floor_guidance.next_arrival==next_arrival and not x.g.state(x.world,"blocked_current").has("queue_seq") and x.world.facts.visits.blocked_current.ticket_id==ticket
		checks.current_world_valid=x.world.validate(_content).is_empty()
	else:
		checks.recreated_record_has_current_queue=false
		checks.no_new_arrival_or_sequence=false
		checks.current_world_valid=false
	var result: Dictionary={"case":"DESK-CURRENT-REMOVE-RETURN","ok":_all_checks(checks),"checks":checks,"boundary":boundary,"restore_diffs":restore_diffs,"store_observations":store_observations,"store_attempts":attempts,"actual_store_wait_ticks":wait_ticks,"actual_queue_ticks":queue_ticks,"actual_missing_ticks":missing_ticks,"original_order":old_order,"ticket_id":ticket,"store":stored.to_record(),"return":placed.to_record(),"state":x.g.state(x.world,"blocked_current").duplicate(true),"validation":x.world.validate(_content)}
	_dispose(x)
	return result

func _all_checks(checks: Dictionary) -> bool:
	return checks.values().all(func(value: Variant)->bool:return value==true)

func _restore_fact_differences(expected: Variant, actual: Variant, path: Array = []) -> Array:
	var result: Array=[]
	if typeof(expected)!=typeof(actual):
		return [{"path":path.duplicate(),"kind":"type","expected":_restore_fact_value(expected),"actual":_restore_fact_value(actual)}]
	if expected is Dictionary:
		for key: Variant in expected:
			var child: Array=path.duplicate()
			child.append(key)
			if not actual.has(key):result.append({"path":child,"kind":"missing","expected":_restore_fact_value(expected[key])})
			else:result.append_array(_restore_fact_differences(expected[key],actual[key],child))
		for key: Variant in actual:
			if expected.has(key):continue
			var child: Array=path.duplicate()
			child.append(key)
			result.append({"path":child,"kind":"added","actual":_restore_fact_value(actual[key])})
	elif expected is Array:
		for index: int in maxi(expected.size(),actual.size()):
			var child: Array=path.duplicate()
			child.append(index)
			if index>=actual.size():result.append({"path":child,"kind":"missing","expected":_restore_fact_value(expected[index])})
			elif index>=expected.size():result.append({"path":child,"kind":"added","actual":_restore_fact_value(actual[index])})
			else:result.append_array(_restore_fact_differences(expected[index],actual[index],child))
	elif expected!=actual:
		result.append({"path":path.duplicate(),"kind":"value","expected":_restore_fact_value(expected),"actual":_restore_fact_value(actual)})
	return result

func _restore_fact_value(value: Variant) -> Dictionary:
	return {"type":type_string(typeof(value)),"value":value,"literal":var_to_str(value)}
