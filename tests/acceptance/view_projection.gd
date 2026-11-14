extends "res://tests/acceptance/clinical_fixtures.gd"

func run(t, content: HospitalContent) -> void:
	_content = content
	_cache = t.checkpoints(content,"res://tests/acceptance/clinical_fixtures.gd",self)
	var started: int = Time.get_ticks_msec()
	var ready: bool = await _ensure_boundary(t,"gp_started") and await _ensure_boundary(t,"outpatient_started")
	t.preparation_elapsed(started)
	if not ready:
		t.check("CORE-48",false,{"fixture_prerequisites":_fixture_failures})
		_dispose_simulations()
		return
	var view: HospitalView = HospitalView.new(content)
	var valid: bool = true
	var observations: Array = []
	for boundary: String in ["gp_started","outpatient_started"]:
		var c: Dictionary = _copy(boundary)
		view.world = c.world
		var validation: String = c.world.validate(content)
		var before: Dictionary = c.world.freeze()
		var patient_id: String = _visit(c).actor_id
		var active: Dictionary = _session(c,"gp" if boundary=="gp_started" else "outpatient")
		var expected: String = "sit" if boundary=="outpatient_started" else "symptom"
		var patient_pose: Dictionary = view._pose(patient_id)
		var checks: Dictionary = {"patient":patient_pose.name==expected,"session_present":not active.is_empty()}
		for staff_id: String in active.get("staff_ids",[]):
			var staff_pose: String = "sit" if c.world.facts.actors[staff_id].posture=="seated" else "work"
			checks["worker_"+staff_id] = view._pose(staff_id).name==staff_pose
		view.low_motion = true
		for actor_id: String in c.world.facts.actors:
			checks["reduced_motion_"+actor_id] = view._pose(actor_id)=={"name":"low_motion","time":0.5}
		view.low_motion = false
		checks.readonly = c.world.freeze()==before
		for tick: int in 13: _tick(c)
		before = c.world.freeze()
		var current: Dictionary = view._pose(patient_id)
		checks.after_progress = current.name==expected and (current.time==0.5 if expected=="sit" else is_equal_approx(current.time,fmod(float(c.world.sim_tick)*WorldState.TICK_SECONDS,1.0)))
		checks.readonly = checks.readonly and c.world.freeze()==before
		valid = valid and validation.is_empty() and c.world.validate(content).is_empty() and not checks.values().has(false)
		observations.append({"boundary":boundary,"checks":checks,"actual_patient_pose":patient_pose})
	view.free()
	_dispose_simulations()
	t.check("CORE-48",valid,{"observations":observations})
