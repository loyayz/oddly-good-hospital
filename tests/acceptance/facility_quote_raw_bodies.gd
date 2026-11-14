extends RefCounted

# Calculation boundaries only. No body is moved by a simulated operation here;
# actual attendance, safe departure and reservation use remain separate cases.
class CountedSpace extends HospitalSpace:
	var raw_calls: int=0
	var raw_body_reads: Dictionary={}
	var _reading_raw: bool=false
	func _init(database: HospitalContent) -> void:
		super(database)
	func reset_observations() -> void:
		raw_calls=0
		raw_body_reads.clear()
	func body_rectangle(actor: Dictionary) -> Rect2:
		if _reading_raw: raw_body_reads[actor.id]=int(raw_body_reads.get(actor.id,0))+1
		return super.body_rectangle(actor)
	func _blocking_actor(world: WorldState, floor_id: int, rect: Rect2, allowed: Array, raw_bodies: Variant = null) -> String:
		var previous: bool=_reading_raw
		_reading_raw=_route_queries.is_empty() or _route_queries.back().world!=world
		if _reading_raw: raw_calls+=1
		var result: String=super._blocking_actor(world,floor_id,rect,allowed,raw_bodies)
		_reading_raw=previous
		return result

# Independent complete raw enumeration, retaining original fact and region
# order. This oracle never reads the quote-local body table or an actor index.
class CompleteRawSpace extends CountedSpace:
	func _blocking_actor(world: WorldState, floor_id: int, rect: Rect2, allowed: Array, raw_bodies: Variant = null) -> String:
		if not _route_queries.is_empty() and _route_queries.back().world==world:
			return super._blocking_actor(world,floor_id,rect,allowed,raw_bodies)
		raw_calls+=1
		var previous: bool=_reading_raw
		_reading_raw=true
		var result: String=""
		for actor: Dictionary in world.facts.actors.values():
			if not actor.id in allowed and actor.location.kind=="floor" and int(actor.location.floor_id)==floor_id and rect.intersects(body_rectangle(actor),false):
				result=actor.id
				break
		_reading_raw=previous
		return result

var content: HospitalContent
var _fixture_suite: RefCounted

func run(database: HospitalContent) -> Dictionary:
	content=database
	_fixture_suite=load("res://tests/acceptance/rooms_areas_guidance.gd").new()
	_fixture_suite.content=content
	var x: Dictionary=_fixture_suite._base()
	var checks: Dictionary={}
	checks.rooms=_fixture_suite._room(x,"quote_gp","core:gp",[34,66]) and _fixture_suite._room(x,"quote_rest","core:rest",[34,78])
	checks.facilities=_fixture_suite._facility(x,"quote_desk","core:FUR02",[38,69],"quote_gp") and _fixture_suite._facility(x,"quote_sofa","core:FUR06",[38,81],"quote_rest")
	var placed_desk: Dictionary=x.world.facts.facilities.get("quote_desk",{})
	checks.fixture_declared_posts=placed_desk.get("patient_cell",[])==[38,70] and placed_desk.get("operator_cells",[])==[[40,69]] and placed_desk.get("repair_cell",[])==[39,68]
	# Declared completed second-floor input. No construction process is tested.
	x.world.facts.floors.completed_top_floor["1:2"]=2
	x.world.facts.floors.overrides["2"]={"plots":[[1,2]],"blocked":[],"doors":[],"wall_edges":[]}
	_actor(x.world,"quote_user","core:S49",[55,90])
	_actor(x.world,"quote_operator","core:S49",[58,90])
	_actor(x.world,"other_user","core:S49",[61,90])
	_actor(x.world,"far","core:S49",[55,86])
	_actor(x.world,"other_floor","core:S49",[38,70],2)
	_actor(x.world,"lying","core:S49",[39,81])
	x.world.facts.actors.lying.posture="lying"
	x.world.facts.actors.lying.facing=PI*0.5
	x.world.facts.actors.lying.support_facility_id="quote_sofa"
	x.world.facts.actors.lying.location.height_m=0.5
	_actor(x.world,"rotating","core:S53",[50,86])
	# Reverse lexical insertion is intentional: raw facts order decides a tie.
	_actor(x.world,"z_first","core:S49",[50,90])
	_actor(x.world,"a_second","core:S49",[52,90])
	x.world.touch(false)
	var actual: CountedSpace=CountedSpace.new(content)
	var rows: Array=[]
	rows.append(_quote_pair(x.world,actual,"clear_many_regions",true))
	var first: Dictionary=rows.back()
	checks.independent_fixed_desk_regions=first.actual.get("regions",[])==[[38,69,2,1],[38,70,1,1],[39,68,1,1],[40,69,1,1]]
	checks.lazy_one_read_per_person=int(first.actual_reads.get("far",0))==1 and int(first.control_reads.get("far",0))>1
	checks.excluded_before_computation=not first.actual_reads.has("quote_user") and not first.actual_reads.has("quote_operator") and not first.actual_reads.has("other_floor")
	# Both real small bodies intersect one patient region without each other.
	_at(x.world,"z_first",[38,70]);_at(x.world,"a_second",[38.5,70])
	x.world.touch(false)
	checks.simultaneous_bodies_do_not_overlap=not actual.body_rectangle(x.world.facts.actors.z_first).intersects(actual.body_rectangle(x.world.facts.actors.a_second),false)
	rows.append(_quote_pair(x.world,actual,"same_region_facts_order",false,"展开或操作区域有实际身体：z_first"))
	# Reinsert only one record: equal identities/geometry, opposite fact order.
	var first_record: Dictionary=x.world.facts.actors.z_first
	x.world.facts.actors.erase("z_first");x.world.facts.actors["z_first"]=first_record
	x.world.touch(false)
	rows.append(_quote_pair(x.world,actual,"same_region_reordered_facts",false,"展开或操作区域有实际身体：a_second"))
	# Restore raw order. An earlier actor in a later region must not win.
	var second_record: Dictionary=x.world.facts.actors.a_second
	x.world.facts.actors.erase("a_second");x.world.facts.actors["a_second"]=second_record
	_at(x.world,"z_first",[39,68]);_at(x.world,"a_second",[38,70])
	x.world.touch(false)
	rows.append(_quote_pair(x.world,actual,"patient_region_precedes_repair_region",false,"展开或操作区域有实际身体：a_second"))
	_clear_people(x.world)
	_at(x.world,"quote_user",[38,70]);_at(x.world,"quote_operator",[40,69])
	x.world.touch(false)
	rows.append(_quote_pair(x.world,actual,"actual_participants_allowed",true))
	checks.allowed_not_computed=not rows.back().actual_reads.has("quote_user") and not rows.back().actual_reads.has("quote_operator")
	_clear_people(x.world);x.world.touch(false)
	rows.append(_quote_pair(x.world,actual,"different_floor_same_xy",true))
	checks.other_floor_not_computed=not rows.back().actual_reads.has("other_floor")
	# These probes use authored S49 dimensions and an actual supporting sofa.
	# At +pi/2 the long lying body reaches west of its own one-cell origin.
	var body: Dictionary=content.definition("species","core:S49").body
	var probe_x: float=39.5-float(body.height_m)/HospitalSpace.CELL_METERS+0.1
	var probe_y: float=81.5-float(body.width_m)/(2.0*HospitalSpace.CELL_METERS)+0.1
	var lying_probe:=Rect2(probe_x,probe_y,0.1,0.1)
	checks.lying_probe_beyond_one_cell=lying_probe.end.x<39.0
	rows.append(_raw_pair(x.world,actual,"full_lying_support_body",lying_probe,"lying"))
	x.world.facts.actors.lying.posture="seated"
	x.world.touch(false)
	rows.append(_raw_pair(x.world,actual,"posture_changed_next_call",lying_probe,""))
	rows.append(_quote_pair(x.world,actual,"posture_changed_next_quote",true))
	checks.posture_recomputed_next_quote=int(rows.back().actual_reads.get("lying",0))==1
	# S53 has distinct width/depth; this interior probe is clear before and
	# occupied after a quarter turn, with no edge tolerance or reduced body.
	var turning_probe:=Rect2(50.4,86.8,0.05,0.05)
	rows.append(_raw_pair(x.world,actual,"facing_before",turning_probe,""))
	x.world.facts.actors.rotating.facing=PI*0.5
	x.world.touch(false)
	rows.append(_raw_pair(x.world,actual,"facing_after",turning_probe,"rotating"))
	rows.append(_quote_pair(x.world,actual,"facing_changed_next_quote",true))
	checks.facing_recomputed_next_quote=int(rows.back().actual_reads.get("rotating",0))==1
	var saved: Dictionary=x.world.freeze()
	var old_tick: int=x.world.sim_tick
	var old_revision: int=x.world.revision
	var replacement: Dictionary=saved.duplicate(true)
	replacement.actors.z_first.location.cell=[38,70]
	x.world.facts=replacement
	checks.same_id_facts_replacement_keeps_clock=x.world.sim_tick==old_tick and x.world.revision==old_revision
	rows.append(_quote_pair(x.world,actual,"same_id_replaced_facts",false,"展开或操作区域有实际身体：z_first"))
	x.world.facts=saved.duplicate(true)
	rows.append(_quote_pair(x.world,actual,"facts_restored",true))
	# Scope behavior still uses the existing index and exclusions unchanged.
	rows.append(_quote_pair(x.world,actual,"existing_scoped_branch",true,"","quote_user",true))
	checks.scope_does_not_use_raw=rows.back().actual_raw_calls==0 and rows.back().control_raw_calls==0
	# A real production reservation is a new boundary, not a shared quote.
	var reserved: String=actual.reserve_facility(x.world,"quote_desk","quote_user","quote_user",["quote_operator"])
	checks.real_reservation_committed=reserved.is_empty() and x.world.facts.adaptations.has("quote_desk")
	rows.append(_quote_pair(x.world,actual,"reservation_seen_by_next_quote",false,"展开区域与已有实际预约相交","other_user"))
	# The owner is already outside every held region; real release is legal.
	actual.release_adaptations(x.world)
	checks.actual_unoccupied_reservation_released=not x.world.facts.adaptations.has("quote_desk")
	rows.append(_quote_pair(x.world,actual,"released_reservation_seen",true))
	# Fresh direct calls must also retain first-hit laziness.
	_at(x.world,"z_first",[38,70]);_at(x.world,"a_second",[38.5,70])
	x.world.touch(false)
	rows.append(_raw_pair(x.world,actual,"first_hit_stops_raw_scan",Rect2(38,70,1,1),"z_first"))
	checks.no_precompute_after_first_hit=not rows.back().actual_reads.has("a_second")
	# Each old four-argument call must own a fresh observation boundary.
	_at(x.world,"z_first",[50,90]);_at(x.world,"a_second",[52,90])
	x.world.touch(false)
	rows.append(_raw_pair(x.world,actual,"four_args_same_world_now_clear",Rect2(38,70,1,1),""))
	_at(x.world,"z_first",[38,70]);x.world.touch(false)
	rows.append(_raw_pair(x.world,actual,"four_args_same_world_restored",Rect2(38,70,1,1),"z_first"))
	var other_source: Dictionary=x.world.freeze()
	other_source.actors.z_first.location.cell=[50,90]
	var other_world: WorldState=WorldState.new(other_source)
	checks.four_arg_world_owners_distinct=other_world.get_instance_id()!=x.world.get_instance_id() and not is_same(other_world.facts,x.world.facts) and other_world.facts.actors.has("z_first")
	rows.append(_raw_pair(other_world,actual,"four_args_other_world_same_ids_clear",Rect2(38,70,1,1),""))
	_at(other_world,"z_first",[38.6,70]);other_world.touch(false)
	rows.append(_raw_pair(other_world,actual,"four_args_other_world_small_body",Rect2(38,70,1,1),"z_first"))
	# Same ID and origin, different authored body/clearance alignment. The
	# small body intersects the probe; the S53 body's left edge is east of it.
	other_world.facts.actors.z_first.species_id="core:S53"
	other_world.touch(false)
	rows.append(_raw_pair(other_world,actual,"four_args_other_world_changed_body",Rect2(38,70,1,1),""))
	rows.append(_raw_pair(x.world,actual,"four_args_original_world_after_other_body",Rect2(38,70,1,1),"z_first"))
	for row: Dictionary in rows: checks[str(row.label)]=row.ok
	checks.final_world_valid=x.world.validate(content).is_empty()
	x.sim.dispose()
	return {"checks":checks,"rows":rows,"scope":"Complete raw quote/body calculation controls only; no elapsed gameplay, arrival or movement is claimed."}

func _actor(world: WorldState, id: String, species: String, cell: Array, floor_id: int = 1) -> void:
	world.facts.actors[id]={"id":id,"name":id,"species_id":species,"location":{"kind":"floor","floor_id":floor_id,"cell":cell.duplicate(),"height_m":0.0},"facing":0.0,"posture":"standing"}

func _at(world: WorldState, id: String, cell: Array) -> void:
	world.facts.actors[id].location.cell=cell.duplicate()

func _clear_people(world: WorldState) -> void:
	for row: Array in [["quote_user",[55,90]],["quote_operator",[58,90]],["z_first",[50,90]],["a_second",[52,90]]]: _at(world,str(row[0]),row[1])

func _quote_pair(world: WorldState, actual: CountedSpace, label: String, expected_ok: bool, expected_reason: String = "", actor_id: String = "quote_user", scoped: bool = false) -> Dictionary:
	var control: CompleteRawSpace=CompleteRawSpace.new(content)
	actual.reset_observations()
	var before: Dictionary=world.freeze()
	if scoped: actual.begin_route_query(world)
	var a: Dictionary=actual.facility_quote(world,"quote_desk",actor_id,["quote_operator"])
	if scoped: actual.end_route_query()
	var actual_readonly: bool=world.freeze()==before
	if scoped: control.begin_route_query(world)
	var b: Dictionary=control.facility_quote(world,"quote_desk",actor_id,["quote_operator"])
	if scoped: control.end_route_query()
	var validation: String=world.validate(content)
	var checks: Dictionary={"complete_result_equal":var_to_bytes(a)==var_to_bytes(b),"independent_expected_outcome":a.get("ok",false)==expected_ok and (expected_ok or a.get("reason","")==expected_reason),"readonly":actual_readonly and world.freeze()==before,"valid_input":validation.is_empty(),"same_region_checks":actual.raw_calls==control.raw_calls,"one_raw_computation_per_person":actual.raw_body_reads.values().all(func(n: int)->bool:return n==1),"closed_scopes":actual._route_queries.is_empty() and control._route_queries.is_empty()}
	return {"label":label,"ok":not checks.values().has(false),"checks":checks,"validation":validation,"actual":a,"control":b,"actual_reads":actual.raw_body_reads.duplicate(),"control_reads":control.raw_body_reads.duplicate(),"actual_raw_calls":actual.raw_calls,"control_raw_calls":control.raw_calls}

func _raw_pair(world: WorldState, actual: CountedSpace, label: String, probe: Rect2, expected_id: String) -> Dictionary:
	var control: CompleteRawSpace=CompleteRawSpace.new(content)
	actual.reset_observations()
	var before: Dictionary=world.freeze()
	var a: String=actual._blocking_actor(world,1,probe,["quote_user","quote_operator"])
	var b: String=control._blocking_actor(world,1,probe,["quote_user","quote_operator"])
	var validation: String=world.validate(content)
	var checks: Dictionary={"independent_body_and_order":a==expected_id and b==expected_id,"readonly":world.freeze()==before,"valid_input":validation.is_empty()}
	return {"label":label,"ok":not checks.values().has(false),"checks":checks,"validation":validation,"actual_id":a,"control_id":b,"actual_reads":actual.raw_body_reads.duplicate(),"control_reads":control.raw_body_reads.duplicate()}
