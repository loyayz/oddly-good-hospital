extends RefCounted

# Observe only real spatial unions; the original query still reads current facts.
class ProbeAreas extends HospitalPublicAreas:
	var queries: int = 0
	var batches: int = 0
	var rectangles: Array = []
	func _add_dynamic_dependencies(world: WorldState, floor_id: int, bounds: Array[Rect2], members: Array, actors: Dictionary, reservations: Dictionary) -> void:
		queries += bounds.size()
		batches += 1 if not bounds.is_empty() else 0
		rectangles.append_array(bounds)
		super._add_dynamic_dependencies(world,floor_id,bounds,members,actors,reservations)

# Independent per-point spatial queries for the resource subscription boundary.
class ReferenceAreas extends HospitalPublicAreas:
	var queries: int = 0
	var rectangles: Array = []
	func _original_dynamic_dependencies(world: WorldState, floor_id: int, bounds: Rect2, members: Array, actors: Dictionary, reservations: Dictionary) -> void:
		queries += 1
		rectangles.append(bounds)
		for id: String in space._actor_index.candidates(floor_id,bounds,members): actors[id] = true
		for region: Dictionary in space._reservation_regions(world,floor_id,bounds):
			var reservation: Dictionary = region.reservation
			reservations[region.reservation_id] = [region.reservation_id,reservation.get("actor_id",""),reservation.get("staff_ids",[]),reservation.get("regions",[])]
	func scan_spatial_resources(world: WorldState, intent: Dictionary, definitions: Array, members: Array) -> Dictionary:
		var view: Dictionary = _decision_view(world)
		var ids: Array = [str(intent.actor_id)] if members.is_empty() else members
		var reference: Dictionary = intent.area
		var area: Dictionary = region(world,reference)
		var actors: Dictionary = {}
		var reservations: Dictionary = {}
		space._ensure_actor_index(world)
		var reach: float = maxf(6.0,float(space.clearance(world.facts.actors[ids[0]]))+1.0)
		for facility_id: String in area.get("facilities",[]):
			var facility: Dictionary = world.facts.facilities[facility_id]
			if not facility.definition_id in definitions: continue
			var users: Array = view.users.get(facility_id,[])
			var reserved: Dictionary = world.facts.get("staff_life",{}).get("reservations",{}).get(facility_id,{})
			var adaptation: Dictionary = world.facts.adaptations.get(facility_id,{})
			if users.any(func(owner: String) -> bool: return not owner in ids) or not reserved.is_empty() or not adaptation.is_empty() and not adaptation.actor_id in ids: continue
			var layout: Dictionary = space.facility_layout(world,facility_id)
			for point: Array in [layout.patient_cell]+layout.get("operator_cells",[])+[layout.get("repair_cell",layout.patient_cell)]:
				_original_dynamic_dependencies(world,int(reference.floor_id),Rect2(ConvoyTrail.point(point),Vector2.ONE).grow(reach),ids,actors,reservations)
		if (intent.public_purpose=="rest" or definitions.is_empty()) and not area.is_empty():
			var bounds: Rect2 = Rect2(area.bounds).grow(float(space.clearance(world.facts.actors[ids[0]]))+1.0)
			_original_dynamic_dependencies(world,int(reference.floor_id),bounds,ids,actors,reservations)
		for id: String in ids: actors[id] = true
		return {"actors":actors,"reservations":reservations}

func run_case(suite: RefCounted) -> Dictionary:
	var spatial: Dictionary = preload("res://tests/acceptance/public_wait_dependency_regions.gd").new().run_case()
	var x: Dictionary = suite._areas()
	# Built footprints are disjoint. The second chair's repair place equals the
	# first patient's place; the third shares two other real work-place points.
	suite._facility(x,"dependency_second","core:FUR09",[37,69],"west")
	suite._facility(x,"dependency_third","core:FUR09",[38,68],"west")
	x.world.touch()
	x.subject = suite._visit(x,"dependency_subject",[40,75])
	x.peer = suite._visit(x,"dependency_peer",[42,75])
	x.obstacle = suite._visit(x,"dependency_obstacle",[40,76])
	x.probe = ProbeAreas.new(x.space)
	x.reference = ReferenceAreas.new(x.space)
	x.space.public_areas = x.probe
	var area: Dictionary = x.probe.for_facility(x.world,"west_chair")
	# This is a proposed regional task's calculation input. No arrived/use fact,
	# movement completion or negative selection result is fabricated.
	var intent: Dictionary = {"id":"dependency_task","actor_id":x.subject.actor_id,"public_purpose":"seat","mode":"auto","area":area,"phase":"area_travel","facility_id":"","arrived_tick":-1,"started_tick":x.world.sim_tick}
	var definitions: Array = ["core:FUR09"]
	var rows: Array = []
	var checks: Dictionary = {"valid_input":x.world.validate(suite._content).is_empty()}
	var baseline: Dictionary = _observe(x,intent,definitions,[])
	rows.append(_row("shared_real_work_places",baseline))
	checks.repeated_actual_points_reduce_queries = baseline.reference_queries==9 and baseline.actual_queries==6
	var repeat: Dictionary = _observe(x,intent,definitions,[])
	rows.append(_row("unchanged_input",repeat))
	checks.unchanged_dependencies_are_identical = baseline.observed==repeat.observed
	suite._position(x,x.obstacle.actor_id,[36.25,69.25])
	_changed(x)
	var moved: Dictionary = _observe(x,intent,definitions,[])
	rows.append(_row("fractional_real_body_position",moved))
	checks.current_fractional_body_change_is_observed = moved.observed!=baseline.observed
	suite._position(x,x.obstacle.actor_id,x.space.facility_layout(x.world,"west_chair").patient_cell)
	var reservation: String = x.space.reserve_facility(x.world,"west_chair",x.obstacle.actor_id,x.obstacle.actor_id)
	_changed(x)
	var reserved: Dictionary = _observe(x,intent,definitions,[])
	rows.append(_row("real_facility_reservation",reserved))
	checks.current_reservation_is_observed = reservation.is_empty() and reserved.observed!=moved.observed
	x.space.grant_facility_access(x.world,"west_chair",x.peer.actor_id)
	_changed(x)
	var permission: Dictionary = _observe(x,intent,definitions,[])
	rows.append(_row("real_reservation_permission",permission))
	checks.current_permission_change_is_observed = permission.observed!=reserved.observed
	x.world.facts.facilities.dependency_second.failed = true
	_changed(x)
	var failed: Dictionary = _observe(x,intent,definitions,[])
	rows.append(_row("failed_facility_remains_a_dependency",failed))
	checks.current_failure_remains_a_dependency = failed.observed!=permission.observed
	x.world.facts.facilities.dependency_second.failed = false
	_changed(x)
	var restored: Dictionary = _observe(x,intent,definitions,[])
	rows.append(_row("same_layout_failure_recovery",restored))
	checks.failure_recovery_is_immediate = restored.observed==permission.observed
	x.world.facts.floors.overrides["1"].blocked.append([40,74])
	x.world.touch()
	x.probe.changed(x.world)
	x.reference.changed(x.world)
	var static_change: Dictionary = _observe(x,intent,definitions,[])
	rows.append(_row("actual_static_source_change",static_change))
	checks.static_source_change_is_observed = static_change.observed!=restored.observed
	intent.public_purpose = "rest"
	rows.append(_row("tea_area_also_keeps_its_full_bounds",_observe(x,intent,definitions,[])))
	rows.append(_row("empty_definitions_keep_area_bounds",_observe(x,intent,[],[])))
	rows.append(_row("different_current_members",_observe(x,intent,definitions,[x.subject.actor_id,x.peer.actor_id])))
	rows.append(_row("duplicate_and_unknown_definitions",_observe(x,intent,["core:FUR09","core:FUR09","unknown"],[])))
	var empty_reference: Dictionary = intent.duplicate(true)
	empty_reference.public_purpose = "seat"
	empty_reference.area = {}
	rows.append(_row("empty_reference_has_no_dynamic_bounds",_observe(x,empty_reference,definitions,[])))
	var result: Dictionary = {"ok":spatial.ok and not checks.values().has(false) and rows.all(func(row: Dictionary)->bool:return row.ok),"spatial_union":spatial,"checks":checks,"observations":rows,"reservation":reservation,"scope":"Current dependency calculations only; complete real waiting, release, movement and use remain the existing STAFF-69 through STAFF-72 cases."}
	x.a.dispose()
	x.p.waiting_life = null
	x.p.environment = null
	x.l.environment = null
	x.c.recruitment = null
	x.clear()
	return result

func _changed(x: Dictionary) -> void:
	x.world.touch(false)
	x.probe.changed(x.world)
	x.reference.changed(x.world)

func _observe(x: Dictionary, intent: Dictionary, definitions: Array, members: Array) -> Dictionary:
	var before: Dictionary = x.world.freeze()
	x.probe.queries = 0
	x.probe.batches = 0
	x.probe.rectangles.clear()
	x.reference.queries = 0
	x.reference.rectangles.clear()
	var actual: Dictionary = x.probe._capture_wait_dependencies(x.world,intent,definitions,members,[1])
	var expected: Dictionary = x.reference.scan_spatial_resources(x.world,intent,definitions,members)
	var area_query: bool = intent.public_purpose=="rest" or definitions.is_empty()
	var expected_bounds: Array = []
	for index: int in x.reference.queries-(1 if area_query else 0):
		var rectangle: Rect2 = x.reference.rectangles[index]
		if not rectangle in expected_bounds: expected_bounds.append(rectangle)
	var unique_point_count: int = expected_bounds.size()
	if area_query: expected_bounds.append(x.reference.rectangles.back())
	var actual_actors: Dictionary = {}
	var actual_reservations: Dictionary = {}
	for item: Dictionary in actual.resources.values():
		if item.kind=="actor": actual_actors[item.id]=true
		if item.kind=="reservation": actual_reservations[item.id]=item.value
	var equal_resources: bool = actual_actors==expected.actors and actual_reservations==expected.reservations
	var complete_bounds: bool = actual.bounds==expected_bounds and x.probe.rectangles==expected_bounds
	var readonly: bool = before==x.world.freeze()
	var exact_calls: bool = x.probe.queries==expected_bounds.size() and x.probe.batches==(1 if not expected_bounds.is_empty() else 0)
	return {"ok":equal_resources and complete_bounds and exact_calls and readonly,"observed":actual.duplicate(true),"spatial_resources_equal":equal_resources,"complete_bounds":complete_bounds,"actual_queries":x.probe.queries,"batch_calls":x.probe.batches,"reference_queries":x.reference.queries,"unique_point_queries":unique_point_count,"separate_area_query":area_query,"facts_and_rng_unchanged":readonly}


func _row(label: String, observed: Dictionary) -> Dictionary:
	var result: Dictionary = observed.duplicate()
	result.erase("observed")
	result.boundary = label
	return result

