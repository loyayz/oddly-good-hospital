extends RefCounted

const FullCaptureControl = preload("res://tests/acceptance/navigation_source_full_capture_control.gd")
const SpaceSuite = preload("res://tests/acceptance/space.gd")
const ROOM: String="source_snapshot_room"
const WARD: String="source_snapshot_ward"
const MACHINE: String="source_snapshot_machine"
const BED: String="source_snapshot_bed"
const ACTOR: String="source_snapshot_actor"
const OWNER: String="source_snapshot_owner"
const SECOND: String="source_snapshot_second"
const BED_USER: String="source_snapshot_bed_user"

class SourceObserver extends NavigationCache:
	var facts_containers: Array=[]
	var stored_payloads_owned: bool=true
	var frozen_payloads_owned: bool=true
	var _freeze_depth: int=0
	func observe(world: WorldState) -> void:
		facts_containers.clear()
		_collect(world.facts)
	func _collect(value: Variant) -> void:
		if value is Dictionary:
			facts_containers.append(value)
			for child: Variant in value.values():_collect(child)
		elif value is Array:
			facts_containers.append(value)
			for child: Variant in value:_collect(child)
	func _shares(value: Variant) -> bool:
		if value is Dictionary or value is Array:
			for container: Variant in facts_containers:
				if is_same(value,container):return true
			for child: Variant in (value.values() if value is Dictionary else value):
				if _shares(child):return true
		return false
	func _store_source(key: String, entry: Dictionary) -> void:
		stored_payloads_owned=stored_payloads_owned and not _shares(entry.source) and not _shares(entry.static_source)
		super._store_source(key,entry)
	func _freeze_source_payload(value: Variant) -> void:
		if _freeze_depth==0:frozen_payloads_owned=frozen_payloads_owned and not _shares(value)
		_freeze_depth+=1
		super._freeze_source_payload(value)
		_freeze_depth-=1

var content: HospitalContent
var control: RefCounted=FullCaptureControl.new()

func run(database: HospitalContent, selected: Array = []) -> Dictionary:
	content=database
	var base: Dictionary=_fixture(content)
	if not base.ok:return base
	var cases: Dictionary={"SOURCE-PUBLIC":_public,"SOURCE-HOT":_hot,"SOURCE-REPLACEMENT":_replacement,"SOURCE-NUMBERS":_numbers,"SOURCE-OCCUPANCY":_occupancy,"SOURCE-BED":_bed}
	for kind: String in ["blocked","plots","walls","door","room","facility","connector"]:cases["SOURCE-NESTED-"+kind.to_upper()]=_nested.bind(kind)
	var rows: Array=[]
	for id: String in (cases.keys() if selected.is_empty() else selected):
		if not cases.has(id):return {"ok":false,"error":"unknown selector "+id}
		var result: Dictionary=cases[id].call(base.facts)
		result.case=id
		rows.append(result)
	return {"ok":rows.all(func(row: Dictionary)->bool:return row.ok),"cases":rows,"scope":"Functional source ownership, invalidation and current consumers; no timing or performance acceptance."}

func _fixture(database: HospitalContent) -> Dictionary:
	var suite: RefCounted=SpaceSuite.new()
	suite.content=database
	var sim: HospitalSimulation=suite._fixture()
	suite._history_height(sim,2)
	var commands: Array=[
		["connector_build",{"definition_id":"core:VC01","floor_id":1,"cell":[36,72],"rotation":0}],
		["build_room",{"id":ROOM,"room_type_id":"core:gp","floor_id":1,"origin":[44,66],"size":[4,5],"door":{"definition_id":"core:DR01","edge":"south","offset":1}}],
		["build_facility",{"id":MACHINE,"definition_id":"core:M37","floor_id":1,"cell":[46,80]}],
		["build_wall",{"floor_id":1,"edges":[{"axis":"x","line":90,"low":54,"high":55}]}]
	]
	var results: Array=[]
	for command: Array in commands:
		var applied: CommandResult=suite._command(sim,command[0],command[1])
		results.append(applied.to_record())
		if not applied.accepted:
			sim.dispose()
			return {"ok":false,"precondition":"current fixture command","commands":results}
	# Complete ownership and an unused legal ward are calculation
	# inputs. No construction or completed journey is asserted for these facts.
	sim.world.facts.floors.overrides["1"].plots.append([2,2])
	sim.world.facts.floors.completed_top_floor["2:2"]=1
	sim.world.facts.floors.overrides["1"].blocked.append([60,92])
	HospitalFactory._add_room(sim.world,{"id":WARD,"type":"core:ward","anchor":[50,66],"size":[12,12],"door":{"definition_id":"core:DR01","offset":4}},database)
	HospitalFactory._add_facility(sim.world,{"id":BED,"definition_id":"core:EQ05","anchor":[54,69],"size":database.facility_definition("core:EQ05").footprint.duplicate(),"room_id":WARD},database)
	for item: Array in [[ACTOR,[40,90]],[OWNER,[55,90]],[SECOND,[60,66]],[BED_USER,[60,90]]]:sim.world.facts.actors[item[0]]=_actor(item[0],item[1])
	sim._ensure_services()
	sim.world.touch()
	var reason: String=sim.world.validate(database)
	var facts: Dictionary=sim.world.freeze()
	sim.dispose()
	return {"ok":reason.is_empty(),"facts":facts,"validation":reason,"commands":results}

func _actor(id: String, cell: Array) -> Dictionary:
	return {"id":id,"name":id,"species_id":"core:S49","location":{"kind":"floor","floor_id":1,"cell":cell.duplicate(),"height_m":0.0},"facing":0.0,"posture":"standing"}

func _context(facts: Dictionary, database: HospitalContent = null) -> Dictionary:
	var world: WorldState=WorldState.new(facts.duplicate(true))
	var space: HospitalSpace=HospitalSpace.new(content if database==null else database)
	var cache: SourceObserver=SourceObserver.new()
	space._navigation=cache
	cache.observe(world)
	return {"world":world,"space":space,"cache":cache}

func _record(x: Dictionary) -> Dictionary:
	x.cache.observe(x.world)
	x.cache.floor_source(x.space,x.world,1)
	return x.cache._sources[str(x.world.get_instance_id())+":1"]

func _prior(record: Dictionary) -> Dictionary:
	return {"source":record.source,"static_source":record.static_source,"version":record.version,"static_version":record.static_version}

# The full source and its static geometry each own immutable values.
func _expected_payload(prior: Dictionary, current: Dictionary) -> Dictionary:
	if prior.source==current:return prior.source
	var static_source: Dictionary=current.duplicate()
	static_source.erase("occupancy")
	if prior.static_source==static_source:
		var normalized: Dictionary=prior.static_source.duplicate()
		normalized.occupancy=current.occupancy
		return normalized
	return current

func _public(facts: Dictionary) -> Dictionary:
	var x: Dictionary=_context(facts)
	var reserved: String=x.space.reserve_facility(x.world,MACHINE,OWNER,OWNER)
	if not reserved.is_empty():return {"ok":false,"precondition":"legal public-capture occupancy","reason":reserved}
	var before: Dictionary=x.world.freeze()
	var actual: Dictionary=RouteClearance.capture_source(x.space,x.world,1)
	var expected: Dictionary=control.capture_source(x.space,x.world,1)
	var retained: Dictionary=actual.duplicate(true)
	x.cache.observe(x.world)
	var checks: Dictionary={"legal_reservation":reserved.is_empty(),"complete_current_capture":var_to_bytes(actual)==var_to_bytes(expected),"all_snapshot_containers_mutable":_all_mutability(actual,false),"no_world_alias":not x.cache._shares(actual),"capture_readonly":x.world.freeze()==before}
	actual.layout.plots[0][0]=0
	actual.occupancy[0][2].append("snapshot-only")
	checks.mutable_snapshot_does_not_change_world=x.world.freeze()==before
	var second: Dictionary=RouteClearance.capture_source(x.space,x.world,1)
	x.world.facts.floors.overrides["1"].blocked[0][0]=61
	x.world.touch()
	checks.world_edit_does_not_change_snapshot=var_to_bytes(second)==var_to_bytes(retained)
	checks.world_arrays_remain_mutable=_all_mutability(x.world.facts,false) and x.world.validate(content).is_empty()
	return _result(checks)

func _hot(facts: Dictionary) -> Dictionary:
	var x: Dictionary=_context(facts)
	var first: Dictionary=_prior(_record(x))
	var source: Dictionary=first.source
	var checks: Dictionary={"genuine_world_entry":x.cache._sources[str(x.world.get_instance_id())+":1"].world.get_ref()==x.world,"sealed_complete_tree":_all_mutability(source,true),"source_owned":not x.cache._shares(source)}
	x.cache.invalidate(x.world,1)
	var equal: Dictionary=_record(x)
	checks.equal_projection_reuses_sealed_root=is_same(equal.source,source) and is_same(equal.static_source,first.static_source) and equal.version==first.version
	checks.entry_and_graph_proofs_stay_mutable=not equal.is_read_only() and not equal.graphs.is_read_only()
	x.world.facts=x.world.freeze()
	var rebound: Dictionary=_record(x)
	checks.same_facts_setter_reuses_owned_root=is_same(rebound.source,source) and not x.cache._shares(source)
	var restored: Dictionary=_context(x.world.freeze())
	var fresh: Dictionary=_record(restored)
	checks.new_world_current_capture=fresh.source==source and not is_same(fresh.source,source) and fresh.world.get_ref()==restored.world and not restored.cache._shares(fresh.source)
	checks.no_fact_arrays_sealed=_all_mutability(x.world.facts,false) and _all_mutability(restored.world.facts,false)
	checks.publish_and_freeze_only_owned=x.cache.stored_payloads_owned and x.cache.frozen_payloads_owned and restored.cache.stored_payloads_owned and restored.cache.frozen_payloads_owned
	checks.merge(_consumers(x))
	return _result(checks)

func _nested(facts: Dictionary, kind: String) -> Dictionary:
	var x: Dictionary=_context(facts)
	var root: Dictionary=x.world.facts
	var first: Dictionary=_prior(_record(x))
	var old_value: Dictionary=first.source.duplicate(true)
	var counts: Array=[x.world.facts.rooms.size(),x.world.facts.facilities.size(),x.world.facts.connectors.size()]
	var edit: Dictionary=_edit(x,kind)
	if not edit.ok:return {"ok":false,"edit":edit}
	var fresh: Dictionary=_record(x)
	var current: Dictionary=control.capture_source(x.space,x.world,1)
	var checks: Dictionary={"valid_current_input":x.world.validate(content).is_empty(),"same_fact_root":is_same(root,x.world.facts),"source_really_changed":first.source!=current,"old_source_not_following_facts":var_to_bytes(first.source)==var_to_bytes(old_value),"complete_owned_replacement":var_to_bytes(fresh.source)==var_to_bytes(_expected_payload(first,current)) and not is_same(fresh.source,first.source),"static_identity_changed":fresh.static_version!=first.static_version,"sealed_cache_no_fact_alias":_all_mutability(fresh.source,true) and not x.cache._shares(fresh.source),"facts_not_sealed":_all_mutability(x.world.facts,false),"publish_and_freeze_only_owned":x.cache.stored_payloads_owned and x.cache.frozen_payloads_owned}
	checks.merge(edit.checks)
	checks.same_collection_counts=counts==[x.world.facts.rooms.size(),x.world.facts.facilities.size(),x.world.facts.connectors.size()]
	checks.merge(_consumers(x))
	return _result(checks,{"edit":edit})

func _edit(x: Dictionary, kind: String) -> Dictionary:
	var world: WorldState=x.world
	var layout: Dictionary=world.facts.floors.overrides["1"]
	var checks: Dictionary={}
	if kind=="blocked":
		var cell: Array=layout.blocked[0]
		cell[0]=61
		x.cache.invalidate(world,1)
		checks.explicit_invalidation_keeps_original_cell=is_same(cell,layout.blocked[0])
		return {"ok":true,"checks":checks}
	if kind=="plots":
		var plot: Array=layout.plots[1]
		plot[1]=1
		world.facts.floors.completed_top_floor.erase("2:2")
		world.facts.floors.completed_top_floor["2:1"]=1
		world.touch()
		return {"ok":true,"checks":{"same_plot_container":is_same(plot,layout.plots[1])}}
	var projected: WorldState=WorldState.new(world.freeze())
	var geometry: HospitalSpace=HospitalSpace.new(content)
	var builder: BuildService=BuildService.new(content,geometry)
	var operations: Array=[]
	var retained: Array=[]
	if kind=="walls":operations=[["build_remove_wall",{"floor_id":1,"edges":[{"axis":"x","line":90,"low":54,"high":55}]}],["build_wall",{"floor_id":1,"edges":[{"axis":"x","line":90,"low":55,"high":56}]}]];retained=[layout.wall_edges]
	elif kind=="door":
		var door: Dictionary=_door(world)
		operations=[["build_move",{"target_id":door.id,"floor_id":1,"cell":[int(door.cell[0])+1,int(door.cell[1])],"edge":"south"}]]
		retained=[door.cell]
	elif kind=="room":operations=[["build_rotate",{"target_id":ROOM,"turns":1}],["build_move",{"target_id":ROOM,"floor_id":1,"cell":[43,66]}]];retained=[world.facts.rooms[ROOM].origin,world.facts.rooms[ROOM].size,world.facts.rooms[ROOM].cells,world.facts.rooms[ROOM].wall_edges]
	elif kind=="facility":operations=[["build_move",{"target_id":MACHINE,"floor_id":1,"cell":[47,81]}]];retained=[world.facts.facilities[MACHINE].cell]
	elif kind=="connector":
		var old_id: String=str(world.ids("connectors")[0])
		var old: Dictionary=world.facts.connectors[old_id]
		retained=[old.cell,old.footprint]
		var service: HospitalConnectors=HospitalConnectors.new(content,geometry)
		var removed: CommandResult=service.execute(projected,"connector_remove",{"connection_id":old_id})
		var built: CommandResult=service.execute(projected,"connector_build",{"definition_id":"core:VC01","floor_id":1,"cell":[37,74],"rotation":1}) if removed.accepted else removed
		if not removed.accepted or not built.accepted:return {"ok":false,"kind":kind,"remove":removed.to_record(),"build":built.to_record()}
		var new_id: String=str(projected.ids("connectors")[0])
		world.erase("connectors",old_id)
		world.put("connectors",new_id,old)
	else:return {"ok":false,"error":"unknown edit "+kind}
	var results: Array=[]
	for operation: Array in operations:
		var applied: CommandResult=builder.execute(projected,operation[0],operation[1])
		results.append(applied.to_record())
		if not applied.accepted:return {"ok":false,"kind":kind,"commands":results}
	var validation: String=projected.validate(content)
	if not validation.is_empty():return {"ok":false,"kind":kind,"projection_validation":validation}
	# Adopt only a complete valid fact projection. Preserve old matching
	# containers to exercise the source's in-place nested-dependency boundary.
	_adopt_dictionary(world.facts,projected.freeze())
	world.touch()
	var current_containers: Array=[]
	_collect_containers(world.facts,current_containers)
	checks.original_nested_containers_retained=retained.all(func(value: Variant)->bool:return current_containers.any(func(current: Variant)->bool:return is_same(value,current)))
	return {"ok":true,"kind":kind,"checks":checks,"commands":results}

func _replacement(facts: Dictionary) -> Dictionary:
	var rows: Array=[]
	for kind: String in ["room","facility","facts"]:
		var x: Dictionary=_context(facts)
		var first: Dictionary=_prior(_record(x))
		var old_value: Dictionary=first.source.duplicate(true)
		var before_count: int=x.world.facts.rooms.size() if kind=="room" else x.world.facts.facilities.size()
		var edit: Dictionary={"ok":true}
		if kind=="facts":
			var replacement: Dictionary=x.world.freeze()
			replacement.floors.overrides["1"].blocked[0][0]=61
			x.world.facts=replacement
		else:
			edit=_edit(x,kind)
			if not edit.ok:return {"ok":false,"edit":edit}
			if kind=="room":x.world.facts.rooms=x.world.facts.rooms.duplicate(true)
			else:x.world.facts.facilities=x.world.facts.facilities.duplicate(true)
			x.world.touch()
		var fresh: Dictionary=_record(x)
		var reference: Dictionary=control.capture_source(x.space,x.world,1)
		var count: int=x.world.facts.rooms.size() if kind=="room" else x.world.facts.facilities.size()
		var checks: Dictionary={"same_collection_count":count==before_count,"current_capture":var_to_bytes(fresh.source)==var_to_bytes(_expected_payload(first,reference)),"old_source_retained":var_to_bytes(first.source)==var_to_bytes(old_value),"source_changed":not is_same(first.source,fresh.source),"valid_world":x.world.validate(content).is_empty(),"world_not_sealed":_all_mutability(x.world.facts,false)}
		checks.merge(_consumers(x))
		rows.append(_result(checks,{"kind":kind}))
	return {"ok":rows.all(func(row: Dictionary)->bool:return row.ok),"rows":rows}

func _numbers(facts: Dictionary) -> Dictionary:
	var x: Dictionary=_context(facts)
	var first: Dictionary=_prior(_record(x))
	var field: Array=x.world.facts.facilities[MACHINE].cell
	field[0]=float(field[0])
	x.cache.invalidate(x.world,1)
	var current: Dictionary=control.capture_source(x.space,x.world,1)
	var original_whole_equal: bool=first.source==current
	var equal_or_changed: Dictionary=_record(x)
	var checks: Dictionary={"legal_integral_float":x.world.validate(content).is_empty(),"original_whole_equality_rule":is_same(equal_or_changed.source,first.source)==original_whole_equal,"original_normalized_values":var_to_bytes(equal_or_changed.source)==var_to_bytes(_expected_payload(first,current))}
	x.world.facts.floors.overrides["1"].blocked[0][0]=61
	x.cache.invalidate(x.world,1)
	var different: Dictionary=_record(x)
	var expected: Dictionary=control.capture_source(x.space,x.world,1)
	checks.real_static_change=expected!=current and different.static_version!=equal_or_changed.static_version
	checks.entire_new_payload_keeps_current_numeric_form=var_to_bytes(different.source)==var_to_bytes(expected) and typeof(different.source.facilities[MACHINE].cell[0])==TYPE_FLOAT
	checks.original_field_not_frozen=not field.is_read_only() and _all_mutability(x.world.facts,false)
	checks.merge(_consumers(x))
	return _result(checks,{"original_whole_equal":original_whole_equal})

func _occupancy(facts: Dictionary) -> Dictionary:
	var x: Dictionary=_context(facts)
	var first: Dictionary=_prior(_record(x))
	var reserved: String=x.space.reserve_facility(x.world,MACHINE,OWNER,OWNER)
	if not reserved.is_empty():return {"ok":false,"precondition":"legal reservation","reason":reserved}
	var held: Dictionary=_prior(_record(x))
	var original_regions: Array=x.world.facts.adaptations[MACHINE].regions.duplicate(true)
	var goal: Array=x.space.facility_layout(x.world,MACHINE).patient_cell
	var checks: Dictionary={"occupancy_only_keeps_static_owner":is_same(held.static_source,first.static_source) and held.static_version==first.static_version,"occupancy_gets_new_full_owner":not is_same(held.source,first.source) and held.version!=first.version,"unauthorized_actual_point_blocked":not _reason(x,ACTOR,goal).is_empty(),"owner_actual_point_open":_reason(x,OWNER,goal).is_empty()}
	x.space.grant_facility_access(x.world,MACHINE,ACTOR)
	var granted: Dictionary=_prior(_record(x))
	checks.actual_grant_updates_occupancy=granted.version!=held.version and is_same(granted.static_source,held.static_source) and _reason(x,ACTOR,goal).is_empty()
	x.world.facts.adaptations[MACHINE].staff_ids.erase(ACTOR)
	x.space.reservation_changed(x.world,MACHINE)
	checks.actual_revoke_blocks_again=not _reason(x,ACTOR,goal).is_empty() and _record(x).static_version==first.static_version
	# The owner is already physically outside this pre-work reservation.
	# Normal release checks, rather than an erased claim, decide it is free.
	x.space.release_adaptations(x.world)
	checks.actual_safe_release=not x.world.facts.adaptations.has(MACHINE) and _reason(x,ACTOR,goal).is_empty()
	var alternative: Dictionary=_alternative_quote(x,MACHINE,SECOND,false,original_regions)
	checks.legal_different_regions_found=not alternative.is_empty()
	if not alternative.is_empty():
		var acquired: String=x.space.reserve_facility(x.world,MACHINE,SECOND,SECOND)
		var changed: Dictionary=_record(x)
		checks.actual_regions_change=acquired.is_empty() and x.world.facts.adaptations[MACHINE].regions!=original_regions and changed.static_version==first.static_version and is_same(changed.static_source,first.static_source)
		checks.current_payload_after_regions=var_to_bytes(changed.source)==var_to_bytes(_expected_payload(first,control.capture_source(x.space,x.world,1)))
		checks.other_owner_still_denies_actual_point=not _reason(x,ACTOR,goal).is_empty()
	checks.valid_world=x.world.validate(content).is_empty()
	checks.merge(_consumers(x))
	return _result(checks,{"alternative_quote":alternative})

func _bed(_facts: Dictionary) -> Dictionary:
	var database: HospitalContent=preload("res://tests/acceptance/bed_passage.gd").NarrowBedContent.new()
	var fixture: Dictionary=_fixture(database)
	if not fixture.ok: return fixture
	var x: Dictionary=_context(fixture.facts,database)
	var first: Dictionary=_prior(_record(x))
	var quote: Dictionary=_alternative_quote(x,BED,BED_USER,true,[])
	var checks: Dictionary={"actual_expanded_bed_quote":not quote.is_empty()}
	if quote.is_empty():return _result(checks)
	var reserved: String=x.space.reserve_facility(x.world,BED,BED_USER,BED_USER)
	var changed: Dictionary=_record(x)
	checks.actual_reservation=reserved.is_empty() and x.world.facts.adaptations.has(BED)
	checks.effective_footprint_captured=x.world.facts.facilities[BED].footprint==[2,3] and quote.footprint==[3,3] and changed.source.facilities[BED].footprint==quote.footprint
	checks.real_static_change=changed.static_version!=first.static_version and not is_same(changed.static_source,first.static_source)
	checks.full_capture_and_owned_payload=var_to_bytes(changed.source)==var_to_bytes(control.capture_source(x.space,x.world,1)) and not x.cache._shares(changed.source)
	checks.valid_world=x.world.validate(database).is_empty()
	checks.merge(_consumers(x))
	return _result(checks,{"quote":quote,"reservation":reserved})

func _alternative_quote(x: Dictionary, facility_id: String, actor_id: String, expansion: bool, prior_regions: Array) -> Dictionary:
	var actor: Dictionary=x.world.facts.actors[actor_id]
	var database: HospitalContent=x.space.content
	for species: Dictionary in database.catalog.species:
		actor.species_id=species.id
		x.space.sync_actor(x.world,actor_id)
		var quote: Dictionary=x.space.facility_geometry_quote(x.world,facility_id,actor_id)
		if not quote.ok:continue
		var changed: bool=quote.footprint!=x.world.facts.facilities[facility_id].footprint
		if changed==expansion and (expansion or quote.regions!=prior_regions) and x.world.validate(database).is_empty():return quote
	return {}

func _reason(x: Dictionary, actor_id: String, cell: Array) -> String:
	return x.cache.clearance(x.space,x.world,1,x.world.facts.actors[actor_id]).reason(Vector2i(int(cell[0]),int(cell[1])))

func _consumers(x: Dictionary) -> Dictionary:
	x.cache.observe(x.world)
	var before: Dictionary=x.world.freeze()
	var actor: Dictionary=x.world.facts.actors[ACTOR]
	var reference: Dictionary=control.capture_source(x.space,x.world,1)
	var cold_space: HospitalSpace=HospitalSpace.new(x.space.content)
	var cold: RouteClearance=RouteClearance.new(cold_space,x.world,actor,1,[],{},true,reference)
	var actual: RouteClearance=x.cache.clearance(x.space,x.world,1,actor)
	var equal: bool=true
	for point: Vector2i in [Vector2i(40,90),Vector2i(60,92),Vector2i(61,92),Vector2i(70,80),Vector2i(70,50),Vector2i(46,80),Vector2i(36,72)]:equal=equal and actual.reason(point)==cold.reason(point)
	var from:=Vector2i(40,90)
	var to:=Vector2i(42,90)
	var current: Dictionary=x.space.navigation._floor_route(x.world,actor,1,from,to,[],{},true,{},false,false)
	var expected: Dictionary=cold_space.navigation._floor_route(x.world,actor,1,from,to,[],{},true,{},false,false)
	return {"current_reasons_cold_equal":equal,"independent_open_corridor":actual.reason(from).is_empty() and current.ok and int(current.walking_distance)==2,"complete_current_path_cold_equal":current==expected,"world_rng_and_ids_readonly":x.world.freeze()==before,"cache_publication_not_fact_alias":x.cache.stored_payloads_owned and x.cache.frozen_payloads_owned}

func _door(world: WorldState) -> Dictionary:
	for door: Dictionary in world.facts.floors.overrides["1"].doors:
		if door.get("room_id","")==ROOM:return door
	return {}

func _adopt_dictionary(target: Dictionary, source: Dictionary) -> void:
	for key: Variant in target.keys():
		if not source.has(key):target.erase(key)
	for key: Variant in source:
		if target.has(key) and target[key] is Dictionary and source[key] is Dictionary:_adopt_dictionary(target[key],source[key])
		elif target.has(key) and target[key] is Array and source[key] is Array:_adopt_array(target[key],source[key])
		else:target[key]=source[key].duplicate(true) if source[key] is Dictionary or source[key] is Array else source[key]

func _adopt_array(target: Array, source: Array) -> void:
	while target.size()>source.size():target.pop_back()
	for index: int in source.size():
		if index>=target.size():target.append(source[index].duplicate(true) if source[index] is Dictionary or source[index] is Array else source[index])
		elif target[index] is Dictionary and source[index] is Dictionary:_adopt_dictionary(target[index],source[index])
		elif target[index] is Array and source[index] is Array:_adopt_array(target[index],source[index])
		else:target[index]=source[index].duplicate(true) if source[index] is Dictionary or source[index] is Array else source[index]

func _collect_containers(value: Variant, result: Array) -> void:
	if value is Dictionary or value is Array:
		result.append(value)
		for child: Variant in (value.values() if value is Dictionary else value):_collect_containers(child,result)

func _all_mutability(value: Variant, sealed: bool) -> bool:
	if value is Dictionary or value is Array:
		if value.is_read_only()!=sealed:return false
		for child: Variant in (value.values() if value is Dictionary else value):
			if not _all_mutability(child,sealed):return false
	return true

func _result(checks: Dictionary, details: Dictionary = {}) -> Dictionary:
	return {"ok":checks.values().all(func(value: Variant)->bool:return value==true),"checks":checks,"details":details}
