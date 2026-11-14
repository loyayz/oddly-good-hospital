extends "res://tests/acceptance/staff_fixtures.gd"

const Batch = preload("res://game/operations/environment_sample_batch.gd")

class Queries extends HospitalEnvironment:
	var checks: Array = []
	func _water_usable(world: WorldState, facility: Dictionary, actor_id: String) -> bool:
		var usable: bool = super._water_usable(world,facility,actor_id)
		checks.append({"id":str(facility.id),"usable":usable})
		return usable

func run(content: HospitalContent) -> Dictionary:
	_content = content
	var rows: Array = []
	for mode: String in ["near_first","far_first","near_unavailable","all_unavailable","dry_wins_tie","water_wins_tie"]:
		rows.append(_case(mode))
	return {"ok":rows.all(func(row: Dictionary)->bool:return row.ok),"rows":rows}

func _case(mode: String) -> Dictionary:
	var x: Dictionary = _fixture()
	preload("res://tests/acceptance/waiting_environment_sample.gd").new().canonical_floors(x.world)
	var visit: Dictionary = _visit(x,"water_subject",[40,78])
	x.world.register_visit(visit.id)
	var expected_ids: Array = []
	if mode in ["dry_wins_tie","water_wins_tie"]:
		_facility(x,"middle_dry","core:FUR21",[41,79])
		_facility(x,"water_z","core:FUR17",[42,78])
		var other: String = "water_zz" if mode=="dry_wins_tie" else "a_water"
		_facility(x,other,"core:FUR17",[40,80])
		expected_ids = ["water_z"] if mode=="dry_wins_tie" else ["water_z",other]
	else:
		var order: Array = ["water_far","water_near"] if mode=="far_first" else ["water_near","water_far"]
		for id: String in order: _facility(x,id,"core:FUR17",[42,78] if id=="water_near" else [44,78])
		if mode in ["near_unavailable","all_unavailable"]:
			_visit(x,"near_post_occupant",x.space.facility_layout(x.world,"water_near").patient_cell)
		if mode=="all_unavailable": _visit(x,"far_post_occupant",x.space.facility_layout(x.world,"water_far").patient_cell)
		expected_ids = ["water_near"] if mode=="near_first" else order
	x.world.touch()
	x.p.ensure(x.world)
	var before: Dictionary = x.world.freeze()
	var serial: Queries = Queries.new(_content,x.space)
	var parallel: Queries = Queries.new(_content,x.space)
	serial.waiting_life = x.l
	parallel.waiting_life = x.l
	x.space.begin_route_query(x.world,{},false)
	var direct: Dictionary = serial.sample_at(x.world,1,[40,78],str(visit.actor_id))
	x.space.end_route_query()
	x.space.begin_route_query(x.world,{},false)
	parallel.begin_query(x.world)
	var batch: RefCounted = Batch.new()
	var ready: bool = batch.prepare(x.world,parallel,[visit.id],4,false)
	var actual: Dictionary = batch.consume(parallel,Vector3i(1,40,78)) if ready else {}
	if ready: batch.end_apply(parallel)
	parallel.end_query()
	x.space.end_route_query()
	var expected_water: bool = mode!="all_unavailable"
	var expected_dry: bool = mode=="dry_wins_tie"
	var expected_value: int = clampi(int(_content.balance.environment.base)+int(_content.balance.environment.clean_bonus)+(int(_content.balance.environment.water_bonus) if expected_water else 0),0,100)
	var checks: Dictionary = {
		"legal_input":x.world.validate(_content).is_empty(),
		"location_observation_matches":ready and x.e.sample_at(x.world,1,[40,78])==actual and actual.water,
		"personal_water_bonus_and_nearest_signal":direct.water==expected_water and direct.dry==expected_dry and direct.moist==bool(expected_water and not expected_dry) and direct.value==expected_value,
		"serial_checks_only_live_contenders":serial.checks.map(func(row: Dictionary)->String:return row.id)==expected_ids,
		"location_has_no_personal_permission_checks":parallel.checks.is_empty(),
		"unavailable_near_does_not_hide_far":not mode in ["near_unavailable","all_unavailable"] or not serial.checks[0].usable,
		"facts_and_rng_readonly":x.world.freeze()==before,
		"rows_consumed_and_released":batch._rows.is_empty() and batch.report().consumed==1,
		"scopes_closed":x.space._route_queries.is_empty() and serial._query_depth==0 and parallel._query_depth==0
	}
	var result: Dictionary = {"ok":not checks.values().has(false),"case":mode,"checks":checks,"serial":direct,"worker":actual,"permission_checks":serial.checks,"expected_permission_ids":expected_ids,"validation":x.world.validate(_content)}
	serial.waiting_life = null
	parallel.waiting_life = null
	x.e.waiting_life = null
	x.l.environment = null
	return result
