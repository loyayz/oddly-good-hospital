extends RefCounted

const Original = preload("res://tests/acceptance/clinic_waiting_scope_original.gd")
const SUBJECT: String = "waiting_subject"
const TARGET: String = "waiting_desk"
const SELECTORS: Array[String] = ["normal","outside","fractional","large","door_margin","walls","source_changes","public_kind","public_batch"]

class CountingRoomUse:
	extends HospitalRoomUse
	var ensure_calls: int = 0
	func _ensure(world: WorldState) -> void:
		ensure_calls += 1
		super._ensure(world)

var _content: HospitalContent
var _suite: RefCounted

func run(content: HospitalContent, selected: Array = SELECTORS) -> Dictionary:
	_content = content
	_suite = load("res://tests/acceptance/space.gd").new()
	_suite.content = content
	var rows: Array = []
	for selector: String in selected:
		if not selector in SELECTORS: return {"ok":false,"error":"Unknown waiting selector: "+selector}
		rows.append(call("_"+selector))
	return {"ok":not rows.is_empty() and rows.all(func(row: Dictionary)->bool:return row.ok),"rows":rows,"scope":"Complete waiting-scope calculations, original ordered points and independent geometric boundaries. All actual travel, arrival, service and occupancy handoffs remain separate selected integration cases. No timing or benchmark code."}

func _fixture(species: String = "core:S49", room: bool = true, door_definition: String = "core:DR04") -> Dictionary:
	var sim: HospitalSimulation = _suite._fixture()
	var valid: bool = true
	var errors: Array = []
	if room:
		var draft: Dictionary = _suite._room("waiting_room",[42,68],[8,8])
		draft.door.definition_id = door_definition
		draft.door.offset = 2
		var built: CommandResult = _suite._command(sim,"build_room",draft)
		valid = valid and built.accepted
		if not built.accepted: errors.append(built.reason)
	var placed: CommandResult = _suite._command(sim,"build_facility",{"id":TARGET,"definition_id":"core:FUR02" if room else "core:FUR17","floor_id":1,"cell":[44,70] if room else [44,80],"room_id":"waiting_room" if room else ""})
	valid = valid and placed.accepted
	if not placed.accepted: errors.append(placed.reason)
	_suite._add_actor(sim,SUBJECT,species,[35,86])
	var reference_space: HospitalSpace = HospitalSpace.new(_content)
	return {"ok":valid,"errors":errors,"sim":sim,"world":sim.world,"space":sim.space,"reference_space":reference_space,"actual":HospitalClinicWaitingScope.new(sim.space),"reference":Original.new(reference_space)}

func _check(x: Dictionary, label: String, facility: String = TARGET) -> Dictionary:
	if not x.ok: return {"ok":false,"label":label,"fixture_errors":x.errors}
	var before: Dictionary = x.world.freeze()
	var validation: String = x.world.validate(_content)
	# Separate runtime owners keep the complete original calculation independent.
	var actual: Dictionary = x.actual.area(x.world,SUBJECT,facility)
	var expected: Dictionary = x.reference.area(x.world,SUBJECT,facility)
	var again: Dictionary = x.actual.area(x.world,SUBJECT,facility)
	var actual_keys: Array = actual.get("points",{}).keys()
	var expected_keys: Array = expected.get("points",{}).keys()
	var checks: Dictionary = {"legal_world":validation.is_empty(),"complete_typed_result":var_to_bytes(actual)==var_to_bytes(expected),"all_points_in_original_bfs_order":var_to_bytes(actual_keys)==var_to_bytes(expected_keys),"hot_result_same":var_to_bytes(again)==var_to_bytes(actual),"world_rng_requests_and_bodies_readonly":before==x.world.freeze()}
	return {"ok":not checks.values().has(false),"label":label,"checks":checks,"points":actual.get("points",{}).duplicate(),"point_count":actual_keys.size(),"validation":validation}

func _finish(x: Dictionary, selector: String, rows: Array, checks: Dictionary = {}) -> Dictionary:
	var result: Dictionary = {"ok":rows.all(func(row: Dictionary)->bool:return row.ok) and not checks.values().has(false),"selector":selector,"rows":rows,"checks":checks}
	x.sim.dispose()
	return result

func _same_set(actual: Dictionary, expected: Dictionary) -> bool:
	if actual.size()!=expected.size(): return false
	for point: Vector2i in expected:
		if not actual.has(point): return false
	return true

# Independent literal input: GP [42,68]..[50,76], two-cell south door
# [44,76]..[46,77], one owned [32,64]..[64,96] plot, unit standing body.
func _literal_room_points() -> Dictionary:
	var result: Dictionary = {}
	for x: int in range(32,64):
		for y: int in range(64,96):
			var distance: int = maxi(0,maxi(44-x,x-46))+absi(y-76)
			if distance<=6 and not (x>=42 and x<50 and y>=68 and y<76): result[Vector2i(x,y)] = true
	return result

func _normal() -> Dictionary:
	var x: Dictionary = _fixture()
	var second: String = "waiting_desk_second"
	if x.ok:
		var placed: CommandResult = _suite._command(x.sim,"build_facility",{"id":second,"definition_id":"core:FUR02","floor_id":1,"cell":[46,70],"room_id":"waiting_room"})
		x.ok = placed.accepted
		if not placed.accepted: x.errors.append(placed.reason)
	if x.ok: x.space._navigation.graph(x.space,x.world,1,x.world.facts.actors[SUBJECT],[],{})
	var row: Dictionary = _check(x,"normal_room_cold_and_hot")
	var points: Dictionary = row.get("points",{})
	var seeds: Array = [Vector2i(43,76),Vector2i(43,77),Vector2i(44,77),Vector2i(45,77),Vector2i(46,76),Vector2i(46,77)]
	var checks: Dictionary = {"literal_complete_six_cell_public_set":_same_set(points,_literal_room_points()),"literal_seed_order":points.keys().slice(0,seeds.size())==seeds,"exact_six_cell_edge_included":points.has(Vector2i(44,82)),"seventh_cell_excluded":not points.has(Vector2i(44,83)),"clinical_interior_excluded":not points.has(Vector2i(44,74))}
	if x.ok:
		var cold_space: HospitalSpace = HospitalSpace.new(_content)
		var cold_scope: HospitalClinicWaitingScope = HospitalClinicWaitingScope.new(cold_space)
		var cold: Dictionary = cold_scope.area(x.world,SUBJECT,TARGET)
		checks.cold_scope_uses_local_geometry = cold.get("points",{})==points and cold_space._navigation._entries.is_empty()
		checks.same_room_shares_scope = is_same(cold,cold_scope.area(x.world,SUBJECT,second))
	return _finish(x,"normal",[row],checks)

func _outside() -> Dictionary:
	var x: Dictionary = _fixture("core:S49",false)
	var row: Dictionary = _check(x,"real_outside_facility")
	var expected: Dictionary = {}
	# FUR17 is a blocking unit at (44,80), with patient point (44,81).
	for column: int in range(38,51):
		for y: int in range(75,88):
			if column!=44 or y!=80: expected[Vector2i(column,y)] = true
	var points: Dictionary = row.get("points",{})
	return _finish(x,"outside",[row],{"literal_168_connected_cells":points.size()==168 and _same_set(points,expected),"patient_cell_is_first_seed":not points.is_empty() and points.keys()[0]==Vector2i(44,81),"outside_square_six_boundary":points.has(Vector2i(50,87)) and not points.has(Vector2i(51,87))})

func _fractional() -> Dictionary:
	var x: Dictionary = _fixture("core:S49",false)
	var initial: Dictionary = _check(x,"integer_source")
	if not x.ok: return _finish(x,"fractional",[initial])
	x.world.facts.actors[SUBJECT].location.cell = [44.25,86.5]
	x.world.touch(false)
	var fractional: Dictionary = _check(x,"fractional_actor_source")
	var before: Dictionary = x.world.freeze()
	var point: Dictionary = x.actual.point(x.world,SUBJECT,TARGET)
	var original_point: Dictionary = x.reference.point(x.world,SUBJECT,TARGET)
	return _finish(x,"fractional",[initial,fractional],{"same_complete_area_from_fractional_source":var_to_bytes(initial.get("points",{}))==var_to_bytes(fractional.get("points",{})),"nearest_point_original_and_literal_tie":point==original_point and point.get("floor_id",0)==1 and ConvoyTrail.point(point.get("cell",[]))==Vector2(44,86),"point_calculation_readonly":before==x.world.freeze()})

func _large() -> Dictionary:
	var x: Dictionary = _fixture("core:S53")
	var row: Dictionary = _check(x,"actual_three_cell_body")
	var points: Dictionary = row.get("points",{})
	var within: bool = true
	for point: Vector2i in points:
		if maxi(0,maxi(44-point.x,point.x-46))+absi(point.y-76)>6: within = false
	return _finish(x,"large",[row],{"actual_clearance_three":x.space.clearance(x.world.facts.actors[SUBJECT])==3,"legal_large_body_reaches_outer_six_cell_origin":points.has(Vector2i(44,82)),"original_raw_six_cell_index_preserved":within and not points.has(Vector2i(44,83))})

func _door_margin() -> Dictionary:
	var x: Dictionary = _fixture("core:S55",true,"core:DR01")
	var tall: Dictionary = _check(x,"tall_body_at_low_door")
	x.world.facts.actors[SUBJECT].species_id = "core:S49"
	x.world.touch()
	var shorter: Dictionary = _check(x,"same_planar_body_at_low_door")
	return _finish(x,"door_margin",[tall,shorter],{"height_preserves_waiting_points":not tall.get("points",{}).is_empty() and tall.get("points",{})==shorter.get("points",{})})

func _walls() -> Dictionary:
	var x: Dictionary = _fixture()
	x.world.facts.floors.overrides["1"].wall_edges.append({"axis":"y","line":44,"low":78,"high":81})
	x.world.touch()
	var row: Dictionary = _check(x,"strict_wall_endpoint")
	var query: RouteClearance = x.space.navigation.structural_clearance(x.world,x.world.facts.actors[SUBJECT],1)
	return _finish(x,"walls",[row],{"wall_edge_end_nodes_clear":query.reason(Vector2i(43,79)).is_empty() and query.reason(Vector2i(44,79)).is_empty(),"actual_cross_wall_edge_blocked":not query.sweep_reason(Vector2(43,79),Vector2(44,79)).is_empty(),"strict_wall_endpoint_touch_clear":query.sweep_reason(Vector2(43,81),Vector2(44,81)).is_empty(),"partial_door_cut_blocked":not query.sweep_reason(Vector2(43,75),Vector2(43,76)).is_empty()})

func _source_changes() -> Dictionary:
	var x: Dictionary = _fixture()
	var original: Dictionary = _check(x,"initial_source")
	var blocked: Vector2i = Vector2i(44,79)
	x.world.facts.floors.overrides["1"].blocked.append([blocked.x,blocked.y])
	x.world.touch()
	var edited: Dictionary = _check(x,"same_world_blocked_source")
	x.world.facts.floors.overrides["1"].blocked.erase([blocked.x,blocked.y])
	x.world.touch()
	var restored: Dictionary = _check(x,"same_world_geometry_recovery")
	var facts: Dictionary = x.world.freeze()
	facts.floors.overrides["1"].blocked.append([blocked.x,blocked.y])
	var revision: int = x.world.revision
	x.world.facts = facts
	var replaced: Dictionary = _check(x,"complete_facts_replacement_same_revision")
	var cold_sim: HospitalSimulation = HospitalSimulation.new(WorldState.new(x.world.freeze()),_content)
	var cold_reference: HospitalSpace = HospitalSpace.new(_content)
	var cold: Dictionary = {"ok":true,"errors":[],"world":cold_sim.world,"space":cold_sim.space,"actual":HospitalClinicWaitingScope.new(cold_sim.space),"reference":Original.new(cold_reference)}
	var cold_result: Dictionary = _check(cold,"facts_only_cold_runtime")
	cold_sim.dispose()
	return _finish(x,"source_changes",[original,edited,restored,replaced,cold_result],{"source_block_removed_current_point":original.get("points",{}).has(blocked) and not edited.get("points",{}).has(blocked),"geometry_recovers_complete_original_order":var_to_bytes(original.get("points",{}))==var_to_bytes(restored.get("points",{})),"replacement_keeps_revision_and_current_source":x.world.revision==revision and not replaced.get("points",{}).has(blocked),"cold_runtime_keeps_complete_current_order":var_to_bytes(cold_result.get("points",{}))==var_to_bytes(replaced.get("points",{}))})

func _public_kind() -> Dictionary:
	var x: Dictionary = _fixture()
	if not x.ok: return _finish(x,"public_kind",[_check(x,"invalid_fixture")])
	var draft: Dictionary = _suite._room("neighbor",[42,78],[6,6])
	draft.room_type_id = "core:rest"
	draft.door = {"definition_id":"core:DR04","edge":"north","offset":2}
	var built: CommandResult = _suite._command(x.sim,"build_room",draft)
	if not built.accepted: return _finish(x,"public_kind",[],{"neighbor_built":false})
	var warm: Dictionary = _check(x,"rest_room_is_public")
	var indexed: Array = x.space.room_use.waiting_cells(x.world,"waiting_room")
	var reference_indexed: Array = x.reference_space.room_use.waiting_cells(x.world,"waiting_room")
	var geometry_revision: int = x.world.geometry_revision
	x.world.facts.rooms.neighbor.kind = "core:doctor_office"
	# Preserve the existing raw RoomUse index and its complete old enumeration.
	# A new scope triggers _build without inventing automatic scope invalidation.
	x.actual = HospitalClinicWaitingScope.new(x.space)
	x.reference = Original.new(x.reference_space)
	var changed: Dictionary = _check(x,"same_raw_index_current_public_point")
	var sample: Vector2i = Vector2i(44,80)
	return _finish(x,"public_kind",[warm,changed],{"neighbor_built":built.accepted,"same_world_raw_kind_change_no_geometry_touch":x.world.geometry_revision==geometry_revision,"original_cached_candidate_enumerations_retained":is_same(indexed,x.space.room_use.waiting_cells(x.world,"waiting_room")) and is_same(reference_indexed,x.reference_space.room_use.waiting_cells(x.world,"waiting_room")),"current_public_filter_still_applied":indexed.has(sample) and warm.get("points",{}).has(sample) and not changed.get("points",{}).has(sample)})

func _batch_row(x: Dictionary, owner: CountingRoomUse, scalar: HospitalRoomUse, floor_id: int, input: Array, literal: Array, label: String) -> Dictionary:
	var before: Dictionary = x.world.freeze()
	owner.ensure_calls = 0
	var actual: Array = owner.call("public_points",x.world,floor_id,input)
	var calls: int = owner.ensure_calls
	var expected: Array = []
	for point: Vector2i in input:
		if scalar.public_point(x.world,floor_id,point): expected.append(point)
	var checks: Dictionary = {"complete_scalar_authority":actual==expected,"independent_literal_order_and_duplicates":actual==literal,"ensure_once_for_nonempty_zero_for_empty":calls==(0 if input.is_empty() else 1),"world_rng_and_input_readonly":before==x.world.freeze()}
	return {"ok":not checks.values().has(false),"label":label,"checks":checks,"ensure_calls":calls,"actual":actual,"expected":expected}

func _public_batch() -> Dictionary:
	var x: Dictionary = _fixture()
	if not x.ok: return _finish(x,"public_batch",[_check(x,"invalid_fixture")])
	var owner: CountingRoomUse = CountingRoomUse.new(_content)
	if not owner.has_method("public_points"): return _finish(x,"public_batch",[],{"batch_api_available":false})
	# Declared purchased floor input gives 95 a real owned boundary. The
	# original scope's one-plot fixtures remain independent of this API case.
	x.world.facts.floors.overrides["1"].plots = []
	for column: int in 3:
		for row: int in 3: x.world.facts.floors.overrides["1"].plots.append([column,row])
	x.world.touch()
	var scalar: HospitalRoomUse = HospitalRoomUse.new(_content)
	var input: Array = [Vector2i(44,80),Vector2i(44,74),Vector2i(44,80),Vector2i(0,0),Vector2i(95,95),Vector2i(96,80),Vector2i(-1,80),Vector2i(63,95),Vector2i(64,95)]
	var expected: Array = [Vector2i(44,80),Vector2i(44,80),Vector2i(0,0),Vector2i(95,95),Vector2i(63,95),Vector2i(64,95)]
	var rows: Array = [_batch_row(x,owner,scalar,1,input,expected,"complete_order_duplicates_and_95_96"),_batch_row(x,owner,scalar,1,[],[],"empty_batch_has_no_preparation")]
	var reversed: Array = input.duplicate(); reversed.reverse()
	var reverse_expected: Array = expected.duplicate(); reverse_expected.reverse()
	rows.append(_batch_row(x,owner,scalar,1,reversed,reverse_expected,"reverse_input_preserves_reverse_order"))
	rows.append(_batch_row(x,owner,scalar,2,input,[],"different_floor_has_no_owned_cells"))
	var geometry_revision: int = x.world.geometry_revision
	x.world.facts.rooms.waiting_room.kind = "core:rest"
	var rest_expected: Array = [Vector2i(44,80),Vector2i(44,74),Vector2i(44,80),Vector2i(0,0),Vector2i(95,95),Vector2i(63,95),Vector2i(64,95)]
	rows.append(_batch_row(x,owner,scalar,1,input,rest_expected,"same_owner_current_kind_without_touch"))
	var same_revision: bool = x.world.geometry_revision==geometry_revision
	var facts: Dictionary = x.world.freeze()
	facts.rooms.waiting_room.kind = "core:doctor_office"
	x.world.facts = facts
	rows.append(_batch_row(x,owner,scalar,1,input,expected,"full_facts_replacement_current_kind"))
	return _finish(x,"public_batch",rows,{"raw_kind_did_not_change_geometry_revision":same_revision})
