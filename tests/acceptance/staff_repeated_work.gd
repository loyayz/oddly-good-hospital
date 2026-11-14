extends "res://tests/acceptance/staff_fixtures.gd"

class Routes extends HospitalSpace:
	var route_calls: int = 0
	var dynamic_batches: int = 0
	func begin_dynamic_route_query(world: WorldState) -> void:
		dynamic_batches += 1
		super.begin_dynamic_route_query(world)
	func route(world: WorldState, actor_id: String, floor_id: int, target: Array, members: Array = [], offsets: Dictionary = {}, ignore_people: bool = false, route_filter: Dictionary = {}) -> Dictionary:
		route_calls += 1
		return super.route(world,actor_id,floor_id,target,members,offsets,ignore_people,route_filter)
	func route_cost(world: WorldState, actor_id: String, floor_id: int, target: Array, members: Array = [], offsets: Dictionary = {}, ignore_people: bool = false, route_filter: Dictionary = {}) -> Dictionary:
		route_calls += 1
		return super.route_cost(world,actor_id,floor_id,target,members,offsets,ignore_people,route_filter)

class Wellbeing extends HospitalStaffWellbeing:
	var tea_calls: int = 0
	var occupancy_calls: int = 0
	func _tea_position(world: WorldState, staff_id: String) -> Dictionary:
		tea_calls += 1
		return super._tea_position(world,staff_id)
	func _patient_occupies(world: WorldState, facility_id: String, view: Dictionary = {}) -> bool:
		occupancy_calls += 1
		return super._patient_occupies(world,facility_id,view)

class Recruitment extends RecruitmentService:
	var card_calls: int = 0
	var preview_calls: int = 0
	func card(world: WorldState, candidate: Dictionary) -> Dictionary:
		card_calls += 1
		return super.card(world,candidate)
	func standard_preview(world: WorldState, filter: Dictionary = {}) -> Dictionary:
		preview_calls += 1
		return super.standard_preview(world,filter)

func run(t, database: HospitalContent) -> void:
	_content = database
	var started: int = Time.get_ticks_usec()
	var tea: Dictionary = _tea()
	var status: Dictionary = _status()
	var receipts: Dictionary = _receipts()
	t.check("STAFF-43",tea.ok and status.ok and receipts.ok,{"CL-A02_CL-A10":tea,"CL-A08":status,"CL-A05":receipts,"elapsed_usec":Time.get_ticks_usec()-started})

func run_views(t, database: HospitalContent) -> void:
	_content = database
	var started: int = Time.get_ticks_usec()
	var occupancy: Dictionary = _occupancy()
	var desks: Dictionary = _desks_and_busy()
	var offices: Dictionary = _offices()
	t.check("STAFF-44",occupancy.ok and desks.ok and offices.ok,{"CL-A03":occupancy,"shared_desks_and_busy":desks,"office_selection":offices,"elapsed_usec":Time.get_ticks_usec()-started})

func _tea() -> Dictionary:
	var x: Dictionary = _fixture({"searcher":"cleaner"})
	HospitalFactory._add_room(x.world,{"id":"small_rest","type":"core:rest","anchor":[34,66],"size":[8,8],"door":{"definition_id":"core:DR04","offset":3}},_content)
	_facility(x,"rest_chair","core:FUR06",[36,68],"small_rest")
	HospitalFactory._add_room(x.world,{"id":"small_dorm","type":"core:dormitory","anchor":[47,66],"size":[8,8],"door":{"definition_id":"core:DR04","offset":3}},_content)
	_facility(x,"bed","core:SE04",[49,68],"small_dorm")
	_facility(x,"public_chair","core:FUR09",[44,80])
	x.world.facts.staff.searcher.energy = 35.0
	x.world.touch()
	var geometry: Routes = Routes.new(_content)
	var current: Wellbeing = Wellbeing.new(_content,geometry)
	current.ensure(x.world)
	current._begin(x.world,"searcher","rest")
	var actual: Dictionary = x.world.facts.staff.searcher.life_task
	var no_remote: bool = actual.phase=="area_travel" and actual.facility_id=="" and x.world.facts.staff_life.reservations.is_empty() and current.tea_calls==0
	var before: Dictionary = x.world.freeze()
	var bed: Dictionary = current._select_facility(x.world,"searcher","sleep")
	return {"ok":no_remote and not bed.is_empty() and before==x.world.freeze() and current.occupancy_calls==1,"area_travel_without_global_tea_search":no_remote,"tea_calls_before_arrival":current.tea_calls,"sleep_only_own_bed":bed,"sleep_occupancy_queries":current.occupancy_calls,"sleep_query_readonly":before==x.world.freeze()}

func _status() -> Dictionary:
	var x: Dictionary = _fixture()
	var service: Recruitment = Recruitment.new(_content,x.space)
	var command: CommandResult = service.execute(x.world,"recruitment_search",{"filter":{"role":"cleaner"}})
	var before: Dictionary = x.world.freeze()
	var value: Dictionary = service.search_status(x.world)
	var equal: bool = value==x.world.facts.recruitment.active_search
	if not value.is_empty(): value.remaining_ticks = -1
	return {"ok":command.accepted and equal and before==x.world.freeze() and service.card_calls==0 and service.preview_calls==0,"search_command":command.to_record(),"status_deep_copy":equal and before==x.world.freeze(),"card_calls":service.card_calls,"standard_preview_calls":service.preview_calls}

# Declared completed-unit inputs exercise settlement and idempotency, rather
# than substituting completion for any measured cleaning or movement work.
func _receipts() -> Dictionary:
	var x: Dictionary = _fixture({"cleaner":"cleaner"})
	var records: Dictionary = x.world.facts.environment.receipts
	for index: int in 64:
		var id: String = "consumed_"+str(index)
		records[id] = {"id":id,"kind":"cleanup_completed","staff_id":"cleaner","standard_work_milli":1000,"practice_awarded":true}
	x.r.settle(x.world)
	var before: int = int(x.world.facts.staff.cleaner.job_practice)
	records.unit = {"id":"unit","kind":"cleanup_completed","staff_id":"cleaner","standard_work_milli":1000,"practice_awarded":false}
	x.world.completion_receipt_added("environment","unit")
	x.r.settle(x.world)
	var first: int = int(x.world.facts.staff.cleaner.job_practice)
	x.r.settle(x.world)
	var repeated: int = int(x.world.facts.staff.cleaner.job_practice)
	# The owner can republish the same dictionary identity after a legitimate
	# in-place correction. Its current flag is authoritative, not collection size.
	records.unit.practice_awarded = false
	x.world.completion_receipt_added("environment","unit")
	x.r.settle(x.world)
	var updated: int = int(x.world.facts.staff.cleaner.job_practice)
	var restored: Dictionary = _restore(x)
	restored.r.settle(restored.world)
	var restore_once: bool = int(restored.world.facts.staff.cleaner.job_practice)==updated
	var replacement: Dictionary = records.duplicate(true)
	replacement.unit.practice_awarded = false
	x.world.facts.environment.receipts = replacement
	x.r.settle(x.world)
	var replaced: int = int(x.world.facts.staff.cleaner.job_practice)
	return {"ok":first==before+1 and repeated==first and updated==first+1 and restore_once and replaced==updated+1,"historical_receipts":records.size(),"practice_sequence":[before,first,repeated,updated,replaced],"restored_consumed_history_once":restore_once}

func _occupancy_expected(world: WorldState, facility_id: String, actor_id: String) -> bool:
	var reservation: Dictionary = world.facts.adaptations.get(facility_id,{})
	return not reservation.is_empty() and reservation.get("actor_id","")!=actor_id and not actor_id in reservation.get("staff_ids",[])

func _occupancy() -> Dictionary:
	var x: Dictionary = _fixture()
	_facility(x,"chair","core:FUR09",[43,80])
	var target: Array = x.space.facility_layout(x.world,"chair").patient_cell
	var owner: Dictionary = _visit(x,"owner",target)
	var other: Dictionary = _visit(x,"other",[45,82])
	var occupied: bool = _seat_checkpoint(x,owner,"chair")
	var expected: Array = []
	var actual: Array = []
	x.space.begin_route_query(x.world)
	for id: String in [owner.actor_id,other.actor_id]:
		expected.append(_occupancy_expected(x.world,"chair",id))
		actual.append(x.l._occupied(x.world,"chair",id))
	x.space.end_route_query()
	var self_free: bool = not actual[0] and actual[1]
	var request: CommandResult = x.l.execute(x.world,"waiting_select_seat",{"visit_id":other.id,"facility_id":"chair"})
	var unclaimed: bool = request.accepted and not x.l._occupied(x.world,"chair",owner.actor_id) and not HospitalWaitingLife.is_seated(x.world,other.id)
	x.l.execute(x.world,"waiting_release_seat",{"visit_id":owner.id})
	x.c.execute(x.world,"clinical_refer",{"visit_id":owner.id})
	var leaving: String = x.space.request_move(x.world,owner.actor_id,1,[41,83])
	var physically_left: bool = false
	for _tick: int in 300:
		x.world.facts.sim_tick += 1
		x.space.advance(x.world)
		x.l.dispatch(x.world)
		x.l.advance(x.world)
		x.world.touch(false)
		physically_left = physically_left or not x.space.overlaps_facility(x.world,owner.actor_id,"chair")
		if HospitalWaitingLife.is_seated(x.world,other.id): break
	var changed: bool = leaving.is_empty() and physically_left and HospitalWaitingLife.is_seated(x.world,other.id) and x.l._occupied(x.world,"chair",owner.actor_id) and not x.l._occupied(x.world,"chair",other.actor_id)
	return {"ok":occupied and expected==actual and self_free and unclaimed and changed,"comparisons":actual.size(),"own_reservation_exemption":self_free,"travelling_intent_has_no_occupancy":unclaimed,"next_query_observes_second_owner":changed,"actual_occupant_cleared_chair":physically_left}

func _desks_and_busy() -> Dictionary:
	var x: Dictionary = _training_fixture()
	var job: Dictionary = _enroll(x)
	if job.is_empty(): return {"ok":false,"reason":"training command failed"}
	var view: Dictionary = HospitalClinicalDevelopment.desk_view(x.world)
	var free: bool = not HospitalClinicalDevelopment.desk_taken(x.world,"desk",job.id,view)
	var prior: String = str(job.desk_id)
	job.desk_id = "desk"
	HospitalClinicalDevelopment.update_desk_view(view,job,prior)
	var later_sees: bool = HospitalClinicalDevelopment.desk_taken(x.world,"desk","later_job",view) and not HospitalClinicalDevelopment.desk_taken(x.world,"desk",job.id,view)
	var busy: Dictionary = HospitalClinicalDevelopment.busy_view(x.world)
	var current_field: bool = not HospitalClinicalDevelopment.safe_busy(x.world,"doctor",busy)
	x.world.facts.staff.doctor.active_job_id = "actual_operation"
	current_field = current_field and HospitalClinicalDevelopment.safe_busy(x.world,"doctor",busy)
	x.world.facts.staff.doctor.active_job_id = ""
	var restored: WorldState = WorldState.new(x.world.freeze())
	var world_replaced: bool = not HospitalClinicalDevelopment.safe_busy(restored,"doctor",busy)
	return {"ok":free and later_sees and current_field and world_replaced,"own_job_allowed":free,"later_dispatch_sees_new_owner":later_sees,"direct_staff_commitment_reread":current_field,"new_world_rebuild":world_replaced}

# Selection starts from an idle doctor outside both offices. ROOM-06 covers
# the subsequent actual trip and arrival; these boundaries retain ownership
# and recheck current bodies and room permission on every new dispatch.
func _offices() -> Dictionary:
	var x: Dictionary = _fixture({"doctor":"doctor"})
	for spec: Array in [["a_other",[34,66]],["z_own",[47,66]]]:
		HospitalFactory._add_room(x.world,{"id":spec[0],"type":"core:doctor_office","anchor":spec[1],"size":[8,8],"door":{"definition_id":"core:DR04","offset":3}},_content)
	_facility(x,"other_desk","core:SE05",[36,68],"a_other")
	_facility(x,"own_desk","core:SE05",[49,68],"z_own")
	x.world.facts.doctor_desks = {"own_desk":{"staff_id":"doctor"}}
	x.world.touch()
	var origin: Dictionary = x.world.facts.actors.doctor.location.duplicate(true)
	x.d._dispatch_offices(x.world)
	var first: Dictionary = x.world.facts.moves.get("doctor",{}).duplicate(true)
	var checks: Dictionary = {"own_room_before_sorted_other":not first.is_empty() and first.get("doctor_office_idle",false) and _office_target_in(x,first,"z_own"),"selection_does_not_move_body":x.world.facts.actors.doctor.location==origin}
	if first.is_empty(): return {"ok":false,"checks":checks}
	x.space.cancel_ground_move(x.world,"doctor")
	x.world.put("actors","office_blocker",{"id":"office_blocker","name":"office_blocker","species_id":"core:S49","location":{"kind":"floor","floor_id":1,"cell":first.target_cell.duplicate(),"height_m":0.0},"facing":0.0,"posture":"standing"})
	x.world.touch(false)
	x.space.sync_actor(x.world,"office_blocker")
	x.d._dispatch_offices(x.world)
	var occupied: Dictionary = x.world.facts.moves.get("doctor",{}).duplicate(true)
	checks.current_body_chooses_another_own_point = not occupied.is_empty() and occupied.target_cell!=first.target_cell and _office_target_in(x,occupied,"z_own")
	checks.other_body_unchanged = x.world.facts.actors.office_blocker.location.cell==first.target_cell
	x.space.cancel_ground_move(x.world,"doctor")
	x.world.facts.rooms.z_own.open_intent = false
	x.world.touch()
	x.d._dispatch_offices(x.world)
	var closed: Dictionary = x.world.facts.moves.get("doctor",{}).duplicate(true)
	checks.closed_own_room_falls_back = not closed.is_empty() and _office_target_in(x,closed,"a_other")
	checks.long_term_owner_retained = x.world.facts.doctor_desks.own_desk.staff_id=="doctor"
	return {"ok":not false in checks.values(),"checks":checks,"selected_points":[first.get("target_cell",[]),occupied.get("target_cell",[]),closed.get("target_cell",[])]}

func _office_target_in(x: Dictionary, move: Dictionary, room_id: String) -> bool:
	if move.is_empty() or int(move.get("target_floor",0))!=int(x.world.facts.rooms[room_id].floor_id): return false
	var cell: Array = move.target_cell
	return x.space.room_contains(x.world.facts.rooms[room_id],x.space._actor_rect(x.world.facts.actors.doctor,Vector2(float(cell[0]),float(cell[1]))))
