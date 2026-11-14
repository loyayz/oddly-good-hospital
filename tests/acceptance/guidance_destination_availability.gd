extends "res://tests/acceptance/rooms_areas_guidance.gd"

# Complete read-only destination calculations at legal input boundaries.
# Research, shortage, recreation and exit workflows are not synthesized here.
func run_case(database: HospitalContent, selector: String = "availability") -> Dictionary:
	content=database
	if selector=="live_referral":return _live_referral_notification()
	if selector!="availability":return {"ok":false,"error":"unknown selector "+selector}
	var x: Dictionary=_base()
	_research_input(x.world,"core:R34")
	x.checks.rooms=_room(x,"gp_a","core:gp",[34,66]) and _room(x,"gp_b","core:gp",[46,66]) and _room(x,"operating","core:operating_room",[34,78]) and _room(x,"treatment","core:treatment",[46,78])
	# Reverse insertion ensures the expected ID order is independently checked.
	x.checks.facilities=_facility(x,"desk_b","core:FUR02",[50,69],"gp_b") and _facility(x,"desk_a","core:FUR02",[38,69],"gp_a") and _facility(x,"operating_table","core:EQ01",[38,81],"operating") and _facility(x,"machine_b","core:M09",[53,84],"treatment") and _facility(x,"machine_a","core:M09",[50,81],"treatment")
	_staff(x,"doc_b","doctor",[58,90],"gp_b")
	_staff(x,"doc_a","doctor",[55,90],"gp_a")
	_staff(x,"surgeon","doctor",[61,90],"operating")
	_staff(x,"therapist","doctor",[55,93],"treatment")
	_staff(x,"nurse","nurse",[58,93],"treatment")
	x.world.facts.staff.surgeon.abilities.diagnosis=0
	x.world.facts.staff.surgeon.abilities.surgery=1
	for slot: int in 2: x.world.facts.staff.surgeon.schedule[slot].kind="surgery"
	x.visit=_patient(x,"availability_exit_owner",[42,90])
	var rows: Array=[]
	_observe_current(x,"initial",["desk_a","desk_b"],true,rows)
	var first: Dictionary=rows.back().actual
	var current_basis: Array=x.sim.services.floor_guidance._destination_views[1].basis
	x.checks.deep_basis_has_no_staff_container_alias=not _aliases(current_basis,[x.world.facts.staff.doc_a.abilities,x.world.facts.staff.doc_a.schedule,x.world.facts.staff.doc_a.schedule[0],x.world.facts.staff.doc_a.schedule_overrides,x.world.facts.staff.doc_a.certificates])
	x.checks.complete_treatment_ids=first.get("outpatient:core:M09",[])==["machine_a","machine_b"]
	x.checks.surgery_uses_its_own_predicate=first.get("surgery:core:EQ01",[])==["operating_table"] and not x.sim.clinic._service_qualified(x.world,x.world.facts.staff.surgeon,"surgery")
	var staff: Dictionary=x.world.facts.staff.doc_a
	var return_at: int=x.world.sim_tick+2
	staff.supply_return_tick=return_at
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"future_return_added",["desk_b"],false,rows)
	x.world.facts.sim_tick=return_at-1
	_observe_current(x,"one_tick_before_return",["desk_b"],false,rows)
	x.world.facts.sim_tick=return_at
	_observe_current(x,"exact_return_tick",["desk_a","desk_b"],true,rows)
	var at_return: Dictionary=x.sim.services.floor_guidance._destination_index
	x.world.facts.sim_tick=return_at+1
	_observe_current(x,"after_return_unchanged_eligibility",["desk_a","desk_b"],true,rows)
	x.checks.unchanged_eligibility_reuses_index=is_same(at_return,x.sim.services.floor_guidance._destination_index)
	staff.supply_strike=true
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"strike",["desk_b"],false,rows)
	staff.supply_strike=false
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"strike_cleared",["desk_a","desk_b"],true,rows)
	staff.clinical_release={"facility_id":"desk_a","visit_id":x.visit.id,"phase":"seek","reason":""}
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"pending_clinical_exit",["desk_b"],false,rows)
	staff.erase("clinical_release")
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"exit_obligation_absent",["desk_a","desk_b"],true,rows)
	# Input tuples exercise work_window only. No recreation start, completion,
	# movement, reservation or change of group membership is claimed.
	staff.life_task={"kind":"rest","phase":"local_wait","group_leader_id":""}
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"rest_wait",["desk_b"],false,rows)
	staff.life_task.kind="recreation"
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"recreation_wait_without_group",["desk_b"],false,rows)
	staff.life_task.group_leader_id="doc_a"
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"same_phase_group_present",["desk_a","desk_b"],true,rows)
	staff.life_task.kind="rest"
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"same_phase_other_kind",["desk_b"],false,rows)
	staff.life_task.kind="recreation"
	for phase: String in ["area_travel","local_wait","local_travel","manual_wait"]:
		staff.life_task.phase=phase
		x.world.touch(false)
		x.world.fact_record_changed("staff_availability","doc_a")
		_observe_current(x,"workable_recreation_"+phase,["desk_a","desk_b"],true,rows)
	staff.life_task.phase="recreation"
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"recreation_already_using",["desk_b"],false,rows)
	staff.life_task={"phase":"idle"}
	staff.block_new_work=true
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"new_work_blocked",["desk_b"],false,rows)
	staff.block_new_work=false
	staff.energy=15.0
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"energy_exact_threshold",["desk_b"],false,rows)
	staff.energy=15.0001
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"energy_above_threshold",["desk_a","desk_b"],true,rows)
	staff.energy=100.0
	staff.fatigue=float(content.balance.wellbeing.fatigue_stop_new_work)
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"fatigue_exact_threshold",["desk_b"],false,rows)
	staff.fatigue=float(content.balance.wellbeing.fatigue_stop_new_work)-0.0001
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"fatigue_below_threshold",["desk_a","desk_b"],true,rows)
	staff.fatigue=0.0
	staff.on_shift=false
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"off_shift",["desk_b"],false,rows)
	staff.on_shift=true
	x.world.touch(false)
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"ready_before_source_changes",["desk_a","desk_b"],true,rows)
	_source_changes(x,rows)
	_repeated_source_notifications(x,rows)
	var restored: WorldState=WorldState.new(x.world.freeze())
	var g: HospitalVisitQueues=x.sim.services.floor_guidance
	g._refresh_destinations(restored,1)
	x.checks.current_format_new_world_rebuild=g._destination_index==_uncached_destinations(restored,x.sim.clinic,1) and g._destination_index.get("gp:core:FUR02",[])==["desk_a","desk_b"] and restored.validate(content).is_empty()
	return _finish(x,{"boundaries":rows,"calculation_only":true,"scope":"Read-only current availability and observer boundaries. Real clinical release is selected independently as GUIDE-14."})

func _live_referral_notification() -> Dictionary:
	# Reuse the current, already formal reception fixture. The production
	# dispatcher creates every hold, and ordinary full steps move both bodies.
	var fixture: RefCounted=load("res://tests/acceptance/guidance_destination_check.gd").new()
	fixture.content=content
	var x: Dictionary=fixture._input("gp",true)
	# Initial input placement, before any operation or simulation step. The
	# patient retains the formal far waiting point; no journey is shortened.
	x.world.facts.actors.doctor.location.cell=[40,73]
	x.sim.space.sync_actor(x.world,"doctor")
	var next: Dictionary = _patient(x,"next_reception",[42,81])
	_arranged(x,next,"desk",true)
	x.g.state(x.world,next.id).destination_cell = [42,81]
	var next_ticket: String = next.ticket_id
	x.checks.initial_near_doctor_is_legal=x.steps==0 and x.world.validate(content).is_empty()
	x.sim.clinic._dispatch_service(x.world,x.visit,x.ticket)
	x.checks.actual_reception_hold=x.ticket.get("service_assigned",false) and x.world.facts.adaptations.has("desk")
	var at_operator: bool=false
	for _tick: int in 600:
		var layout: Dictionary=x.sim.space.facility_layout(x.world,"desk")
		var active: bool=x.world.facts.sessions.values().any(func(session:Dictionary)->bool:return session.visit_id==x.visit.id)
		var patient_en_route: bool=x.world.facts.moves.has(x.visit.actor_id) and not x.sim.space.at(x.world,x.visit.actor_id,1,layout.patient_cell)
		var held: Dictionary=x.world.facts.adaptations.get("desk",{})
		# An ordinary doctor alone at the nominal post does not retain this
		# reservation. Wait for the real patient body to occupy its held area.
		var patient_in_held_region: bool=_patient_overlaps_held_region(x,held)
		if patient_en_route and patient_in_held_region and not active and not held.is_empty() and x.sim.space.at(x.world,"doctor",1,layout.operator_cells[0]):
			at_operator=true
			break
		_step(x)
	x.checks.actual_operator_arrival_with_patient_en_route=at_operator
	x.checks.patient_body_overlaps_real_held_region=at_operator and _patient_overlaps_held_region(x,x.world.facts.adaptations.get("desk",{}))
	if not at_operator:return _finish(x,{"precondition":"Operator-before-session boundary was not reached; no completion was synthesized."})
	x.g._refresh_destinations(x.world,1)
	x.checks.initial_destination=x.g._destination_index.get("gp:core:FUR02",[])==["desk"] and x.sim.clinic._can_start(x.world,x.world.facts.staff.doctor)
	var header: Array=[x.world.get_instance_id(),x.world.sim_tick,x.world.revision,x.world.geometry_revision]
	var held_before: Dictionary=x.world.facts.adaptations.get("desk",{}).duplicate(true)
	var patient_before: Rect2=x.sim.space.body_rectangle(x.world.facts.actors[x.visit.actor_id])
	var before_release_steps: int=x.steps
	# This is the actual current handler, before Simulation.apply's later
	# receipt/revision boundary. depart_visit performs its complete handoff.
	var referred: CommandResult=x.sim.clinic.execute(x.world,"clinical_refer",{"visit_id":x.visit.id})
	x.checks.actual_referral_accepted=referred.accepted and x.visit.phase=="leaving" and x.visit.ticket_id==""
	x.checks.same_tick_owner_versions=header==[x.world.get_instance_id(),x.world.sim_tick,x.world.revision,x.world.geometry_revision]
	x.checks.pending_exit_is_real=x.world.facts.staff.doctor.has("clinical_release") and not x.sim.clinic._can_start(x.world,x.world.facts.staff.doctor)
	var expected: Dictionary=_uncached_destinations(x.world,x.sim.clinic,1)
	var before_query: Dictionary=x.world.freeze()
	x.g._refresh_destinations(x.world,1)
	x.checks.real_owner_invalidates_before_next_read=x.g._destination_index==expected and x.g._destination_index.get("gp:core:FUR02",[]).is_empty() and expected.get("gp:core:FUR02",[]).is_empty()
	x.checks.owner_query_is_readonly=x.world.freeze()==before_query
	var waiting_ticket: Dictionary = x.world.facts.tickets[next_ticket]
	x.checks.arranged_patient_keeps_room_during_exit = (x.g.check_clinical_destination(x.world,next,waiting_ticket)
		and x.g.target_room(x.world,next.id)=="clinic" and next.ticket_id==next_ticket
		and x.world.facts.floor_guidance.clinic_queues.clinic.visit_ids==[next.id]
		and not waiting_ticket.get("service_assigned",false))
	for _tick: int in 600:
		if not x.world.facts.staff.doctor.has("clinical_release"):break
		_step(x)
	x.checks.safe_release_restores_readiness=not x.world.facts.staff.doctor.has("clinical_release") and x.sim.clinic._can_start(x.world,x.world.facts.staff.doctor)
	x.g._refresh_destinations(x.world,1)
	x.checks.after_exit_full_enumeration=x.g._destination_index==_uncached_destinations(x.world,x.sim.clinic,1) and x.g._destination_index.get("gp:core:FUR02",[])==["desk"]
	for _tick: int in 600:
		if next.phase=="gp": break
		_step(x)
	x.checks.waiting_patient_really_receives_gp = next.phase=="gp" and x.world.facts.sessions.values().any(
		func(session:Dictionary)->bool: return session.visit_id==next.id and session.staff_ids==["doctor"])
	return _finish(x,{"actual_referral":referred.to_record(),"source_header":header,"current_handler":true,"held_before_referral":held_before,"patient_body_before_referral":[patient_before.position.x,patient_before.position.y,patient_before.size.x,patient_before.size.y],"post_referral_steps":x.steps-before_release_steps,"doctor_after_release":x.world.facts.actors.doctor.location.duplicate(true)})

func _patient_overlaps_held_region(x: Dictionary, held: Dictionary) -> bool:
	if held.is_empty() or not held.get("patient_cell") is Array or held.patient_cell.size()!=2: return false
	var actor: Dictionary=x.world.facts.actors[x.visit.actor_id]
	if actor.location.kind!="floor" or int(actor.location.floor_id)!=int(held.floor_id): return false
	var body: Rect2=x.sim.space.body_rectangle(actor)
	for raw: Array in held.regions:
		if float(raw[0])!=float(held.patient_cell[0]) or float(raw[1])!=float(held.patient_cell[1]): continue
		if body.intersects(Rect2(float(raw[0]),float(raw[1]),float(raw[2]),float(raw[3])),false): return true
	return false

func _aliases(value: Variant, live: Array) -> bool:
	if value is Dictionary or value is Array:
		for original: Variant in live:
			if is_same(value,original): return true
		for child: Variant in (value.values() if value is Dictionary else value):
			if _aliases(child,live): return true
	return false

func _repeated_source_notifications(x: Dictionary, rows: Array) -> void:
	# Unit boundary for the existing fact observer. These are calculation input
	# changes followed by the same notification emitted by production owners.
	# No edit command, course completion or runtime transition is fabricated.
	var header: Array=[x.world.get_instance_id(),x.world.sim_tick,x.world.revision,x.world.geometry_revision]
	var staff: Dictionary=x.world.facts.staff.doc_a
	staff.on_shift=false
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"same_tick_first_notification",["desk_b"],false,rows)
	staff.on_shift=true
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"same_tick_same_id_again",["desk_a","desk_b"],true,rows)
	staff.abilities.diagnosis=0
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"same_tick_ability_changed_in_place",["desk_b"],true,rows)
	staff.abilities.diagnosis=1
	x.world.fact_record_changed("staff_availability","doc_a")
	_observe_current(x,"same_tick_ability_restored",["desk_a","desk_b"],true,rows)
	x.checks.source_notifications_do_not_change_clock_or_geometry=header==[x.world.get_instance_id(),x.world.sim_tick,x.world.revision,x.world.geometry_revision]

func _research_input(world: WorldState, id: String) -> void:
	if id in world.facts.research: return
	for prerequisite: String in content.definition("research",id).requires: _research_input(world,prerequisite)
	world.facts.research.append(id)

func _observe_current(x: Dictionary, label: String, gp_ids: Array, ready: bool, rows: Array) -> void:
	var before: Dictionary=x.world.freeze()
	var expected: Dictionary=_uncached_destinations(x.world,x.sim.clinic,1)
	var g: HospitalVisitQueues=x.sim.services.floor_guidance
	g._refresh_destinations(x.world,1)
	var actual: Dictionary=g._destination_index.duplicate(true)
	var validation: String=x.world.validate(content)
	x.checks[label+"_full_enumeration"]=actual==expected
	x.checks[label+"_independent_gp_order"]=actual.get("gp:core:FUR02",[])==gp_ids and expected.get("gp:core:FUR02",[])==gp_ids
	x.checks[label+"_current_ready"]=bool(x.world.facts.staff.doc_a.on_shift and x.sim.clinic._can_start(x.world,x.world.facts.staff.doc_a))==ready
	x.checks[label+"_readonly"]=before==x.world.freeze()
	x.checks[label+"_legal_input"]=validation.is_empty()
	rows.append({"label":label,"tick":x.world.sim_tick,"revision":x.world.revision,"geometry_revision":x.world.geometry_revision,"expected_gp":gp_ids,"expected":expected,"actual":actual,"validation":validation})

func _source_changes(x: Dictionary, rows: Array) -> void:
	var original: Dictionary=x.world.freeze()
	var world_id: int=x.world.get_instance_id()
	var tick: int=x.world.sim_tick
	var revision: int=x.world.revision
	var geometry: int=x.world.geometry_revision
	var replacement: Dictionary=original.duplicate(true)
	replacement.facilities.desk_a.failed=true
	x.world.facts=replacement
	x.checks.same_world_tick_revision_replacement=x.world.get_instance_id()==world_id and x.world.sim_tick==tick and x.world.revision==revision and x.world.geometry_revision!=geometry
	_observe_current(x,"same_world_facts_replacement",["desk_b"],true,rows)
	x.world.facts=original.duplicate(true)
	_observe_current(x,"same_world_facts_restored",["desk_a","desk_b"],true,rows)
	var same_root: Dictionary=x.world.facts
	geometry=x.world.geometry_revision
	x.world.facts.facilities.desk_a.failed=true
	x.world.invalidate_geometry()
	x.checks.geometry_only_boundary=is_same(same_root,x.world.facts) and x.world.sim_tick==tick and x.world.revision==revision and x.world.geometry_revision!=geometry
	_observe_current(x,"same_root_geometry_invalidated",["desk_b"],true,rows)
	x.world.facts.facilities.desk_a.failed=false
	x.world.invalidate_geometry()
	_observe_current(x,"same_root_geometry_restored",["desk_a","desk_b"],true,rows)

# No destination/basis/qualification cache is consumed here. Enumerate every
# real facility and staff ID, with the unchanged current predicates as boundary.
func _uncached_destinations(world: WorldState, clinic: HospitalClinic, floor_id: int) -> Dictionary:
	var result: Dictionary={}
	var definitions: Array=["core:FUR02","core:EQ01"]
	for routine: Dictionary in content.catalog.treatment_routines:
		if not routine.equipment_id in definitions: definitions.append(routine.equipment_id)
	var facility_ids: Array=world.facts.facilities.keys()
	facility_ids.sort()
	var staff_ids: Array=world.facts.staff.keys()
	staff_ids.sort()
	for definition: String in definitions:
		for id: String in facility_ids:
			var facility: Dictionary=world.facts.facilities[id]
			if facility.definition_id!=definition or int(facility.floor_id)!=floor_id: continue
			if facility.get("failed",false) or not facility.get("open",true) or not facility.get("intake_open",true) or HospitalRemodel.blocked(world,id) or not clinic.service_room_reason(world,facility).is_empty(): continue
			var kinds: Array=["gp","spectrum","resonance","consult"] if definition=="core:FUR02" else ["surgery"] if definition=="core:EQ01" else ["outpatient"]
			for kind: String in kinds:
				if kind in ["gp","spectrum","resonance"] and not kind in content.facility_definition(definition).get("diagnostic_modes",["gp","spectrum","resonance"]): continue
				for staff_id: String in staff_ids:
					var staff: Dictionary=world.facts.staff[staff_id]
					if not staff.get("on_shift",false) or not clinic._can_start(world,staff): continue
					if not clinic._schedule_allows(world,staff_id,kind,{},id): continue
					if kind!="surgery" and not clinic._service_qualified(world,staff,kind): continue
					result.get_or_add(kind+":"+definition,[]).append(id)
					break
	return result
