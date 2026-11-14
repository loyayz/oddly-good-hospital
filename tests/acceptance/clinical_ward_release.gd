extends RefCounted

func _overlap(c: Dictionary) -> Array:
	var bodies: Array = []
	for id: String in c.world.facts.actors:
		var actor: Dictionary = c.world.facts.actors[id]
		if actor.location.kind=="floor": bodies.append({"id":id,"floor":actor.location.floor_id,"body":c.sim.space.body_rectangle(actor)})
	for i: int in bodies.size():
		for j: int in range(i+1,bodies.size()):
			if bodies[i].floor==bodies[j].floor and bodies[i].body.intersects(bodies[j].body,false): return [bodies[i].id,bodies[j].id]
	return []

func _clear_buffer(c: Dictionary, reservation: Dictionary) -> bool:
	var actor: Dictionary = c.world.facts.actors.clin_cover
	if actor.location.kind!="floor": return false
	for region: Array in reservation.regions:
		if c.sim.space.body_rectangle(actor).intersects(Rect2(region[0],region[1],region[2],region[3]).grow(1.0),false): return false
	return true

func _restore(c: Dictionary, content: HospitalContent) -> Dictionary:
	var facts: Dictionary = c.world.freeze()
	var encoder:=HospitalJsonStream.new()
	var path: String="user://clinical-ward-release.json"
	if not encoder.encode(path,facts,func(_bytes: int)->bool:return true): return {"ok":false,"error":encoder.error}
	var decoder:=HospitalJsonStream.new()
	var decoded: Dictionary=decoder.decode(path,encoder.bytes,encoder.digest,func(_bytes: int)->bool:return true)
	if not decoded.ok: return {"ok":false,"error":decoder.error}
	var restored:=WorldState.new(decoded.value)
	var validation: String=restored.validate(content)
	if restored.freeze()!=facts or not validation.is_empty(): return {"ok":false,"error":validation,"exact":restored.freeze()==facts}
	c.sim.dispose()
	c.world = restored
	c.sim = HospitalSimulation.new(c.world,content)
	var bound_exact: bool = c.world.freeze()==facts
	return {"ok":bound_exact,"stream_exact":true,"binding_exact":bound_exact,"validation":validation,"location":c.world.facts.actors.clin_cover.location.duplicate(true),"release":c.world.facts.staff.clin_cover.get("clinical_release",{}).duplicate(true),"move":c.world.facts.moves.get("clin_cover",{}).duplicate(true)}

func _run(t, fixture, mode: String) -> Dictionary:
	var c: Dictionary = fixture._copy("ward_after_care")
	var content: HospitalContent = fixture._content
	var w: WorldState = c.world
	var bed_id: String = str(w.facts.ward_stays.values()[0].bed_id)
	var reservation: Dictionary = w.facts.adaptations[bed_id].duplicate(true)
	var original_other: Dictionary = w.facts.actors.clin_or_nurse.duplicate(true)
	var original_schedule: Array = w.facts.staff.clin_cover.schedule.duplicate(true)
	var before: Dictionary = w.facts.actors.clin_cover.location.duplicate(true)
	var r: Dictionary = {"mode":mode,"initial_tick":w.sim_tick,"initial_validation":w.validate(content),"errors":[],"moved":false,"restored":false,"held_when_blocked":true}
	var blockers: Array = []
	# Completed care produced both this typed obligation and its real Move.
	# Every flow preserves those owners until the production dispatcher releases them.
	r.initial_release = w.facts.staff.clin_cover.get("clinical_release",{}).duplicate(true)
	r.initial_move = w.facts.moves.get("clin_cover",{}).duplicate(true)
	r.current_release_kind = r.initial_release.get("ward",false)==true and r.initial_release.get("facility_id","")==bed_id and r.initial_release.get("visit_id","")==c.visit_id
	r.current_move_matches = not r.initial_move.is_empty() and not r.initial_move.has("convoy") and r.initial_move.get("members",[]).size()<=1 and int(r.initial_move.get("target_floor",-1))==int(r.initial_release.get("target_floor",-2)) and r.initial_move.get("target_cell",[])==r.initial_release.get("target_cell",[])
	var original_parking: Array = r.initial_release.get("target_cell",[]).duplicate()
	if mode=="normal": r.schema_guards = _schema_guards(w,content)
	if mode=="queued_training":
		r.training = c.sim.apply(GameCommand.new("ward-release-course",w.hospital_id,w.revision,"train_staff",BusinessPayload.new({"staff_id":"clin_cover","track":"care","queue_without_desk":true}))).to_record()
		r.training_job = w.facts.staff.clin_cover.training_job_id
		if not str(r.training_job).is_empty(): r.training_remaining=w.facts.training_jobs[r.training_job].remaining_work_milli
	if mode=="leave_wait_safe":
		r.leave = c.sim.apply(GameCommand.new("ward-release-leave",w.hospital_id,w.revision,"plan_leave",BusinessPayload.new({"staff_id":"clin_cover","days":1,"start":"now"}))).to_record()
	if mode=="no_safe_parking":
		r.cancelled_ground = c.sim.space.cancel_ground_move(w,"clin_cover")
		var ward: Dictionary = w.facts.rooms.clin_ward
		var actor: Dictionary = w.facts.actors.clin_cover
		for y: int in range(int(ward.origin[1]),int(ward.origin[1])+int(ward.size[1])):
			for x: int in range(int(ward.origin[0]),int(ward.origin[0])+int(ward.size[0])):
				var body: Rect2 = c.sim.space._actor_rect(actor,Vector2(x,y))
				var clear: bool = c.sim.space.static_reason(w,actor,1,Vector2i(x,y)).is_empty() and c.sim.space._dynamic_clear(w,"clin_cover",1,body)
				for region: Array in reservation.regions: clear=clear and not body.intersects(Rect2(region[0],region[1],region[2],region[3]).grow(1.0),false)
				if clear: blockers.append([x,y])
		w.facts.floors.overrides["1"].blocked.append_array(blockers)
		w.touch(); c.sim.space.finish_boundary(w)
		r.blockers = blockers.size()
		r.blocked_validation = w.validate(content)
	if mode=="repeated_exit":
		var held: Dictionary = w.facts.staff.clin_cover.clinical_release.duplicate(true)
		var move: Dictionary = w.facts.moves.get("clin_cover",{}).duplicate(true)
		c.sim.clinic._release_ward_operator(w,w.facts.ward_stays.values()[0],"clin_cover")
		c.sim.clinic._release_ward_operator(w,w.facts.ward_stays.values()[0],"clin_cover")
		r.same_target = w.facts.staff.clin_cover.clinical_release.get("target_cell",[])==held.get("target_cell",[])
		r.same_move = w.facts.moves.get("clin_cover",{})==move
	r.other_unchanged = w.facts.actors.clin_or_nurse==original_other
	var release_seen: bool = w.facts.staff.clin_cover.has("clinical_release")
	var changed_target: bool = false
	var blocked_retry: int = -1
	r.last_parking_target=[]
	r.release_owner_kept=true
	for i: int in 400:
		if mode=="no_safe_parking" and i==20:
			for cell: Array in blockers: w.facts.floors.overrides["1"].blocked.erase(cell)
			w.touch();c.sim.space.finish_boundary(w)
		var tick: int = w.sim_tick
		var result: TickResult = c.sim.step()
		if result==null or w.sim_tick!=tick+1:
			r.errors.append({"incomplete_step":tick,"actual_tick":w.sim_tick});break
		r.moved = r.moved or w.facts.actors.clin_cover.location!=before
		var overlap: Array = _overlap(c)
		if not overlap.is_empty(): r.errors.append({"overlap":overlap,"tick":w.sim_tick});break
		var invalid: String = w.validate(content)
		if not invalid.is_empty(): r.errors.append({"validation":invalid,"tick":w.sim_tick});break
		var release: Dictionary = w.facts.staff.clin_cover.get("clinical_release",{})
		if not release.is_empty(): r.release_owner_kept=r.release_owner_kept and release.facility_id==bed_id and release.visit_id==c.visit_id
		if not release.is_empty() and release.has("target_cell"): r.last_parking_target=release.target_cell.duplicate()
		changed_target = changed_target or not original_parking.is_empty() and not release.is_empty() and release.get("target_cell",original_parking)!=original_parking
		if mode=="no_safe_parking" and i<20:
			var retry: int = int(release.get("retry_tick",-1))
			if i==0: blocked_retry = retry
			r.held_when_blocked = r.held_when_blocked and not release.is_empty() and not _clear_buffer(c,reservation) and retry==blocked_retry and retry>w.sim_tick
		if not r.restored and mode=="current_restore" and r.moved and not release.is_empty() and w.facts.moves.has("clin_cover"):
			r.restore_boundary = {"tick":w.sim_tick,"location":w.facts.actors.clin_cover.location.duplicate(true),"release":release.duplicate(true),"move":w.facts.moves.clin_cover.duplicate(true)}
			r.restore=_restore(c,content);w=c.world;r.restored=r.restore.ok
			if not r.restored: r.errors.append({"restore":r.restore});break
		if release_seen and release.is_empty() and (mode=="leave_wait_safe" or not w.facts.moves.has("clin_cover")):
			r.completed = true;r.final_tick=w.sim_tick;r.clear_buffer=_clear_buffer(c,reservation);break
		if i%100==99: await t.process_frame
	r.final_location = w.facts.actors.clin_cover.location.duplicate(true)
	r.final_release=w.facts.staff.clin_cover.get("clinical_release",{}).duplicate(true)
	r.final_move=w.facts.moves.get("clin_cover",{}).duplicate(true)
	r.other_final_location=w.facts.actors.clin_or_nurse.location.duplicate(true)
	r.schedule_unchanged = w.facts.staff.clin_cover.schedule==original_schedule
	r.changed_target = changed_target
	r.final_validation = w.validate(content)
	r.passed = r.current_release_kind and r.current_move_matches and r.initial_validation.is_empty() and r.errors.is_empty() and r.moved and r.get("completed",false) and r.get("clear_buffer",false) and r.schedule_unchanged and r.release_owner_kept and r.held_when_blocked and r.final_validation.is_empty()
	if mode!="leave_wait_safe": r.passed=r.passed and r.other_unchanged
	if mode=="repeated_exit": r.passed=r.passed and r.same_target and r.same_move
	if mode=="current_restore": r.passed=r.passed and r.restored
	if mode=="leave_wait_safe": r.passed=r.passed and r.leave.accepted
	if mode=="queued_training":
		r.training_preserved = not str(r.training_job).is_empty() and w.facts.staff.clin_cover.training_job_id==r.training_job and w.facts.training_jobs[r.training_job].remaining_work_milli==r.training_remaining
		r.passed=r.passed and r.training.accepted and r.training_preserved
	if mode=="no_safe_parking": r.passed=r.passed and r.cancelled_ground and r.blockers>0 and r.blocked_validation.is_empty()
	if mode=="normal": r.passed=r.passed and r.schema_guards.ok
	c.sim.dispose()
	return r

# Independent legal-world copies exercise shape validation only, not movement.
func _schema_guards(world: WorldState, content: HospitalContent) -> Dictionary:
	var source: Dictionary = world.freeze()
	var release: Dictionary = world.facts.staff.clin_cover.get("clinical_release",{})
	var checks: Dictionary = {"current_valid":world.validate(content).is_empty(),"actual_typed_parking":release.get("ward",false)==true and release.has("target_floor") and release.has("target_cell")}
	if not checks.actual_typed_parking: return {"ok":false,"checks":checks,"release":release.duplicate(true)}
	var rows: Dictionary = {}
	for field: String in ["ward","target_floor","target_cell"]:
		var row: Dictionary = release.duplicate(true)
		row.erase(field)
		rows["missing_"+field] = {"release":row,"valid":false}
	var wrong_kinds: Dictionary = {"null":null,"text":"ward","integer":1,"array":[],"dictionary":{},"false_with_target":false}
	for name: String in wrong_kinds:
		var row: Dictionary = release.duplicate(true)
		row.ward = wrong_kinds[name]
		rows["ward_"+name] = {"release":row,"valid":false}
	for value: Variant in [0,-1,0.5,"1"]:
		var row: Dictionary = release.duplicate(true)
		row.target_floor = value
		rows["floor_"+str(value)+"_"+str(typeof(value))] = {"release":row,"valid":false}
	for value: Variant in [null,[],[0],[0,0,0],["invalid",0]]:
		var row: Dictionary = release.duplicate(true)
		row.target_cell = value
		rows["cell_"+str(value)] = {"release":row,"valid":false}
	var generic: Dictionary = {"facility_id":release.facility_id,"visit_id":release.visit_id,"phase":"seek","reason":""}
	rows.current_generic_eq05 = {"release":generic,"valid":true}
	var pending: Dictionary = generic.duplicate(true)
	pending.ward = true
	rows.pending_ward = {"release":pending,"valid":true}
	var numeric: Dictionary = release.duplicate(true)
	numeric.target_floor = float(numeric.target_floor)
	numeric.target_cell = [float(numeric.target_cell[0]),float(numeric.target_cell[1])]
	rows.current_numeric_coordinates = {"release":numeric,"valid":true}
	var other_facility: String = ""
	for id: String in source.facilities:
		if source.facilities[id].definition_id!="core:EQ05": other_facility=id;break
	checks.non_bed_fixture = not other_facility.is_empty()
	var non_bed: Dictionary = release.duplicate(true)
	non_bed.facility_id = other_facility
	rows.ward_requires_bed = {"release":non_bed,"valid":false}
	var results: Dictionary = {}
	for name: String in rows:
		var copy: WorldState = WorldState.new(source.duplicate(true))
		copy.facts.staff.clin_cover.clinical_release = rows[name].release.duplicate(true)
		var before: Dictionary = copy.freeze()
		var error: String = copy.validate(content)
		checks[name] = error.is_empty()==bool(rows[name].valid) and copy.freeze()==before
		results[name] = {"expected_valid":rows[name].valid,"error":error,"readonly":copy.freeze()==before}
	checks.source_readonly = world.freeze()==source
	return {"ok":not checks.values().has(false),"checks":checks,"results":results}

func run_case(t, fixture) -> void:
	var results: Dictionary = {}
	var passed: bool = true
	for mode: String in ["normal","current_restore","leave_wait_safe","no_safe_parking","queued_training","repeated_exit"]:
		results[mode] = await _run(t,fixture,mode)
		passed = passed and results[mode].passed
	t.check("CLIN-37",passed,results)
