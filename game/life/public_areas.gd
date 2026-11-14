class_name HospitalPublicAreas
extends RefCounted

const PhysicalQueue = preload("res://game/building/physical_queue.gd")

const ENTRY_GRID_WIDTH: int = FloorNavigation.SIDE
const ENTRY_CELL_COUNT: int = ENTRY_GRID_WIDTH*ENTRY_GRID_WIDTH
const ENTRY_SORT_LIMIT: int = (HospitalTransit.MAX_TICK-(ENTRY_CELL_COUNT-1))/ENTRY_CELL_COUNT

# Geometry is derived. Public service queues store their actual parties in
# arrival order, while the original task owns the requested service.
var _space: WeakRef
var space: HospitalSpace:
	get: return _space.get_ref()
var _world: WeakRef
var _revision: int = -1
var _regions: Array = []
var _facility_areas: HospitalFacilityAreaIndex = HospitalFacilityAreaIndex.new()
var _regions_by_definition: Dictionary = {}
var _by_facility: Dictionary = {}
var _derived_floors: Dictionary = {}
var _floor_regions: Dictionary = {}
var _wait_geometry: Dictionary = {}
var _geometry_fits: Dictionary = {}
var _entry_geometry: Dictionary = {}
var _decision_world: WeakRef
var _decision_revision: int = 0
var _decision_basis: Dictionary = {}
var _wait_results: Dictionary = {}
var _wait_dependencies: RefCounted = preload("res://game/life/waiting_dependencies.gd").new()
var _wait_observations: Array[WorldState] = []
var _decision_facts: Dictionary = {}
var _decision_generation: int = 0
var _wait_resource_basis: Dictionary = {}
var _environment_basis: Array = []
var _environment_rows: Dictionary = {}
var _fixed_environment_basis: Array = []
var _fixed_environment_rows: Dictionary = {}
func _init(geometry: HospitalSpace) -> void:
	_space = weakref(geometry)

func invalidate() -> void:
	_revision = -1
	_decision_revision += 1
	_facility_areas.invalidate()

func changed(world: WorldState) -> void:
	if _decision_world==null or _decision_world.get_ref()!=world: return
	_decision_revision += 1
	_wait_dependencies.invalidate_kind("facility")
	_wait_dependencies.invalidate_kind("queue")

func begin_wait_observation(world: WorldState) -> void:
	_wait_observations.append(world)

func end_wait_observation() -> void:
	_wait_observations.pop_back()

func _prune_waiters(active: Dictionary) -> void:
	for id: String in _wait_results.keys():
		if active.has(id): continue
		_wait_results.erase(id)
		_wait_dependencies.remove(id)

func actor_changed(world: WorldState, id: String, old_floor: int, old_rect: Rect2, floor_id: int, rect: Rect2) -> void:
	if _wait_dependencies.waiters.is_empty() or _decision_world==null or _decision_world.get_ref()!=world: return
	_wait_dependencies.actor_changed(id,old_floor,old_rect,floor_id,rect)
	for key: String in _decision_basis.get("queue_actors",{}).get(id,{}):
		_wait_dependencies.invalidate("queue:"+key)

func reservation_changed(world: WorldState, id: String, previous_regions: Array = []) -> void:
	if _decision_world==null or _decision_world.get_ref()!=world: return
	_wait_dependencies.reservation_changed(id,world.facts.adaptations.get(id,{}),previous_regions)

func _wait_request(intent: Dictionary, definitions: Array, members: Array, extra: Dictionary) -> Array:
	return [intent.actor_id,intent.get("area",{}),intent.public_purpose,definitions,members,extra,intent.get("mode","auto"),intent.get("manual_facility_id",""),intent.get("arrived_tick",-1),intent.get("started_tick",-1),intent.has("ticket_id")]

func _observe_wait_dependencies(world: WorldState) -> Dictionary:
	var view: Dictionary = _decision_view(world)
	_refresh_wait_kinds(world,view)
	var pending: int = _wait_dependencies.pending_count()
	if pending==0: return view
	var changes: int = _wait_dependencies.refresh(_wait_dependency_value.bind(world,view))
	space.query_counts["public_wait_dependency_observations"] = int(space.query_counts.get("public_wait_dependency_observations",0))+1
	space.query_counts["public_wait_dependency_resources"] = int(space.query_counts.get("public_wait_dependency_resources",0))+pending
	space.query_counts["public_wait_dependency_changes"] = int(space.query_counts.get("public_wait_dependency_changes",0))+changes
	return view

func _refresh_wait_kinds(world: WorldState, view: Dictionary) -> void:
	var basis: Dictionary = {"moves":world.fact_revision("moves"),"relationships":world.fact_revision("relationships"),"geometry":world.geometry_revision,"availability":world.fact_revision("facility_availability"),"remodels":world.fact_revision("remodels"),"support":world.fact_revision("support_users"),"sessions":world.fact_revision("sessions"),"control":[space.navigation.connection_basis(world),"core:R15" in world.facts.research],"routing":space.navigation.routing_floor_basis(world),"environment":view.environment}
	if _wait_resource_basis.is_empty():
		_wait_resource_basis = basis
		return
	if basis.moves!=_wait_resource_basis.moves: _wait_dependencies.invalidate_kind("actor")
	if basis.relationships!=_wait_resource_basis.relationships: _wait_dependencies.invalidate_kind("relationship")
	if basis.geometry!=_wait_resource_basis.geometry:
		for kind: String in ["area","facility","floor","routing","control","environment"]: _wait_dependencies.invalidate_kind(kind)
	if basis.availability!=_wait_resource_basis.availability:
		_wait_dependencies.invalidate_kind("facility")
		_wait_dependencies.invalidate_kind("environment")
	if basis.remodels!=_wait_resource_basis.remodels: _wait_dependencies.invalidate_kind("facility")
	if basis.support!=_wait_resource_basis.support or basis.sessions!=_wait_resource_basis.sessions: _wait_dependencies.invalidate_kind("facility")
	if basis.control!=_wait_resource_basis.control: _wait_dependencies.invalidate_kind("control")
	if basis.routing!=_wait_resource_basis.routing: _wait_dependencies.invalidate_kind("routing")
	if not is_same(basis.environment,_wait_resource_basis.environment): _wait_dependencies.invalidate_kind("environment")
	_wait_resource_basis = basis

func area_valid(world: WorldState, reference: Dictionary, room_kinds: Array) -> bool:
	if region(world,reference).is_empty(): return false
	var room: Dictionary = world.facts.rooms.get(reference.get("room_id",""),{})
	return "" in room_kinds if room.is_empty() else str(room.kind) in room_kinds and not HospitalRemodel.blocked(world,str(room.id))

func should_recheck(world: WorldState, intent: Dictionary, definitions: Array, members: Array = [], extra: Dictionary = {}) -> bool:
	_observe_wait_dependencies(world)
	var saved: Dictionary = _wait_results.get(str(intent.id),{})
	if saved.is_empty():
		# A first attempt has no negative result to compare. Only a subsequent
		# failed selection records the complete current dependency signature.
		space.query_counts["public_wait_initial_rechecks"] = int(space.query_counts.get("public_wait_initial_rechecks",0))+1
		space.query_counts["public_wait_rechecks"] = int(space.query_counts.get("public_wait_rechecks",0))+1
		return true
	var dirty: bool = saved.request!=_wait_request(intent,definitions,members,extra) or _wait_dependencies.dirty(str(intent.id))
	if dirty: space.query_counts["public_wait_dirty_rechecks"] = int(space.query_counts.get("public_wait_dirty_rechecks",0))+1
	var repeat: bool = not dirty
	var counter: String = "public_wait_hits" if repeat else "public_wait_rechecks"
	space.query_counts[counter] = int(space.query_counts.get(counter,0))+1
	return not repeat

func remember_wait(world: WorldState, intent: Dictionary, definitions: Array, members: Array = [], extra: Dictionary = {}) -> void:
	_observe_wait_dependencies(world)
	var ids: Array = [str(intent.actor_id)] if members.is_empty() else members
	var floors: Array = space.navigation.observed_floors(world,ids)
	var local: int = int(intent.get("area",{}).get("floor_id",0))
	if local>0 and not local in floors:
		floors.append(local)
		floors.sort()
	# Keep one proof per shared resource. Individual unchanged waiters retain
	# only their request and reverse subscriptions, not another full signature.
	var observed: Dictionary = _capture_wait_dependencies(world,intent,definitions,members,floors)
	space.query_counts["public_wait_dependency_captures"] = int(space.query_counts.get("public_wait_dependency_captures",0))+1
	# Reservation removals publish their previous geometry from the owner's
	# existing index. Initialize it once before recording spatial subscribers.
	space.reservation_view(world)
	_wait_dependencies.remember(str(intent.id),observed.resources,int(intent.get("area",{}).get("floor_id",0)),observed.bounds)
	_wait_results[str(intent.id)] = {"request":_wait_request(intent,definitions,members,extra).duplicate(true)}

# One shared observation of actual ownership per changed dispatch boundary.
# Rows refer to original intents: phase changes are read from their sole owner.
# Retention is limited to the same world and the original patient/task owners.
# Staff and environment are copied by layout previews; equal values are sufficient
# only for these two owners. Geometry/availability remain watched live resources.
func _same_wait_owners(world: WorldState) -> bool:
	if _decision_facts.is_empty(): return false
	for field: String in ["actors","visits","tickets","sessions","ward_stays","waiting_life","staff_life","visitors","floor_guidance","connectors","relationships","research","patient_experience"]:
		if _decision_facts.has(field)!=world.facts.has(field): return false
		if world.facts.has(field) and not is_same(_decision_facts[field],world.facts[field]): return false
	return _decision_facts.get("staff",{})==world.facts.get("staff",{}) and _decision_facts.get("environment",{})==world.facts.get("environment",{})

func _decision_view(world: WorldState) -> Dictionary:
	if _decision_world==null or _decision_world.get_ref()!=world or not is_same(_decision_facts,world.facts):
		var retain: bool = _decision_world!=null and _decision_world.get_ref()==world and _same_wait_owners(world)
		_decision_world = weakref(world)
		_decision_facts = world.facts
		_decision_revision += 1
		_decision_basis = {}
		# A layout transaction may replace only the root and owned layout facts.
		# Retained negative answers still refresh every watched live resource below.
		if not retain:
			_wait_results.clear()
			_wait_dependencies.clear()
		else:
			space.query_counts["public_wait_fact_rebinds_preserved"] = int(space.query_counts.get("public_wait_fact_rebinds_preserved",0))+1
		_wait_resource_basis = {}
		_environment_basis = []
		_environment_rows = {}
		_fixed_environment_basis = []
		_fixed_environment_rows = {}
		if retain:
			for kind: String in ["actor","area","facility","queue","control","routing","floor","relationship","environment","reservation"]: _wait_dependencies.invalidate_kind(kind)
	var facility_environment: Dictionary = _facility_environment(world)
	var environment: Dictionary = _environment_view(world)
	var basis: Array = [_decision_revision,world.geometry_revision,world.fact_revision("support_users"),world.fact_revision("sessions")]
	if _decision_basis.get("basis",[])==basis and is_same(_decision_basis.get("facility_environment",{}),facility_environment) and is_same(_decision_basis.get("environment",{}),environment): return _decision_basis
	space.query_counts["public_decision_view_builds"] = int(space.query_counts.get("public_decision_view_builds",0))+1
	var users: Dictionary = {}
	for id: String in world.support_facility_ids(): users[id] = world.support_actor_ids(id)
	var queues: Dictionary = {}
	var queue_actors: Dictionary = {}
	var active: Dictionary = {}
	var current_intents: Array = _decision_basis.get("intents",[])
	if int(_decision_basis.get("revision",-1))!=_decision_revision:
		current_intents = _collect_intents(world)
	for intent: Dictionary in current_intents:
		active[str(intent.id)] = true
		var purpose: String = str(intent.get("public_purpose",""))
		var key: String = JSON.stringify([purpose,intent.get("area",{})],"",true,true)
		queues.get_or_add(key,[]).append(intent)
		for id: String in intent.get("staff_ids",[str(intent.actor_id)]): queue_actors.get_or_add(id,{})[key] = true
		if intent.get("phase","") in ["using","seated","returning"]:
			var id: String = str(intent.get("facility_id",""))
			if not id.is_empty(): users.get_or_add(id,[]).append(str(intent.get("actor_id","")))
	_prune_waiters(active)
	for session: Dictionary in world.facts.sessions.values():
		var used: String = str(session.get("facility_id",""))
		if not used.is_empty(): users.get_or_add(used,[]).append("session:"+str(session.get("id","")))
	var same_environment: bool = is_same(_decision_basis.get("environment",{}),environment)
	var same_facilities: bool = is_same(_decision_basis.get("facility_environment",{}),facility_environment)
	var environment_indices: Dictionary = _decision_basis.get("environment_indices",{}) if same_environment else {}
	var environment_matches: Dictionary = _decision_basis.get("environment_matches",{}) if same_environment and same_facilities else {}
	_decision_generation += 1
	_decision_basis = {"basis":basis,"revision":_decision_revision,"intents":current_intents,"users":users,"queues":queues,"queue_actors":queue_actors,"environment":environment,"environment_indices":environment_indices,"environment_matches":environment_matches,"facility_environment":facility_environment,"geometry_revision":world.geometry_revision,"generation":_decision_generation}
	return _decision_basis

func _environment_view(world: WorldState) -> Dictionary:
	var basis: Array = [world.geometry_revision,world.fact_revision("environment_sources"),world.fact_revision("environment"),world.fact_revision("maintenance"),world.fact_revision("sessions"),world.fact_revision("facility_availability")]
	if basis==_environment_basis: return _environment_rows
	_environment_basis = basis
	space.query_counts["public_environment_source_builds"] = int(space.query_counts.get("public_environment_source_builds",0))+1
	var environment: Dictionary = {}
	for floor_id: int in _fixed_environment(world): environment[floor_id] = _fixed_environment_rows[floor_id].duplicate()
	for session: Dictionary in world.facts.sessions.values():
		if not session.kind in ["outpatient","surgery","operate"]: continue
		var facility: Dictionary = world.facts.facilities.get(session.get("facility_id",""),{})
		if not facility.is_empty(): environment.get_or_add(int(facility.floor_id),[]).append([facility.cell.duplicate(),"machine",[facility.definition_id,facility.get("failed",false)]])
	for id: String in world.active_operation_ids("environment","orders",["completed","cancelled"]):
		var order: Dictionary = world.facts.environment.orders[id]
		if order.get("paused",false): continue
		for unit: Dictionary in order.get("units",[]):
			if unit.get("phase","")=="working" and not str(unit.get("worker_id","")).is_empty(): environment.get_or_add(int(order.floor_id),[]).append([unit.cell.duplicate(),"construction",unit.get("worker_id","")])
	for id: String in world.active_operation_ids("maintenance","upgrades",["completed","cancelled"]):
		var order: Dictionary = world.facts.maintenance.upgrades[id]
		if order.get("phase","")!="working": continue
		var facility: Dictionary = world.facts.facilities.get(order.get("facility_id",""),{})
		if not facility.is_empty(): environment.get_or_add(int(facility.floor_id),[]).append([facility.cell.duplicate(),"upgrade",facility.id])
	# Progress and worker clocks do not change an environmental observation.
	# Equal current sources retain their spatial indices and point matches.
	if environment!=_environment_rows: _environment_rows = environment
	return _environment_rows

func _fixed_environment(world: WorldState) -> Dictionary:
	var records: Dictionary = world.facts.get("environment",{})
	var basis: Array = [world.fact_revision("environment_sources"),records.get("surfaces",{}),records.get("dirt",{})]
	if not _fixed_environment_basis.is_empty() and basis[0]==_fixed_environment_basis[0] and is_same(basis[1],_fixed_environment_basis[1]) and is_same(basis[2],_fixed_environment_basis[2]): return _fixed_environment_rows
	_fixed_environment_basis = basis
	space.query_counts["public_fixed_environment_builds"] = int(space.query_counts.get("public_fixed_environment_builds",0))+1
	var rows: Dictionary = {}
	for collection: String in ["surfaces","dirt"]:
		for record: Dictionary in records.get(collection,{}).values():
			if collection=="dirt" and not str(record.get("bin_id","")).is_empty(): continue
			var value: Array = [record.surface,record.edge,record.material_id] if collection=="surfaces" else []
			rows.get_or_add(int(record.floor_id),[]).append([record.cell.duplicate(),collection,value])
	_fixed_environment_rows = rows
	return rows

func _facility_environment(world: WorldState) -> Dictionary:
	var records: Dictionary = world.facts.facilities
	var retained: Dictionary = _decision_basis.get("facility_environment",{})
	if not retained.is_empty() and int(retained.geometry_revision)==world.geometry_revision and is_same(retained.records,records) and int(retained.count)==records.size():
		space.query_counts["facility_environment_hits"] = int(space.query_counts.get("facility_environment_hits",0))+1
		return retained
	# Layout owners invalidate geometry when a facility moves. Only frozen
	# origins and identities persist; selected values are read from facts below.
	var rows: Dictionary = {}
	for facility: Dictionary in records.values():
		rows.get_or_add(int(facility.floor_id),[]).append([facility.cell.duplicate(),"facility",str(facility.id)])
	space.query_counts["facility_environment_builds"] = int(space.query_counts.get("facility_environment_builds",0))+1
	return {"records":records,"count":records.size(),"geometry_revision":world.geometry_revision,"rows":rows,"indices":{}}

func _capture_wait_dependencies(world: WorldState, intent: Dictionary, definitions: Array, members: Array, route_floors: Array) -> Dictionary:
	var observed: Dictionary = {"resources":{},"bounds":[]}
	var view: Dictionary = _decision_view(world)
	var ids: Array = [str(intent.actor_id)] if members.is_empty() else members
	for id: String in ids:
		_watch_wait(observed,"actor",id,_wait_actor_value(world,id))
	var reference: Dictionary = intent.get("area",{})
	_watch_wait(observed,"control","",[space.navigation.connection_basis(world),"core:R15" in world.facts.research])
	var points: Array = []
	var observed_points: Dictionary = {}
	var other_ids: Dictionary = {}
	var reservations: Dictionary = {}
	space._ensure_actor_index(world)
	var area: Dictionary = region(world,reference)
	_watch_wait(observed,"area",JSON.stringify(reference,"",true,true),_wait_area_value(world,reference),{"area":reference})
	var route_dependent: bool = intent.public_purpose=="rest" or definitions.is_empty()
	for number: int in _facility_members(area,definitions):
		var facility_id: String = str(area.facilities[number])
		var users: Array = view.users.get(facility_id,[])
		var reservation: Dictionary = world.facts.get("staff_life",{}).get("reservations",{}).get(facility_id,{})
		var adaptation: Dictionary = world.facts.adaptations.get(facility_id,{})
		var facility_basis: Array = _wait_facility_value(world,view,facility_id)
		_watch_wait(observed,"facility",facility_id,facility_basis)
		var occupied: bool = false
		for owner: String in users:
			if not owner in ids: occupied = true
		if occupied or not reservation.is_empty() or (not adaptation.is_empty() and not str(adaptation.get("actor_id","")) in ids): continue
		route_dependent = true
		# Observe only the work places consumed here, with the same adaptation
		# overrides as facility_layout; the remaining facility state is above.
		var layout: Dictionary=space.facility_layout(world,facility_id)
		var patient_cell: Array = layout.patient_cell
		var operator_cells: Array = layout.get("operator_cells",[])
		var repair_cell: Array = layout.get("repair_cell",patient_cell)
		for point: Array in [patient_cell]+operator_cells+[repair_cell]:
			# This synchronous observation consumes a set union around identical
			# points. Patient/repair/operator aliases do not create new facts.
			if observed_points.has(point): continue
			observed_points[point] = true
			points.append(point)
	var reach: float = maxf(6.0,float(space.clearance(world.facts.actors[ids[0]]))+1.0)
	var bounds: Array[Rect2] = []
	for point: Array in points:
		bounds.append(Rect2(Vector2(float(point[0]),float(point[1])),Vector2.ONE).grow(reach))
	if (intent.public_purpose=="rest" or definitions.is_empty()) and not area.is_empty():
		# Tea is a real free standing place, including a region with no chairs.
		# Its availability can change when any body/reservation leaves that area.
		bounds.append(Rect2(area.bounds).grow(float(space.clearance(world.facts.actors[ids[0]]))+1.0))
	observed.bounds = bounds
	if not bounds.is_empty(): _add_dynamic_dependencies(world,int(reference.floor_id),bounds,ids,other_ids,reservations)
	if route_dependent:
		# A failed route may recover through a remote floor. Retain the exact
		# static sources actually searched, plus newly declared routing stops.
		for floor_id: int in route_floors:
			var version: String = space._navigation.floor_static_version(space,world,floor_id)
			_watch_wait(observed,"floor",str(floor_id),[version])
		_watch_wait(observed,"routing","",[space.navigation.routing_floor_basis(world)])
	# Queue eligibility cannot make an occupied seat available. Its owners,
	# reservations and adaptations are already observed above; their release
	# restores the complete queue dependencies on this same dispatch boundary.
	# A patient's visitor-yield preview sets route_dependent even while occupied.
	if route_dependent or intent.public_purpose!="seat":
		var queue_key: String = JSON.stringify([intent.public_purpose,reference],"",true,true)
		var queue: Array = view.queues.get(queue_key,[])
		_watch_wait(observed,"queue",queue_key,_wait_queue_value(world,queue),{"purpose":intent.public_purpose,"area":reference})
	var sorted_ids: Array = other_ids.keys()
	sorted_ids.sort()
	for id: String in sorted_ids:
		var pair: Array = [str(intent.actor_id),id]
		pair.sort()
		_watch_wait(observed,"actor",id,_wait_actor_value(world,id))
		_watch_wait(observed,"relationship",":".join(pair),[world.facts.get("relationships",{}).get(":".join(pair),{})])
	var reservation_ids: Array = reservations.keys()
	reservation_ids.sort()
	for id: String in reservation_ids:
		_watch_wait(observed,"reservation",id,reservations[id])
	var samples: Array = _environment_samples(view,int(reference.get("floor_id",-1)),points)
	_watch_wait(observed,"environment",JSON.stringify([reference.get("floor_id",-1),points]),samples,{"floor":int(reference.get("floor_id",-1)),"points":points})
	return observed

func _watch_wait(observed: Dictionary, kind: String, id: String, value: Array, context: Dictionary = {}) -> void:
	var source: Dictionary = context.duplicate()
	source.kind = kind
	source.id = id
	source.value = value
	observed.resources[kind+":"+id] = source

func _wait_actor_value(world: WorldState, id: String) -> Array:
	var actor: Dictionary = world.facts.actors.get(id,{})
	if actor.is_empty(): return []
	return [id,space.body(actor),actor.location,actor.get("posture","standing"),actor.get("facing",0.0),world.facts.moves.has(id)]

func _wait_area_value(world: WorldState, reference: Dictionary) -> Array:
	var room: Dictionary = world.facts.rooms.get(reference.get("room_id",""),{})
	var area: Dictionary = region(world,reference)
	return [room.get("kind",""),room.get("origin",[]),room.get("size",[]),room.get("wall_edges",[]),area.get("geometry",""),area.get("facilities",[])]

func _wait_facility_value(world: WorldState, view: Dictionary, id: String) -> Array:
	var facility: Dictionary = world.facts.facilities.get(id,{})
	if facility.is_empty(): return []
	var reservation: Dictionary = world.facts.get("staff_life",{}).get("reservations",{}).get(id,{})
	var adaptation: Dictionary = world.facts.adaptations.get(id,{})
	var layout: Dictionary=space.facility_layout(world,id)
	return [id,facility.definition_id,facility.cell,layout.footprint,facility.get("rotation",0),layout.get("patient_cell",[]),layout.get("operator_cells",[]),layout.get("repair_cell",[]),layout.get("operator_clearances",[]),facility.get("failed",false),HospitalRemodel.blocked(world,id),view.users.get(id,[]),reservation.get("id",""),reservation.get("staff_ids",[]),adaptation.get("actor_id",""),adaptation.get("staff_ids",[]),adaptation.get("regions",[])]

func _wait_queue_value(world: WorldState, queue: Array) -> Array:
	var result: Array = []
	for intent: Dictionary in queue:
		if int(intent.get("arrived_tick",-1))<0 or not intent.get("phase","") in ["local_wait","local_travel","manual_wait"]: continue
		var bodies: Array = []
		for id: String in intent.get("staff_ids",[str(intent.actor_id)]):
			if not world.facts.actors.has(id): continue
			var actor: Dictionary = world.facts.actors[id]
			bodies.append([id,space.body(actor),actor.get("posture","standing"),actor.get("facing",0.0)])
		result.append([intent.id,intent.arrived_tick,intent.phase,intent.get("facility_id",""),intent.get("mode","auto"),intent.get("manual_facility_id",""),bodies])
	return result

func _wait_dependency_value(source: Dictionary, world: WorldState, view: Dictionary) -> Array:
	match str(source.kind):
		"actor": return _wait_actor_value(world,str(source.id))
		"area": return _wait_area_value(world,source.area)
		"facility": return _wait_facility_value(world,view,str(source.id))
		"queue": return _wait_queue_value(world,view.queues.get(source.id,[]))
		"control": return [space.navigation.connection_basis(world),"core:R15" in world.facts.research]
		"routing": return [space.navigation.routing_floor_basis(world)]
		"floor": return [space._navigation.floor_static_version(space,world,int(source.id))]
		"relationship": return [world.facts.get("relationships",{}).get(source.id,{})]
		"environment": return _environment_samples(view,int(source.floor),source.points)
		"reservation":
			var reservation: Dictionary = world.facts.adaptations.get(source.id,{})
			return [] if reservation.is_empty() else [source.id,reservation.get("actor_id",""),reservation.get("staff_ids",[]),reservation.get("regions",[])]
	return []

func _environment_samples(view: Dictionary, floor_id: int, points: Array) -> Array:
	var result: Array = []
	var matched: Dictionary = _environment_matches(view,floor_id,points)
	var facilities: Dictionary = view.get("facility_environment",{})
	if not facilities.is_empty():
		var rows: Array = facilities.rows.get(floor_id,[])
		for number: int in matched.facilities:
			var row: Array = rows[number]
			var facility: Dictionary = facilities.records[row[2]]
			result.append([row[0],"facility",[facility.id,facility.definition_id,facility.get("failed",false)]])
	var samples: Array = view.environment.get(floor_id,[])
	for number: int in matched.samples: result.append(samples[number])
	return result

func _environment_matches(view: Dictionary, floor_id: int, points: Array) -> Dictionary:
	if points.is_empty(): return {"facilities":[],"samples":[]}
	var matches: Dictionary = view.get_or_add("environment_matches",{})
	var entries: Array = matches.get_or_add(floor_id,[])
	for entry: Dictionary in entries:
		if entry.points!=points: continue
		space.query_counts["public_wait_environment_match_hits"] = int(space.query_counts.get("public_wait_environment_match_hits",0))+1
		return entry.result
	var facilities: Dictionary = view.get("facility_environment",{})
	var result: Dictionary = {"facilities":[],"samples":[]}
	if not facilities.is_empty(): result.facilities = _environment_sample_indices(facilities.rows.get(floor_id,[]),facilities.indices,floor_id,points)
	result.samples = _environment_sample_indices(view.environment.get(floor_id,[]),view.environment_indices,floor_id,points)
	# Complete point keys remain distinct. Equal source-ordered index unions
	# borrow the existing result; current values and actor facts remain live.
	for entry: Dictionary in entries:
		if entry.result==result:
			result = entry.result
			break
	entries.append({"points":points.duplicate(true),"result":result})
	space.query_counts["public_wait_environment_match_builds"] = int(space.query_counts.get("public_wait_environment_match_builds",0))+1
	return result

func _environment_sample_indices(samples: Array, indices: Dictionary, floor_id: int, points: Array) -> Array:
	if points.is_empty() or samples.is_empty(): return []
	if not indices.has(floor_id):
		var created: BodyIndex = BodyIndex.new()
		for number: int in samples.size():
			var cell: Array = samples[number][0]
			# Unit rectangles are broadphase proxies for sample origins only.
			# Exact original Manhattan distance below decides inclusion.
			created.update(str(number),floor_id,Rect2(Vector2(float(cell[0]),float(cell[1])),Vector2.ONE))
		indices[floor_id] = created
	var index: BodyIndex = indices[floor_id]
	var origins: Dictionary = {}
	for point: Array in points: origins[point] = true
	var matched: Dictionary = {}
	for point: Array in origins:
		# Padding keeps exact eight-cell boundaries inside the broadphase,
		# including fractional coordinates and float32 rectangle rounding.
		var bounds: Rect2 = Rect2(Vector2(float(point[0]),float(point[1])),Vector2.ONE).grow(9.0)
		for id: String in index.candidates(floor_id,bounds):
			var number: int = int(id)
			if matched.has(number): continue
			var cell: Array = samples[number][0]
			if absf(float(cell[0])-float(point[0]))+absf(float(cell[1])-float(point[1]))<=8.0: matched[number] = true
	var ordered: Array = matched.keys()
	ordered.sort()
	return ordered

func _add_dynamic_dependencies(world: WorldState, floor_id: int, bounds: Array[Rect2], members: Array, actors: Dictionary, reservations: Dictionary) -> void:
	if bounds.is_empty(): return
	for id: String in space._actor_index.candidates_in_regions(floor_id,bounds,members): actors[id] = true
	for region: Dictionary in space._reservation_regions_many(world,floor_id,bounds):
		if reservations.has(region.reservation_id): continue
		var reservation: Dictionary = region.reservation
		reservations[region.reservation_id] = [region.reservation_id,reservation.get("actor_id",""),reservation.get("staff_ids",[]),reservation.get("regions",[])]
	space.query_counts["public_wait_dependency_batches"] = int(space.query_counts.get("public_wait_dependency_batches",0))+1
	space.query_counts["public_wait_dependency_rectangles"] = int(space.query_counts.get("public_wait_dependency_rectangles",0))+bounds.size()

func facility_changed(world: WorldState, before: Dictionary, after: Dictionary) -> void:
	var footprint_changed: bool=before.get("footprint")!=after.get("footprint")
	var posts_changed: bool=before.get("operator_cells")!=after.get("operator_cells") or before.get("operator_clearances")!=after.get("operator_clearances")
	var patient_changed: bool=before.get("patient_cell")!=after.get("patient_cell")
	var waiting_points_changed: bool=posts_changed or patient_changed or before.get("repair_cell")!=after.get("repair_cell")
	if footprint_changed or waiting_points_changed:
		_geometry_fits.clear()
		_entry_geometry.clear()
	if posts_changed:
		_wait_results.clear()
		_wait_dependencies.clear()
		_decision_revision+=1
	# Area boundaries depend on the physical footprint. A changed post affects
	# where someone may stop, while the facility's region and entrance persist.
	if footprint_changed: invalidate()
	elif patient_changed: _decision_revision+=1
	if waiting_points_changed and not _wait_geometry.is_empty():
		if _world!=null and _world.get_ref()==world and _revision==world.geometry_revision and is_same(_facility_areas._facts,world.facts):
			_update_work_points(_wait_geometry,before,before,false)
			_update_work_points(_wait_geometry,after,after,true)
		else:
			_wait_geometry.clear()

func for_facility(world: WorldState, facility_id: String) -> Dictionary:
	_ensure(world)
	return _by_facility[facility_id].ref.duplicate(true) if _by_facility.has(facility_id) else {}

func _ensure(world: WorldState, _requested_floor: int = 0) -> void:
	if not _facility_areas.refresh(world,space): return
	_world=weakref(world)
	_revision=world.geometry_revision
	_regions=_facility_areas.regions
	_by_facility=_facility_areas.by_facility
	_regions_by_definition.clear(); _derived_floors.clear(); _floor_regions.clear()
	for floor_id: int in _facility_areas.by_floor:
		_derived_floors[floor_id]=true
		_floor_regions[floor_id]={"by_cell":{}}
		for point: Vector2i in _facility_areas.by_floor[floor_id]:
			_floor_regions[floor_id].by_cell[point]=_facility_areas.by_floor[floor_id][point][0]
	for number: int in _regions.size():
		for definition: String in _regions[number].facility_definitions:
			_regions_by_definition.get_or_add(definition,[]).append(number)
	_wait_geometry.clear(); _geometry_fits.clear(); _entry_geometry.clear()

func public_point(world: WorldState, floor_id: int, point: Vector2i) -> bool:
	_ensure(world,floor_id)
	return _facility_areas.public_point(world,floor_id,point)

func nearby_waiting_point(world: WorldState, actor_id: String, keep_safe_position: bool = false) -> Dictionary:
	var actor: Dictionary=world.facts.actors[actor_id]
	if actor.location.kind!="floor": return {}
	var floor_id: int=int(actor.location.floor_id)
	var origin: Vector2=Vector2(float(actor.location.cell[0]),float(actor.location.cell[1]))
	var geometry: Dictionary={}
	if keep_safe_position:
		_ensure(world,floor_id)
		geometry=_entry_geometry_view(world,actor,{"ref":{"floor_id":floor_id}})
		var current:=Vector2i(roundi(origin.x),roundi(origin.y))
		if _safe_wait_at(world,actor_id,floor_id,current,origin,actor,geometry): return {}
	var nearby: Array[Vector2i]=[]
	var room_use: HospitalRoomUse = space.room_use
	room_use._ensure(world)
	for y: int in range(ceili(origin.y-3.0),floori(origin.y+3.0)+1):
		for x: int in range(ceili(origin.x-3.0),floori(origin.x+3.0)+1):
			var point := Vector2i(x,y)
			if origin.distance_squared_to(Vector2(point))<=9.0 and room_use._public_point(world,floor_id,point):
				nearby.append(point)
	if nearby.is_empty(): return {}
	_sort_floor_waiting_points(nearby,origin)
	if geometry.is_empty():
		_ensure(world,floor_id)
		geometry=_entry_geometry_view(world,actor,{"ref":{"floor_id":floor_id}})
	for point: Vector2i in nearby:
		if not _safe_wait_at(world,actor_id,floor_id,point,Vector2(point),actor,geometry): continue
		var cell: Array=[point.x,point.y]
		if space.can_reach(world,actor_id,floor_id,cell):
			return {"floor_id":floor_id,"cell":cell}
	return {}

# Complete public candidates have exact integer coordinates in 0..95.
# Keep the original Vector2 distance precision and literal y/x tie order.
func _sort_floor_waiting_points(points: Array, origin: Vector2) -> void:
	var decorated: Array[Vector3]=[]
	for point: Vector2i in points:
		var distance: float=origin.distance_squared_to(Vector2(point))
		decorated.append(Vector3(distance,point.y,point.x))
	decorated.sort()
	for i: int in decorated.size():
		points[i]=Vector2i(int(decorated[i].z),int(decorated[i].y))
	# Release temporary ordering keys before live safety/reachability checks.
	decorated.clear()

func room_exit_point(world: WorldState, actor_id: String) -> Dictionary:
	var actor: Dictionary=world.facts.actors[actor_id]
	if actor.location.kind!="floor": return {}
	var floor_id: int=int(actor.location.floor_id)
	var origin:=Vector2i(floori(actor.location.cell[0]),floori(actor.location.cell[1]))
	var room_id: String=space.room_use.room_at(world,floor_id,origin)
	if room_id.is_empty():
		if safe_wait(world,actor_id,floor_id,actor.location.cell): return {"floor_id":floor_id,"cell":actor.location.cell.duplicate()}
		return {}
	# Door approaches already have a bounded layout index. A usable public
	# stop does not require another piece of furniture to generate an area.
	var points: Array=space.room_use.waiting_cells(world,room_id).duplicate()
	points.sort_custom(func(a:Vector2i,b:Vector2i)->bool:return origin.distance_squared_to(a)<origin.distance_squared_to(b) if origin.distance_squared_to(a)!=origin.distance_squared_to(b) else (a.y<b.y if a.y!=b.y else a.x<b.x))
	for point: Vector2i in points:
		if not space.room_use.room_at(world,floor_id,point).is_empty(): continue
		var cell: Array=[point.x,point.y]
		if not safe_wait(world,actor_id,floor_id,cell): continue
		if space.travel_quote(world,actor_id,floor_id,cell).get("ok",false): return {"floor_id":floor_id,"cell":cell}
	return {}









func _cell_region(floor_id: int, point: Vector2i) -> Dictionary:
	# The outer Dictionary keeps the complete 64-bit floor identity. Coordinates
	# already use Vector2i throughout region derivation, including its fallback.
	return _floor_regions.get(floor_id,{}).get("by_cell",{}).get(point,{})

func region(world: WorldState, reference: Dictionary) -> Dictionary:
	_ensure(world,int(reference.get("floor_id",0)))
	var area: Dictionary=_by_facility.get(str(reference.get("facility_id","")),{})
	return area if not area.is_empty() and area.ref==reference else {}

func contains(world: WorldState, reference: Dictionary, actor_id: String) -> bool:
	var area: Dictionary = region(world,reference)
	var actor: Dictionary = world.facts.actors[actor_id]
	return not area.is_empty() and _contains_actor(actor,area)

func _contains_actor(actor: Dictionary, area: Dictionary) -> bool:
	return actor.location.kind=="floor" and int(actor.location.floor_id)==int(area.ref.floor_id) and _contains_point(actor,area,ConvoyTrail.point(actor.location.cell))

func current_area(world: WorldState, actor_id: String) -> Dictionary:
	var actor: Dictionary = world.facts.actors[actor_id]
	if actor.location.kind!="floor": return {}
	_ensure(world,int(actor.location.floor_id))
	var point: Vector2i = Vector2i(roundi(actor.location.cell[0]),roundi(actor.location.cell[1]))
	return _cell_region(int(actor.location.floor_id),point).get("ref",{}).duplicate(true)

func facilities(world: WorldState, reference: Dictionary, definitions: Array) -> Array:
	var area: Dictionary = region(world,reference)
	return [] if area.is_empty() else _facilities(world,area,definitions)

func _facilities(world: WorldState, area: Dictionary, definitions: Array) -> Array:
	var result: Array = []
	var selected: PackedInt32Array = _facility_members(area,definitions)
	space.query_counts["public_facility_candidates"] = int(space.query_counts.get("public_facility_candidates",0))+selected.size()
	for number: int in selected:
		var id: String = str(area.facilities[number])
		var facility: Dictionary = world.facts.facilities[id]
		if not facility.get("failed",false) and not HospitalRemodel.blocked(world,id): result.append(id)
	return result

func _facility_members(area: Dictionary, definitions: Array) -> PackedInt32Array:
	# Membership is static; both availability and waiting dependencies consume
	# the complete original order. This view never filters failure/ownership.
	var selected: PackedInt32Array = PackedInt32Array()
	var seen: Dictionary = {}
	var definitions_index: Dictionary = area.get("facility_definitions",{})
	for definition: String in definitions:
		if seen.has(definition): continue
		seen[definition] = true
		selected.append_array(definitions_index.get(definition,PackedInt32Array()))
	selected.sort()
	return selected

func _candidate_regions(definitions: Array) -> Array:
	# The complete static membership only excludes regions with no requested
	# definition. Availability, room purpose and actual use remain live below.
	var selected: Dictionary = {}
	for definition: String in definitions:
		for number: int in _regions_by_definition.get(definition,[]): selected[number] = true
	var numbers: Array = selected.keys()
	numbers.sort()
	var result: Array = []
	for number: int in numbers: result.append(_regions[number])
	space.query_counts["public_region_definition_index_hits"] = int(space.query_counts.get("public_region_definition_index_hits",0))+1
	return result

func _body_key(world: WorldState, members: Array) -> String:
	var bodies: Array = []
	for id: String in members: bodies.append(space.body(world.facts.actors[id]))
	space.query_counts["public_fit_body_key_preparations"] = int(space.query_counts.get("public_fit_body_key_preparations",0))+1
	return JSON.stringify(bodies)

func compatible_geometry(world: WorldState, reference: Dictionary, definitions: Array, members: Array) -> bool:
	var local: Array = facilities(world,reference,definitions)
	if local.is_empty(): return false
	var key: String = _body_key(world,members)
	for id: String in local:
		var fits: Dictionary = _geometry_fits.get_or_add(id,{})
		if not fits.has(key): fits[key] = space.facility_geometry_quote(world,id,members[0],members.slice(1)).ok
		if fits[key]: return true
	return false

func select(world: WorldState, actor_id: String, definitions: Array, room_kinds: Array, purpose: String, members: Array = [], maximum_travel_ticks: int = 9223372036854775807, selected_entries: Dictionary = {}, current_floor_only: bool = false, excluded_rooms: Array = [], failed_targets: Array = []) -> Dictionary:
	var actor: Dictionary = world.facts.actors[actor_id]
	# Support exit owns the real height, pose and origin until it finishes.
	# Public destinations are selected only after that ordinary handoff.
	if actor.location.kind!="floor" or actor.get("posture","standing")=="lying": return {}
	var floor_id: int = int(actor.location.floor_id)
	var local_facility: bool = purpose in ["water","toilet","rest","sleep","recreation"]
	var water: bool = purpose=="water"
	var travellers: Array = [actor_id] if members.is_empty() else members
	if local_facility:
		for id: String in travellers:
			var location: Dictionary = world.facts.actors[id].location
			if location.kind!="floor" or int(location.floor_id)!=floor_id: return {}
	# Furniture-free standing areas remain valid for rest/return-to-waiting.
	# Other purposes cannot select a region without a requested definition.
	# Reuse the world's layout-owned type index instead of enumerating every
	# facility for each selection. Failure and occupancy remain live below.
	if not purpose in ["rest","waiting"]:
		var present: bool = false
		for definition: String in definitions:
			if not world.facility_ids(definition).is_empty(): present = true; break
		if not present: return {}
	_ensure(world)
	var best: Dictionary = {}
	var best_entries: Dictionary = {}
	var body_key: String = ""
	# Rest and return-to-waiting also permit a safe standing region without furniture.
	var candidates: Array = _regions if purpose in ["rest","waiting"] else _candidate_regions(definitions)
	if local_facility or current_floor_only:
		candidates = candidates.filter(func(area: Dictionary)->bool: return int(area.ref.floor_id)==floor_id)
	if local_facility and candidates.is_empty(): return {}
	var nearby_first: bool = purpose in ["seat","waiting","water"]
	if nearby_first:
		var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
		var ranked: Array = []
		for candidate: Dictionary in candidates:
			var reference: Dictionary = candidate.ref
			ranked.append([
				not _contains_actor(actor,candidate),
				absi(int(reference.floor_id)-floor_id),
				origin.distance_squared_to(ConvoyTrail.point(reference.anchor)),
				str(reference.facility_id),
				candidate,
			])
		ranked.sort_custom(func(a: Array,b: Array) -> bool:
			if a[0]!=b[0]: return not a[0]
			if a[1]!=b[1]: return a[1]<b[1]
			if a[2]!=b[2]: return a[2]<b[2]
			return a[3]<b[3])
		candidates = []
		for row: Array in ranked: candidates.append(row[4])
	if purpose=="toilet":
		var by_room: Dictionary={}
		for area: Dictionary in candidates: by_room.get_or_add(str(area.ref.room_id),[]).append(area)
		var random_rooms: Array=by_room.keys()
		candidates=[]
		while not random_rooms.is_empty():
			var index: int=world.draw("guidance",random_rooms.size())
			candidates.append_array(by_room[random_rooms.pop_at(index)])
	space.query_counts["public_select_regions_total"] = int(space.query_counts.get("public_select_regions_total",0))+_regions.size()
	space.query_counts["public_select_regions_visited"] = int(space.query_counts.get("public_select_regions_visited",0))+candidates.size()
	# The caller may already own this unchanged, real-body enumeration. Its
	# actor index is reusable; this child still gets independent query views.
	if not water: space.begin_dynamic_route_query(world)
	# This owner is about to compare multiple real destinations for one body.
	# Prepare its complete structural costs explicitly; ordinary quotes and
	# group/permission queries retain their existing independent paths.
	if not nearby_first and candidates.size()>1 and (members.is_empty() or members==[actor_id]):
		space._navigation.prepare_structural_fields(space,world,[actor_id])
	for area: Dictionary in candidates:
		if str(area.ref.room_id) in excluded_rooms: continue
		var room: Dictionary = world.facts.rooms.get(area.ref.room_id,{})
		if not room.get("open_intent",true): continue
		if not room.is_empty() and (not str(room.kind) in room_kinds or HospitalRemodel.blocked(world,area.ref.room_id)): continue
		if room.is_empty() and not "" in room_kinds: continue
		var local: Array = _facilities(world,area,definitions)
		if not local.is_empty() and body_key.is_empty(): body_key = _body_key(world,travellers)
		local = local.filter(func(id: String)->bool:
			if _geometry_fits.get(id,{}).get(body_key,true)==false: return false
			if water and not failed_targets.is_empty() and [floor_id,space.facility_layout(world,id).patient_cell] in failed_targets: return false
			if not water and maximum_travel_ticks<9223372036854775807 and space.facility_travel_lower_bound_ticks(world,id,actor_id)>maximum_travel_ticks: return false
			var definition: Dictionary = space.content.facility_definition(world.facts.facilities[id].definition_id)
			var capacity: Dictionary = definition.get("adapter_capacity",definition)
			for member: String in travellers:
				var body: Dictionary = world.facts.actors[member]
				if space.clearance(body)>int(capacity.get("max_clearance_cells",96)) or float(space.body(body).height_m)>float(capacity.get("max_height_m",INF)): return false
			return true)
		if local.is_empty() and not purpose in ["rest","waiting"]: continue
		var inside: bool = _contains_actor(actor,area)
		if water:
			var entry: Dictionary = _water_entry(world,actor,area,failed_targets)
			if entry.is_empty(): continue
			entry.area = area.ref.duplicate(true)
			return entry
		var travel_limit: int = maximum_travel_ticks
		if not best.is_empty():
			if best.inside and not inside: continue
			if inside==bool(best.inside): travel_limit = mini(travel_limit,int(best.travel_ticks))
		# Equal bounds remain candidates: the original stable area tie-break
		# and the slowest member's actual journey still decide the winner.
		var point: Dictionary = _arrival_point(world,actor,area,inside,travel_limit,purpose=="sleep")
		if point.is_empty(): continue
		var entries: Dictionary = {actor_id:point.duplicate(true)}
		var all_reachable: bool = true
		for member: String in travellers:
			if member==actor_id: continue
			var companion: Dictionary = world.facts.actors[member]
			var entry: Dictionary = _arrival_point(world,companion,area,_contains_actor(companion,area),travel_limit)
			if entry.is_empty(): all_reachable = false; break
			entries[member] = entry
			point.travel_ticks = maxi(int(point.travel_ticks),int(entry.travel_ticks))
		if not all_reachable: continue
		point.area = area.ref.duplicate(true)
		point.inside = inside
		if best.is_empty() or _earlier(point,best):
			best = point
			best_entries = entries
		if nearby_first or purpose=="toilet": break
	if not water: space.end_route_query()
	selected_entries.merge(best_entries,true)
	return best

static func _earlier(a: Dictionary,b: Dictionary) -> bool:
	if a.inside!=b.inside: return a.inside
	if a.travel_ticks!=b.travel_ticks: return a.travel_ticks<b.travel_ticks
	return JSON.stringify(a.area)<JSON.stringify(b.area)

func waiting_point(world: WorldState, actor_id: String, reference: Dictionary, maximum_travel_ticks: int = 9223372036854775807) -> Dictionary:
	space.begin_route_query(world,{},false)
	var result: Dictionary = _waiting_point(world,actor_id,reference,maximum_travel_ticks)
	space.end_route_query()
	return result

# Arrival is a structural journey into a region, not a claim on a free cell.
# A body already inside has arrived even if it still needs to leave a doorway.
func arrival_point(world: WorldState, actor_id: String, reference: Dictionary, maximum_travel_ticks: int = 9223372036854775807, prefer_open_edge: bool = false) -> Dictionary:
	var area: Dictionary = region(world,reference)
	if area.is_empty(): return {}
	var actor: Dictionary = world.facts.actors[actor_id]
	return _arrival_point(world,actor,area,_contains_actor(actor,area),maximum_travel_ticks,prefer_open_edge)

func _water_entry(world: WorldState, actor: Dictionary, area: Dictionary, failed_targets: Array) -> Dictionary:
	var floor_id: int = int(area.ref.floor_id)
	if actor.location.kind!="floor" or int(actor.location.floor_id)!=floor_id or actor.get("posture","standing")=="lying": return {}
	if _contains_actor(actor,area): return {"floor_id":floor_id,"cell":actor.location.cell.duplicate()}
	var geometry: Dictionary = _entry_geometry_view(world,actor,area)
	var points: Array = _arrival_points(world,actor,area,geometry).duplicate()
	_sort_floor_waiting_points(points,ConvoyTrail.point(actor.location.cell))
	for point: Vector2i in points:
		for target: Dictionary in _arrival_targets(world,actor,area,point,geometry.geometry):
			if not [floor_id,target.cell] in failed_targets: return {"floor_id":floor_id,"cell":target.cell}
	return {}

func _arrival_point(world: WorldState, actor: Dictionary, area: Dictionary, inside: bool, maximum_travel_ticks: int, prefer_open_edge: bool = false) -> Dictionary:
	if actor.location.kind!="floor" or actor.get("posture","standing")=="lying": return {}
	var actor_id: String = str(actor.id)
	var floor_id: int = int(area.ref.floor_id)
	if inside: return {"floor_id":floor_id,"cell":actor.location.cell.duplicate(),"travel_ticks":0,"inside":true}
	var geometry: Dictionary = _entry_geometry_view(world,actor,area)
	var points: Array = _arrival_points(world,actor,area,geometry).duplicate()
	if prefer_open_edge:
		# A sleeper approaches a local room on foot. A wall-facing corner
		# can be reachable from inside without being an entrance to the area.
		var query: RouteClearance = geometry.geometry
		var size: int = space.clearance(actor)
		var entrances: Array = points.filter(func(point: Vector2i) -> bool:
			for direction: Vector2i in BuildGeometry.DIRECTIONS:
				var outside: Vector2i = point+direction
				if not _contains_arrival_envelope(area,outside,size) and query.reason(outside).is_empty() and query.edge_reason(outside,point).is_empty(): return true
			return false)
		if not entrances.is_empty(): points = entrances
	_sort_floor_waiting_points(points,ConvoyTrail.point(actor.location.cell))
	var start := Vector2i(roundi(actor.location.cell[0]),roundi(actor.location.cell[1]))
	# Grid walks are orthogonal and connector anchors keep their coordinates.
	# Round up the walking budget so the route quote still decides the boundary.
	var walking_budget: float = INF
	if maximum_travel_ticks<HospitalTransit.MAX_TICK:
		walking_budget = ceilf(float(maximum_travel_ticks)*WorldState.TICK_SECONDS*space.walking_speed(actor))
	var same_floor_budget: bool = walking_budget<INF and int(actor.location.floor_id)==floor_id
	var late_goal: Vector2i
	var excess_walk: float = 0.0
	space.begin_route_query(world,{},false)
	for point: Vector2i in points:
		for target: Dictionary in _arrival_targets(world,actor,area,point,geometry.geometry):
			var cell: Array = target.cell
			var goal := Vector2i(int(cell[0]),int(cell[1]))
			if absi(goal.x-start.x)+absi(goal.y-start.y)>walking_budget: continue
			# A clear connection bounds how much earlier this entrance can
			# be reached than the entrance already known to be too far away.
			if absi(goal.x-late_goal.x)+absi(goal.y-late_goal.y)<excess_walk and FloorNavigation._inside(goal):
				if space.navigation._grid_stub(world,actor,floor_id,Vector2(goal),Vector2(late_goal)).ok: continue
			space.query_counts["public_arrival_quotes"] = int(space.query_counts.get("public_arrival_quotes",0))+1
			var route: Dictionary = space.travel_quote(world,actor_id,floor_id,cell)
			if not route.ok or not route.has("travel_ticks"): continue
			var ticks: int = HospitalTransit._add(int(route.travel_ticks),int(target.remaining_ticks))
			if ticks<0 or ticks>maximum_travel_ticks:
				if same_floor_budget and excess_walk<=0.0 and float(route.walking_distance)>walking_budget:
					# Only a complete ground walk can bound the other entrances.
					var direct: Dictionary = space.navigation._floor_route(world,actor,floor_id,start,goal,[],{},true,{},true,true)
					if direct.ok:
						late_goal = goal
						excess_walk = float(direct.walking_distance)-walking_budget
				continue
			var arrival: Dictionary = {"floor_id":floor_id,"cell":cell,"travel_ticks":ticks,"inside":false}
			if int(target.remaining_ticks)>0: arrival.entry_cell = [point.x,point.y]
			space.end_route_query()
			return arrival
	space.end_route_query()
	return {}

# An integer goal can itself be the fractional departure stub. If its actual
# final facing would still straddle the region, first walk to an adjacent
# structural approach. The original task then continues into the region;
# neither this waypoint nor its estimate is an arrival or a waiting claim.
func _arrival_targets(world: WorldState, actor: Dictionary, area: Dictionary, point: Vector2i, query: RouteClearance) -> Array:
	var direct: Array = [{"cell":[point.x,point.y],"remaining_ticks":0}]
	if int(actor.location.floor_id)!=int(area.ref.floor_id): return direct
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	if Vector2i(roundi(origin.x),roundi(origin.y))!=point: return direct
	var arrival: Dictionary = actor.duplicate()
	if origin!=Vector2(point): arrival.facing = atan2(float(point.x)-origin.x,float(point.y)-origin.y)
	if _contains_point(arrival,area,Vector2(point)): return direct
	var targets: Array = []
	for direction: Vector2i in BuildGeometry.DIRECTIONS:
		var approach: Vector2i = point+direction
		if not query.reason(approach).is_empty() or not query.edge_reason(approach,point).is_empty(): continue
		var remaining: int = 0 if _contains_arrival_envelope(area,approach,space.clearance(actor)) else HospitalTransit.walking_ticks(space,actor,[],1.0)
		targets.append({"cell":[approach.x,approach.y],"remaining_ticks":remaining})
	return targets

func _contains_point(actor: Dictionary, area: Dictionary, point: Vector2) -> bool:
	var rect: Rect2 = space._actor_rect(actor,point)
	for y: int in range(floori(rect.position.y),ceili(rect.end.y)):
		for x: int in range(floori(rect.position.x),ceili(rect.end.x)):
			if not area.cells.has(Vector2i(x,y)): return false
	return true

# The route's upright cardinal approach uses its checked square envelope,
# not the body's departure facing. Actual arrival still requires contains.
func _contains_arrival_envelope(area: Dictionary, point: Vector2i, size: int) -> bool:
	for y: int in range(point.y,point.y+size):
		for x: int in range(point.x,point.x+size):
			if not area.cells.has(Vector2i(x,y)): return false
	return true

# Each facility has a bounded three-cell region. Its geometric boundary is
# independent of floor entrances: a room door need not lie in this region.
# Prepare the complete boundary once for this region and body envelope.
func _arrival_points(world: WorldState, actor: Dictionary, area: Dictionary, geometry: Dictionary) -> Array:
	if geometry.has("arrival_points"): return geometry.arrival_points
	var size: int = space.clearance(actor)
	var points: Dictionary = {}
	var query: RouteClearance = geometry.geometry
	for point: Vector2i in area.cells:
		space.query_counts["public_arrival_local_geometry"] = int(space.query_counts.get("public_arrival_local_geometry",0))+1
		if not _contains_arrival_envelope(area,point,size) or not query.reason(point).is_empty(): continue
		for direction: Vector2i in BuildGeometry.DIRECTIONS:
			if not _contains_arrival_envelope(area,point+direction,size):
				points[point]=true
				break
	geometry.arrival_points = points.keys()
	space.query_counts["public_arrival_geometry_builds"] = int(space.query_counts.get("public_arrival_geometry_builds",0))+1
	return geometry.arrival_points

# Full safety selection is separate from entering a region. The existing
# complete order is prepared only when that safety query actually needs it;
# an entrance or current-position check must never enumerate the region.
func _prepare_order_geometry(geometry: Dictionary) -> void:
	if geometry.has("entry_cells"): return
	var area: Dictionary = geometry.area
	if not area.has("entry_order_cells"):
		var cells: Array = area.cells.keys()
		var entry_cells: PackedInt32Array = PackedInt32Array()
		entry_cells.resize(cells.size())
		var native_order: bool = true
		for index: int in cells.size():
			var point: Vector2i = cells[index]
			if point.x<0 or point.y<0 or point.x>=ENTRY_GRID_WIDTH or point.y>=ENTRY_GRID_WIDTH:
				native_order = false
				break
			entry_cells[index] = point.y*ENTRY_GRID_WIDTH+point.x
		area.entry_order_cells = {"cells":cells,"ids":entry_cells,"native_order":native_order}
	var prepared: Dictionary = area.entry_order_cells
	geometry.cells = prepared.cells
	geometry.entry_cells = prepared.ids
	geometry.native_order = prepared.native_order

func _waiting_point(world: WorldState, actor_id: String, reference: Dictionary, maximum_travel_ticks: int) -> Dictionary:
	var actor: Dictionary = world.facts.actors[actor_id]
	if actor.location.kind!="floor" or actor.get("posture","standing")=="lying": return {}
	var area: Dictionary = region(world,reference)
	if area.is_empty(): return {}
	var floor_id: int = int(reference.floor_id)
	if contains(world,reference,actor_id) and safe_wait(world,actor_id,floor_id,actor.location.cell):
		return {"floor_id":floor_id,"cell":actor.location.cell.duplicate(),"travel_ticks":0}
	# Every candidate quote first proves this identical fractional departure.
	# Failure is target-independent: do not repeat it for every area cell.
	# This is one synchronous observation, never a retained negative result.
	if not str(space.navigation._prepare_route_subject(world,actor,[],{}).reason).is_empty():
		# Preserve the source-floor dependency normally recorded by each quote.
		space.navigation._observe_floor(world,actor_id,int(actor.location.floor_id))
		return {}
	var origin: Vector2 = Vector2(float(actor.location.cell[0]),float(actor.location.cell[1]))
	# Every cross-floor route must first reach a connector anchor on foot.
	# Include all anchors, even unavailable ones: that only weakens this bound.
	# Fractional stubs, waits and vertical travel add nonnegative time.
	if int(actor.location.floor_id)!=floor_id and _first_connector_lower_ticks(world,actor)>maximum_travel_ticks:
		space.query_counts["public_entry_departure_bound_prunes"]=int(space.query_counts.get("public_entry_departure_bound_prunes",0))+1
		return {}
	var bounds: Dictionary = space.read_view(world,"public_entry_landings:"+actor_id+":"+str(floor_id),_entry_landings.bind(world,actor_id,floor_id))
	# Every complete cross-floor estimate must first reach a connector anchor
	# on this floor. With no complete landing estimate, trying every area cell
	# cannot produce one either, even when the common prefix is unknown.
	# This rejects only this read-only query; a later exit change is rechecked.
	if int(actor.location.floor_id)!=floor_id and bounds.landings.is_empty(): return {}
	if not bounds.landings.is_empty() and not bounds.unknown:
		var earliest: int = 9223372036854775807
		for landing: Dictionary in bounds.landings: earliest = mini(earliest,int(landing.ticks))
		if earliest>maximum_travel_ticks: return {}
	var geometry: Dictionary = _entry_geometry_view(world,actor,area)
	var ordered: Dictionary = _entry_order(actor,origin,bounds,geometry,maximum_travel_ticks)
	var packed: PackedInt64Array = ordered.packed
	var fallback: Array = ordered.fallback
	var compact: bool = ordered.compact
	var entry_count: int = packed.size() if compact else fallback.size()
	if entry_count==0: return {}
	var best: Dictionary = {}
	var field: Dictionary = {}
	var full_quotes: int = 0
	var next_field_check: int = 0
	var offset_ticks: int = int(ordered.get("offset_ticks",0))
	for index: int in entry_count:
		var lower: int
		var point: Vector2i
		if compact:
			var key: int = packed[index]
			var cell_id: int = key%ENTRY_CELL_COUNT
			lower = key/ENTRY_CELL_COUNT+offset_ticks
			point = Vector2i(cell_id%ENTRY_GRID_WIDTH,cell_id/ENTRY_GRID_WIDTH)
		else:
			lower = int(fallback[index].lower)
			point = fallback[index].cell
		if lower>maximum_travel_ticks: break
		if not best.is_empty() and lower>int(best.travel_ticks): break
		# A field already borrowed by this loop gives exact costs. Later cells
		# unable to beat the first winner need no dynamic waiting-place proof.
		# Unsupported fallback coordinates retain the original safety-first path.
		if not field.is_empty() and FloorNavigation._inside(point):
			var remaining_distance: int = field.distances[FloorNavigation._id(point)]
			if remaining_distance<0: continue
			var remaining_ticks: int = HospitalTransit._add(int(field.prefix_ticks),ceili(float(remaining_distance)/float(field.speed)/WorldState.TICK_SECONDS))
			if remaining_ticks<0 or remaining_ticks>maximum_travel_ticks or not best.is_empty() and remaining_ticks>=int(best.travel_ticks): continue
		if not _safe_wait_at(world,actor_id,floor_id,point,Vector2(point),actor,geometry): continue
		if field.is_empty() and full_quotes>=next_field_check:
			field = space.navigation.ready_waiting_cost_field(world,actor_id,floor_id,bounds)
			# Local-first selection may not yet have an actor quote context.
			# Recheck once after the first quote, then keep the cold-field cadence.
			next_field_check = 1 if full_quotes==0 else 12 if full_quotes<12 else full_quotes+12
		var travel_ticks: int = -1
		if not field.is_empty():
			# The complete resident field is borrowed only by this synchronous
			# loop. safe_wait does not acquire graphs or trim their cache; no
			# navigation query runs while this local array is being consumed.
			space.query_counts["public_entry_field_hits"] = int(space.query_counts.get("public_entry_field_hits",0))+1
			var distance: int = field.distances[FloorNavigation._id(point)]
			if distance<0: continue
			travel_ticks = HospitalTransit._add(int(field.prefix_ticks),ceili(float(distance)/float(field.speed)/WorldState.TICK_SECONDS))
		else:
			var leg: Dictionary = space.navigation.waiting_travel_ticks(world,actor_id,floor_id,point,bounds)
			full_quotes += 1
			if not leg.is_empty(): travel_ticks = int(leg.travel_ticks)
			else:
				var route: Dictionary = space.travel_quote(world,actor_id,floor_id,[point.x,point.y])
				if route.ok and route.has("travel_ticks"): travel_ticks = int(route.travel_ticks)
		if travel_ticks>=0 and travel_ticks<=maximum_travel_ticks and (best.is_empty() or travel_ticks<int(best.travel_ticks)): best = {"floor_id":floor_id,"cell":[point.x,point.y],"travel_ticks":travel_ticks}
	return best

func _entry_order(actor: Dictionary, origin: Vector2, bounds: Dictionary, geometry: Dictionary, maximum_travel_ticks: int) -> Dictionary:
	_prepare_order_geometry(geometry)
	var start: Vector2i = Vector2i(roundi(origin.x),roundi(origin.y))
	var speed: float = float(space.content.balance.movement_speeds[str(space.clearance(actor))])
	var prefix: int = ceili(origin.distance_to(Vector2(start))/speed/WorldState.TICK_SECONDS)
	var normalized: Dictionary = {"landings":[],"unknown":bool(bounds.unknown)}
	var basis: Array = ["walking",speed,start]
	if not bounds.unknown and not bounds.landings.is_empty():
		prefix = int(bounds.landings[0].ticks)
		for landing: Dictionary in bounds.landings: prefix = mini(prefix,int(landing.ticks))
		for landing: Dictionary in bounds.landings: normalized.landings.append({"cell":landing.cell,"ticks":int(landing.ticks)-prefix})
		basis = ["landings",speed,normalized.landings]
	var retained: Dictionary = geometry.get("ordering",{})
	var previous: Dictionary = geometry.get("previous_ordering",{})
	var ordered: Dictionary
	if retained.get("basis",[])==basis:
		space.query_counts["entry_order_hits"] = int(space.query_counts.get("entry_order_hits",0))+1
		ordered = retained.ordered
	elif previous.get("basis",[])==basis:
		space.query_counts["entry_order_hits"] = int(space.query_counts.get("entry_order_hits",0))+1
		ordered = previous.ordered
		geometry.previous_ordering = retained
		geometry.ordering = previous
	else:
		# Every candidate shares the fractional walking stub or minimum landing
		# arrival. Removing this additive prefix preserves lower/y/x ordering.
		# Keep the complete order: each caller applies its own travel budget.
		ordered = _ordered_entry_cells(actor,Vector2(start),normalized,geometry,HospitalTransit.MAX_TICK)
		space.query_counts["entry_order_builds"] = int(space.query_counts.get("entry_order_builds",0))+1
		if ordered.compact and geometry.has("ordering"):
			# Two recent bases preserve alternating observers without retaining an
			# origin history. Both complete orders belong to this static geometry.
			geometry.previous_ordering = retained
			geometry.ordering = {"basis":basis.duplicate(true),"ordered":ordered}
	var largest: int = int(ordered.packed[-1]/ENTRY_CELL_COUNT) if ordered.compact and not ordered.packed.is_empty() else 0
	if not ordered.compact or prefix<0 or prefix>ENTRY_SORT_LIMIT-largest:
		# Preserve the original exact int64 fallback, including mixed encodable
		# and very large values. No candidate or budget is approximated.
		space.query_counts["entry_order_fallbacks"] = int(space.query_counts.get("entry_order_fallbacks",0))+1
		return _ordered_entry_cells(actor,origin,bounds,geometry,maximum_travel_ticks)
	return {"packed":ordered.packed,"fallback":[],"compact":true,"offset_ticks":prefix}

func _ordered_entry_cells(actor: Dictionary, origin: Vector2, bounds: Dictionary, geometry: Dictionary, maximum_travel_ticks: int) -> Dictionary:
	_prepare_order_geometry(geometry)
	var start: Vector2i = Vector2i(roundi(origin.x),roundi(origin.y))
	var speed: float = float(space.content.balance.movement_speeds[str(space.clearance(actor))])
	var stub_ticks: int = ceili(origin.distance_to(Vector2(start))/speed/WorldState.TICK_SECONDS)
	var walking: PackedInt64Array = geometry.get("walking_ticks",PackedInt64Array())
	if walking.is_empty() or float(geometry.get("walking_speed",-1.0))!=speed:
		walking.resize((ENTRY_GRID_WIDTH-1)*2+1)
		for distance: int in walking.size():
			# Retain walking_ticks' division order and separate fractional-stub ceil.
			walking[distance] = ceili(float(distance)/speed/WorldState.TICK_SECONDS)
		if geometry.has("entry_cells"):
			geometry.walking_ticks = walking
			geometry.walking_speed = speed
			space.query_counts["entry_walking_table_builds"] = int(space.query_counts.get("entry_walking_table_builds",0))+1
	var landing_cells: Array[Vector2i] = []
	var landing_ticks: PackedInt64Array = PackedInt64Array()
	if not bounds.unknown:
		for landing: Dictionary in bounds.landings:
			landing_cells.append(Vector2i(int(landing.cell.x),int(landing.cell.y)))
			landing_ticks.append(int(landing.ticks))
	if geometry.get("native_order",false):
		var sources: PackedInt64Array = PackedInt64Array()
		for index: int in landing_cells.size():
			sources.append(landing_cells[index].x)
			sources.append(landing_cells[index].y)
			sources.append(landing_ticks[index])
		var excluded: PackedInt32Array = PackedInt32Array()
		for origin_key: Vector2 in geometry.points:
			if geometry.points[origin_key]!=false: continue
			var point: Vector2i = Vector2i(roundi(origin_key.x),roundi(origin_key.y))
			if Vector2(point)==origin_key and point.x>=0 and point.y>=0 and point.x<ENTRY_GRID_WIDTH and point.y<ENTRY_GRID_WIDTH:
				excluded.append(point.y*ENTRY_GRID_WIDTH+point.x)
		# Standard-library sort constructs all lower/y/x keys in one native call.
		# Noncompact/int64 cases retain the complete original calculation below.
		var native: Dictionary = PlatformArrivalMath.entry_order(geometry.entry_cells,{"start":[start.x,start.y],"walking":walking,"sources":sources,"stub_ticks":stub_ticks,"maximum_ticks":maximum_travel_ticks,"excluded":excluded})
		if native.get("ready",false):
			space.query_counts["entry_order_native_builds"] = int(space.query_counts.get("entry_order_native_builds",0))+1
			native.erase("ready")
			return native
		space.query_counts["entry_order_native_fallbacks"] = int(space.query_counts.get("entry_order_native_fallbacks",0))+1
	var packed: PackedInt64Array = PackedInt64Array()
	packed.resize(geometry.cells.size())
	var count: int = 0
	var fallback: Array = []
	var compact: bool = true
	for point: Vector2i in geometry.cells:
		if geometry.points.get(Vector2(point),true)==false: continue
		var lower: int = HospitalTransit.MAX_TICK
		if landing_cells.is_empty():
			var distance: int = absi(start.x-point.x)+absi(start.y-point.y)
			lower = stub_ticks+(walking[distance] if distance<walking.size() else ceili(float(distance)/speed/WorldState.TICK_SECONDS))
		else:
			for index: int in landing_cells.size():
				var landing: Vector2i = landing_cells[index]
				var distance: int = absi(landing.x-point.x)+absi(landing.y-point.y)
				var travel: int = walking[distance] if distance<walking.size() else ceili(float(distance)/speed/WorldState.TICK_SECONDS)
				lower = mini(lower,landing_ticks[index]+travel)
		if lower>maximum_travel_ticks: continue
		if compact and lower>=0 and lower<=ENTRY_SORT_LIMIT and point.x>=0 and point.x<ENTRY_GRID_WIDTH and point.y>=0 and point.y<ENTRY_GRID_WIDTH:
			# The native numeric sort has the original lower/y/x total order.
			packed[count] = lower*ENTRY_CELL_COUNT+point.y*ENTRY_GRID_WIDTH+point.x
			count += 1
		else:
			if compact:
				# Very large legal times retain all candidates and the exact order.
				for index: int in count:
					var key: int = packed[index]
					var cell_id: int = key%ENTRY_CELL_COUNT
					fallback.append({"cell":Vector2i(cell_id%ENTRY_GRID_WIDTH,cell_id/ENTRY_GRID_WIDTH),"lower":key/ENTRY_CELL_COUNT})
				compact = false
			fallback.append({"cell":point,"lower":lower})
	if compact:
		packed.resize(count)
		packed.sort()
	else:
		packed.clear()
		fallback.sort_custom(func(a: Dictionary,b: Dictionary)->bool:
			if a.lower!=b.lower: return a.lower<b.lower
			return a.cell.y<b.cell.y or a.cell.y==b.cell.y and a.cell.x<b.cell.x)
	return {"packed":packed,"fallback":fallback,"compact":compact}

func owns_arrival(world: WorldState, actor_id: String, area: Dictionary, owner_key: String, owner_id: String) -> bool:
	var movement: Dictionary = world.facts.moves.get(actor_id,{})
	if movement.is_empty() or movement.get(owner_key,"")!=owner_id or movement.has("detour") or movement.has("convoy") or movement.get("members",[actor_id])!=[actor_id]: return false
	var actor: Dictionary = world.facts.actors[actor_id]
	if actor.location.kind!="floor" or actor.get("posture","standing")=="lying" or not contains(world,area,actor_id): return false
	var cursor: int = int(movement.get("cursor",0))
	var path: Array = movement.get("path",[])
	return cursor<0 or cursor>=path.size() or path[cursor].kind=="floor"

func try_finish_arrival(world: WorldState, actor_id: String, area: Dictionary, owner_key: String, owner_id: String) -> bool:
	if not owns_arrival(world,actor_id,area,owner_key,owner_id): return false
	var actor: Dictionary = world.facts.actors[actor_id]
	return safe_wait(world,actor_id,int(actor.location.floor_id),actor.location.cell) and space.cancel_ground_move(world,actor_id)

func _first_connector_lower_ticks(world: WorldState, actor: Dictionary) -> int:
	# Convoy portals can shift their boarding point away from the anchor.
	if actor.has("_convoy_size") or actor.has("_convoy_body"): return 0
	if world.facts.connectors.is_empty(): return 0
	var start: Vector2i=Vector2i(roundi(actor.location.cell[0]),roundi(actor.location.cell[1]))
	var distance: int=HospitalTransit.MAX_TICK
	for connection: Dictionary in world.facts.connectors.values():
		var anchor: Vector2i=Vector2i(int(connection.anchor[0]),int(connection.anchor[1]))
		distance=mini(distance,absi(start.x-anchor.x)+absi(start.y-anchor.y))
	return HospitalTransit.walking_ticks(space,actor,[],float(distance))

func _entry_landings(world: WorldState, actor_id: String, floor_id: int) -> Dictionary:
	var result: Dictionary = {"landings":[],"unknown":false}
	if int(world.facts.actors[actor_id].location.floor_id)==floor_id: return result
	for id: String in world.ids("connectors"):
		var connection: Dictionary = world.facts.connectors[id]
		if not HospitalTransit.has_stop(connection,floor_id): continue
		var quote: Dictionary = space.travel_quote(world,actor_id,floor_id,connection.anchor)
		if quote.ok and quote.has("travel_ticks"): result.landings.append({"cell":Vector2(int(connection.anchor[0]),int(connection.anchor[1])),"ticks":int(quote.travel_ticks)})
		elif quote.get("status","")=="estimate_unknown": result.unknown = true
	return result

func safe_wait(world: WorldState, actor_id: String, floor_id: int, cell: Array, geometry: Dictionary = {}) -> bool:
	_ensure(world,floor_id)
	var actor: Dictionary = world.facts.actors[actor_id]
	var point: Vector2i = Vector2i(roundi(cell[0]),roundi(cell[1]))
	var origin: Vector2 = Vector2(float(cell[0]),float(cell[1]))
	if geometry.is_empty():
		# Standing safety uses the floor and body even outside any public area.
		geometry = _entry_geometry_view(world,actor,{"ref":{"floor_id":floor_id}})
	return _safe_wait_at(world,actor_id,floor_id,point,origin,actor,geometry)

# Both entry scanning and standing checks use the rounded reservation anchor
# and the body's actual position for dynamic clearance.
func _safe_wait_at(world: WorldState, actor_id: String, floor_id: int, point: Vector2i, origin: Vector2, actor: Dictionary, geometry: Dictionary) -> bool:
	if not geometry.points.has(origin): geometry.points[origin] = _safe_wait_geometry(world,actor,floor_id,origin,geometry.geometry,geometry.doors)
	if not geometry.points[origin]: return false
	var anchor_body: Rect2 = Rect2(Vector2(point),Vector2.ONE*space.clearance(actor))
	return space._dynamic_clear(world,actor_id,floor_id,space._actor_rect(actor,origin),[],false,false,anchor_body)

func _safe_wait_geometry(world: WorldState, actor: Dictionary, floor_id: int, origin: Vector2, geometry: RouteClearance, doors: BodyIndex) -> bool:
	if not geometry.reason(Vector2i(roundi(origin.x),roundi(origin.y))).is_empty(): return false
	var bounds: Rect2 = space._actor_rect(actor,origin)
	if doors.intersects(floor_id,bounds,""): return false
	var constraints: Dictionary = _wait_constraints(world)
	for x: int in range(floori(bounds.position.x/8.0),floori(bounds.end.x/8.0)+1):
		for y: int in range(floori(bounds.position.y/8.0),floori(bounds.end.y/8.0)+1):
			for work: Vector2 in constraints.points.get(floor_id,{}).get(Vector2i(x,y),[]):
				if bounds.intersects(Rect2(work,Vector2.ONE),false): return false
			for post: Rect2 in constraints.get("posts",{}).get(floor_id,{}).get(Vector2i(x,y),[]):
				if bounds.intersects(post,false): return false
	return true

func _entry_geometry_view(world: WorldState, actor: Dictionary, area: Dictionary) -> Dictionary:
	var floor_id: int = int(area.ref.floor_id)
	var rectangle: Rect2 = space._actor_rect(actor,Vector2.ZERO)
	var key: Array = [area.ref,space.body(actor),actor.get("posture","standing"),rectangle]
	var saved: Dictionary = _entry_geometry.get(key,{})
	if saved.is_empty():
		# The area owner and serving-position updates clear these views when
		# layout changes. Live bodies and reservations are still read per check.
		saved = {"area":area,"points":{},"geometry":space.navigation.structural_clearance(world,actor,floor_id),
			"doors":_current_wait_doors(world,floor_id),"ordering":{},"previous_ordering":{}}
		# Lookups borrow the source values. Only a new entry owns a copy of its key.
		_entry_geometry[key.duplicate(true)] = saved
	return saved

func _current_wait_doors(world: WorldState, floor_id: int) -> BodyIndex:
	var constraints: Dictionary = _wait_constraints(world)
	var views: Dictionary = constraints.get_or_add("door_views",{})
	if views.has(floor_id): return views[floor_id]
	var index: BodyIndex = BodyIndex.new()
	var doors: Array = constraints.doors.get(floor_id,[])
	for number: int in doors.size():
		var rect: Rect2 = space._door_rect(doors[number],int(doors[number].span)).grow(1.0)
		index.update(str(number),floor_id,rect)
	views[floor_id] = index
	space.query_counts["public_wait_door_index_builds"] = int(space.query_counts.get("public_wait_door_index_builds",0))+1
	return index

func _wait_constraints(world: WorldState) -> Dictionary:
	if not _wait_geometry.is_empty(): return _wait_geometry
	var result: Dictionary = {"points":{},"doors":{},"posts":{}}
	var entry: Dictionary=world.facts.entry
	var entrance: Rect2=Rect2(float(entry.cell[0]),float(entry.cell[1]),1.0,1.0)
	var entry_posts: Dictionary=result.posts.get_or_add(int(entry.floor_id),{})
	for x: int in range(floori(entrance.position.x/8.0),floori(entrance.end.x/8.0)+1):
		for y: int in range(floori(entrance.position.y/8.0),floori(entrance.end.y/8.0)+1):
			entry_posts.get_or_add(Vector2i(x,y),[]).append(entrance)
	for floor_key: String in world.facts.floors.overrides:
		var floor_id: int = int(floor_key)
		result.doors[floor_id] = []
		for door: Dictionary in world.facts.floors.overrides[floor_key].get("doors",[]): result.doors[floor_id].append(door)
	for facility: Dictionary in world.facts.facilities.values():
		var layout: Dictionary = space.facility_layout(world,facility.id) if facility.definition_id=="core:SE01" else world.facts.adaptations.get(facility.id,facility)
		_update_work_points(result,facility,layout,true)
	for connection: Dictionary in world.facts.connectors.values():
		var definition: Dictionary = space.content.definition("vertical_connectors",connection.definition_id)
		var apron := Rect2(ConvoyTrail.point(connection.anchor),Vector2.ONE*int(definition.max_clearance_cells))
		for floor_id: int in HospitalTransit.routing_stops(connection,world,1,1,_derived_floors.duplicate()):
			var posts: Dictionary = result.posts.get_or_add(floor_id,{})
			for x: int in range(floori(apron.position.x/8.0),floori(apron.end.x/8.0)+1):
				for y: int in range(floori(apron.position.y/8.0),floori(apron.end.y/8.0)+1):
					_update_constraint(posts,Vector2i(x,y),apron,true)
	_wait_geometry = result
	return result

func _update_work_points(constraints: Dictionary, facility: Dictionary, layout: Dictionary, add: bool) -> void:
	var definition: Dictionary = space.content.facility_definition(facility.definition_id)
	# Nonblocking noise screens have no use or maintenance workstation.
	if definition.get("environment_function","")=="noise_barrier" and not definition.get("blocks_movement",true): return
	var floor_id: int = int(facility.floor_id)
	var operators: Array = layout.get("operator_cells",facility.get("operator_cells",[]))
	if facility.definition_id=="core:SE01":
		var posts: Dictionary = constraints.posts.get_or_add(floor_id,{})
		for index: int in operators.size():
			var point: Array = operators[index]
			var size: int = int(layout.operator_clearances[index])
			var post := Rect2(float(point[0]),float(point[1]),size,size)
			for x: int in range(floori(post.position.x/8.0),floori(post.end.x/8.0)+1):
				for y: int in range(floori(post.position.y/8.0),floori(post.end.y/8.0)+1):
					_update_constraint(posts,Vector2i(x,y),post,add)
		operators = []
	var points: Dictionary = constraints.points.get_or_add(floor_id,{})
	for cell: Array in [layout.get("patient_cell",facility.get("patient_cell",[]))]+operators+[layout.get("repair_cell",facility.get("repair_cell",[]))]:
		if cell.is_empty(): continue
		var point := Vector2(float(cell[0]),float(cell[1]))
		_update_constraint(points,Vector2i(floori(point.x/8.0),floori(point.y/8.0)),point,add)

func _update_constraint(buckets: Dictionary, bucket: Vector2i, shape: Variant, add: bool) -> void:
	if add: buckets.get_or_add(bucket,[]).append(shape)
	elif buckets.has(bucket): buckets[bucket].erase(shape)

func intents(world: WorldState) -> Array:
	return _decision_view(world).intents

func _collect_intents(world: WorldState) -> Array:
	var result: Array = []
	for collection: String in ["seats","needs"]:
		for intent: Dictionary in world.facts.get("waiting_life",{}).get(collection,{}).values():
			if intent.has("public_purpose"): result.append(intent)
	for staff: Dictionary in world.facts.staff.values():
		var task: Dictionary = staff.get("life_task",{})
		if task.has("public_purpose"): result.append(task)
	for stay: Dictionary in world.facts.get("visitors",{}).get("stays",{}).values():
		if not stay.get("life_task",{}).is_empty(): result.append(stay.life_task)
	return result

func service_queue(world: WorldState, facility_id: String) -> Array:
	return world.facts.waiting_life.get("facility_queues",{}).get(facility_id,[])

func wait_in_queue(world: WorldState, intent: Dictionary, candidates: Array, travel: Callable) -> bool:
	var ids: Array = intent.get("staff_ids",[str(intent.actor_id)])
	var facility_id: String = str(intent.get("queue_facility_id",""))
	if not facility_id in candidates or world.facts.facilities[facility_id].get("failed",false) or HospitalRemodel.blocked(world,facility_id):
		leave_queue(world,intent)
		facility_id=""
		var origin: Vector2=ConvoyTrail.point(world.facts.actors[ids[0]].location.cell)
		var nearest: float=INF
		var chosen_free: bool=false
		for id: String in candidates:
			var candidate: Dictionary=world.facts.facilities[id]
			if candidate.get("failed",false) or HospitalRemodel.blocked(world,id): continue
			var free: bool=service_queue(world,id).is_empty() and not world.facts.adaptations.has(id)
			var distance: float=origin.distance_squared_to(ConvoyTrail.point(candidate.get("patient_cell",candidate.cell)))
			if (chosen_free and not free) or (chosen_free==free and distance>=nearest): continue
			if not space.facility_geometry_quote(world,id,ids[0],ids.slice(1)).ok: continue
			facility_id=id
			nearest=distance
			chosen_free=free
	if facility_id.is_empty(): return false
	var facility: Dictionary = world.facts.facilities[facility_id]
	var line: Array = service_queue(world,facility_id)
	intent.queue_facility_id=facility_id
	var joined: bool=intent.actor_id in line
	var points: Callable=_service_queue_points.bind(world,facility,line,ids)
	var layout: Dictionary=PhysicalQueue.facility_layout(facility,1.0)
	if not PhysicalQueue.advance(space,world,layout,line,intent.actor_id,ids,intent,points,travel): return false
	if not joined:
		world.facts.waiting_life.get_or_add("facility_queues",{})[facility_id]=line
		changed(world)
	return true

func _service_queue_points(world: WorldState, facility: Dictionary, line: Array, ids: Array) -> Dictionary:
	var body_ids: Array = []
	for party: String in line:
		if party==ids[0]: break
		body_ids.append_array(world.facts.staff.get(party,{}).get("life_task",{}).get("staff_ids",[party]))
	var start: int = body_ids.size()
	body_ids.append_array(ids)
	var bodies: Array = []
	for id: String in body_ids: bodies.append(space.queue_body(world,world.facts.actors[id]))
	var packing: Dictionary = PhysicalQueue.snake(facility,bodies,1.0)
	if packing.is_empty(): return {}
	var points: Dictionary = {}
	for index: int in ids.size():
		points[ids[index]] = packing.placements[start+index]
	return points

func leave_queue(world: WorldState, intent: Dictionary) -> void:
	intent.erase("queue_area")
	var facility_id: String = str(intent.get("queue_facility_id",""))
	if not intent.erase("queue_facility_id"): return
	var line: Array = service_queue(world,facility_id)
	line.erase(intent.actor_id)
	if line.is_empty(): world.facts.waiting_life.get("facility_queues",{}).erase(facility_id)
	changed(world)

func validate_queues(world: WorldState) -> String:
	var queues: Variant = world.facts.waiting_life.get("facility_queues",{})
	if not queues is Dictionary: return "公共设施队列集合无效"
	if queues.is_empty(): return ""
	var intents_by_actor: Dictionary = {}
	for intent: Dictionary in _collect_intents(world):
		if intent.has("queue_facility_id"): intents_by_actor[intent.actor_id] = intent
	var seen: Dictionary = {}
	for facility_id: Variant in queues:
		var line: Variant = queues[facility_id]
		if not facility_id is String or facility_id.is_empty() or not line is Array or line.is_empty(): return "公共设施队列无效"
		for id: Variant in line:
			if not id is String or not world.facts.actors.has(id) or seen.has(id): return "公共设施队伍成员无效"
			if intents_by_actor.get(id,{}).get("queue_facility_id","")!=facility_id: return "公共设施队伍与当前活动不一致"
			seen[id] = true
	return ""

func is_service_head(world: WorldState, intent: Dictionary, facility_id: String) -> bool:
	return intent.get("queue_facility_id","")==facility_id and PhysicalQueue.is_head(service_queue(world,facility_id),intent.actor_id)
