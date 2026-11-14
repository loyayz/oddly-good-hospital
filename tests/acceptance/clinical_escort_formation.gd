extends RefCounted

const Gathering = preload("res://tests/acceptance/clinical_gathering.gd")

class Queries extends HospitalSpace:
	var source: WorldState
	var prepared: Array[WorldState] = []
	var group_routes: int = 0
	var nurse_routes: int = 0
	var isolated_group_query: bool = true
	func prepare_projection(world: WorldState, projected: WorldState, facility_ids: Array = [], route_floors: Array = []) -> void:
		prepared.append(projected)
		super.prepare_projection(world,projected,facility_ids,route_floors)
	func route_cost(world: WorldState, actor_id: String, floor_id: int, target: Array, members: Array = [], offsets: Dictionary = {}, ignore_people: bool = false, route_filter: Dictionary = {}) -> Dictionary:
		if not members.is_empty():
			group_routes += 1
			isolated_group_query = isolated_group_query and world!=source and not prepared.is_empty() and world==prepared.back() and not is_same(world.facts.moves,source.facts.moves) and world.facts.moves.has(actor_id) and world.facts.moves[actor_id].has("convoy") and not is_same(world.facts.actors[members[1]],source.facts.actors[members[1]])
		elif world==source and actor_id=="formation_nurse":
			nurse_routes += 1
		return super.route_cost(world,actor_id,floor_id,target,members,offsets,ignore_people,route_filter)

func run_case(t, content: HospitalContent) -> void:
	var rows: Array = []
	var ok: bool = true
	for blocked: int in range(5):
		var row: Dictionary = _query(content,blocked)
		rows.append(row)
		ok = ok and row.ok
	t.check("CLIN-40",ok,{"blocked_direction_prefixes":rows})

func _query(content: HospitalContent, blocked_count: int) -> Dictionary:
	var space: Queries = Queries.new(content)
	var c: Dictionary = Gathering.new()._context(content,"gp",space)
	var world: WorldState = c.world
	var patient_id: String = "gather_patient_0"
	var escort_id: String = "formation_nurse"
	HospitalFactory._add_staff(world,escort_id,"转床护士","nurse",[20,30],content)
	var members: Array = [patient_id,escort_id]
	var directions: Array[Vector2] = [Vector2.RIGHT,Vector2.DOWN,Vector2.LEFT,Vector2.UP]
	for index: int in blocked_count:
		var blocked: Dictionary = ConvoyTrail.formation(space,world,patient_id,members,directions[index])
		var cell: Array = blocked.targets[escort_id]
		world.facts.floors.overrides["1"].blocked.append([int(cell[0]),int(cell[1])])
	world.touch()
	space.source = world
	var before: Dictionary = world.freeze()
	var move_revision: int = world.fact_revision("moves")
	var rejected: Array = []
	var blocked_rejected: bool = true
	for index: int in blocked_count:
		var result: Dictionary = c.clinic._escort_formation_candidate(world,patient_id,escort_id,1,[36,24],directions[index])
		rejected.append(result)
		blocked_rejected = blocked_rejected and not result.get("ok",false) and not str(result.get("reason","")).is_empty()
	if blocked_count>0:
		space.prepared.clear()
		space.group_routes = 0
		space.nurse_routes = 0
	var actual: Dictionary = c.clinic._escort_formation(world,patient_id,escort_id,1,[36,24])
	var possible: bool = blocked_count<directions.size()
	var expected: Dictionary = ConvoyTrail.formation(space,world,patient_id,members,directions[blocked_count]) if possible else {}
	var source_positions_legal: bool = true
	for id: String in members:
		source_positions_legal = source_positions_legal and space.static_reason(world,world.facts.actors[id],1,Vector2i(ConvoyTrail.point(world.facts.actors[id].location.cell))).is_empty()
	var checks: Dictionary = {
		"legal_input":world.validate(content).is_empty(),
		"source_positions_legal":source_positions_legal,
		"readonly_facts_and_rng":before==world.freeze(),
		"source_move_revision_unchanged":move_revision==world.fact_revision("moves"),
		"blocked_candidates_really_rejected":blocked_rejected,
		"first_legal_direction_selected":actual.get("ok",false) and actual.targets[escort_id]==expected.targets[escort_id] if possible else not actual.get("ok",false) and not str(actual.get("reason","")).is_empty(),
		"one_group_quote_or_none_if_all_blocked":space.group_routes==(1 if possible else 0),
		"one_real_nurse_route_or_none_if_all_blocked":space.nurse_routes==(1 if possible else 0),
		"one_projection_per_candidate":space.prepared.size()==(blocked_count+1 if possible else 4),
		"isolated_candidate_move":space.isolated_group_query,
		"no_unused_route_payload":not actual.has("route") and not actual.has("gathering") and not actual.has("direction"),
		"projection_queries_closed":space._route_queries.is_empty()
	}
	var ok: bool = true
	for passed: bool in checks.values(): ok = ok and passed
	return {"ok":ok,"blocked_count":blocked_count,"checks":checks,"formation":actual,"rejected":rejected,"group_routes":space.group_routes,"nurse_routes":space.nurse_routes,"candidate_projections":space.prepared.size(),"validation":world.validate(content)}
