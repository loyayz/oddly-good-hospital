extends "res://tests/acceptance/staff_fixtures.gd"

func run(t, database: HospitalContent) -> void:
	_content = database
	var x: Dictionary = _fixture({"doctor":"doctor","nurse":"nurse"})
	var checks: Dictionary = {}
	x.s.boundaries(x.world)
	x.w.boundaries(x.world)
	var revision: int = x.world.fact_revision("staff_availability")
	x.s.boundaries(x.world)
	x.w.boundaries(x.world)
	checks.stable_boundaries = revision==x.world.fact_revision("staff_availability")
	var guide: HospitalVisitQueues = HospitalVisitQueues.new(database,x.space)
	guide.clinic = x.c
	guide._refresh_destinations(x.world,1)
	var destinations: Dictionary = guide._destination_views[1]
	var doctor: Dictionary = x.world.facts.staff.doctor
	doctor.energy = 50.0
	doctor.fatigue = 50.0
	var vitals: int = x.world.fact_revision("staff_vitals")
	for tick: int in 10:
		x.world.facts.sim_tick += 1
		x.w.advance(x.world,{"doctor":true})
	guide._refresh_destinations(x.world,1)
	checks.exact_integration = _near(doctor.energy,49.92) and _near(doctor.fatigue,50.015)
	checks.vitals_published = x.world.fact_revision("staff_vitals")>vitals
	checks.stable_eligibility = revision==x.world.fact_revision("staff_availability") and x.c._can_start(x.world,doctor) and is_same(destinations,guide._destination_views[1])
	doctor.energy = 15.001
	doctor.fatigue = 50.0
	x.w._integral(x.world,doctor,-0.08,0.0,0.0)
	checks.energy_stops_work = doctor.energy<15.0 and not x.c._can_start(x.world,doctor) and x.world.fact_revision("staff_availability")>revision
	revision = x.world.fact_revision("staff_availability")
	doctor.energy = 15.0
	x.w._integral(x.world,doctor,0.0,0.0,0.0)
	checks.energy_equal_still_stopped = not x.c._can_start(x.world,doctor) and revision==x.world.fact_revision("staff_availability")
	x.w._integral(x.world,doctor,1.0,0.0,0.0)
	checks.energy_recovers_work = x.c._can_start(x.world,doctor) and x.world.fact_revision("staff_availability")>revision
	revision = x.world.fact_revision("staff_availability")
	doctor.fatigue = 89.999
	x.w._integral(x.world,doctor,0.0,0.015,0.0)
	checks.fatigue_stops_work = not x.c._can_start(x.world,doctor) and x.world.fact_revision("staff_availability")>revision
	doctor.departed = true
	x.s.boundaries(x.world)
	revision = x.world.fact_revision("staff_availability")
	x.s.boundaries(x.world)
	x.w.boundaries(x.world)
	checks.departed_stays_blocked = not doctor.on_shift and doctor.block_new_work and revision==x.world.fact_revision("staff_availability")
	t.check("STAFF-79",not false in checks.values(),checks)

func run_lifecycle(t, database: HospitalContent) -> void:
	_content = database
	var checks: Dictionary = {}
	var world: WorldState = HospitalFactory.create(HospitalSnapshots.uuid(),"就诊生命周期",true,database)
	var sim: HospitalSimulation = HospitalSimulation.new(world,database)
	var arrived: CommandResult = sim.apply(GameCommand.new("lifecycle-arrive",world.hospital_id,world.revision,"clinical_arrive",BusinessPayload.new({"binding_id":"core:B_S49_D37_M37","arrival_key":"lifecycle-visit"})))
	checks.real_admission = arrived.accepted and not arrived.changed_ids.is_empty()
	if arrived.accepted:
		var id: String = str(arrived.changed_ids[0])
		checks.creation_initialized = not world.facts.waiting_life.needs.has(id) and world.facts.patient_experience.experience.has(id)
		var frozen: Dictionary = world.freeze()
		var restored: HospitalSimulation = HospitalSimulation.new(WorldState.new(frozen.duplicate(true)),database)
		checks.restore_preserves_initialized_facts = restored.world.freeze()==frozen
		restored.dispose()
	sim.dispose()
	var x: Dictionary = _fixture({"doctor":"doctor","nurse":"nurse"})
	var visit: Dictionary = _visit(x)
	visit.clinical_participants = {"doctor":true,"nurse":true}
	x.d.settle(x.world)
	x.a.settle(x.world)
	checks.departure_requested = x.c.depart_visit(x.world,visit.id,"cured")
	checks.before_actual_departure = x.world.facts.staff.doctor.cured_cases==0
	var steps: int = 0
	for tick: int in 1500:
		x.c.dispatch(x.world)
		if visit.phase=="departed": break
		x.space.advance(x.world)
		x.world.facts.sim_tick += 1
		steps += 1
	x.d.settle(x.world)
	checks.same_tick_after_real_exit = steps>0 and visit.phase=="departed" and x.world.facts.actors[visit.actor_id].location.kind=="outside" and x.world.facts.staff.doctor.cured_cases==1 and not visit.get("departure_recorded",false)
	x.a.settle(x.world)
	x.d.settle(x.world)
	x.a.settle(x.world)
	checks.recorded_once = visit.get("departure_recorded",false) and x.world.facts.staff.doctor.cured_cases==1 and x.world.facts.staff.nurse.cured_cases==0
	var saved: WorldState = WorldState.new(x.world.freeze())
	var development: HospitalClinicalDevelopment = HospitalClinicalDevelopment.new(database,HospitalSpace.new(database))
	development.ensure(saved)
	development.settle(saved)
	checks.restore_no_duplicate_case = saved.facts.staff.doctor.cured_cases==1
	t.check("STAFF-80",not false in checks.values(),{"checks":checks,"admission":arrived.to_record(),"actual_exit_steps":steps})
