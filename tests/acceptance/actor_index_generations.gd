extends RefCounted

const ACTOR: String = "generation_subject"
const OTHER: String = "generation_other"
const ADDED: String = "generation_added"
const BED: String = "generation_bed"

# Observe a real accepted movement before the production phase discards its
# historical sweeps. Refreshing a derived index must not edit that evidence.
class AcceptedRefreshMovement:
	extends HospitalMovement
	var subject_id: String = ""
	var evidence: Dictionary = {}
	func _init(geometry: HospitalSpace) -> void:
		super(geometry)
	func _move_step(world: WorldState, actor: Dictionary, journey: Dictionary, segment: Dictionary) -> HospitalMovement.MotionResult:
		var before_point: Array = actor.location.cell
		var result: HospitalMovement.MotionResult = super._move_step(world,actor,journey,segment)
		if actor.id!=subject_id or actor.location.cell==before_point or not evidence.is_empty(): return result
		var actual: Vector2 = ConvoyTrail.point(actor.location.cell)-ConvoyTrail.point(before_point)
		var accepted: BodyIndex.Record = space._actor_index._sweeps.get(subject_id)
		if accepted==null:
			evidence = {"ok":false,"missing_real_accepted_sweep":true}
			return result
		var before: Dictionary = world.freeze()
		var from: Rect2 = accepted.sweep_from
		var to: Rect2 = accepted.sweep_to
		var regions: Array[Rect2] = accepted.regions.duplicate()
		var visits: int = int(space.query_counts.actor_index_actor_visits)
		space._indexed_revision = -1
		space.begin_dynamic_route_query(world)
		var current: BodyIndex.Record = space._actor_index.record(subject_id)
		var checks: Dictionary = {
			"actual_motion":actual!=Vector2.ZERO,
			"accepted_identity_preserved":space._actor_index._sweeps.get(subject_id)==accepted,
			"current_record_reused":current==accepted,
			"accepted_scratch_unchanged":accepted.sweep_from==from and accepted.sweep_to==to and accepted.regions==regions,
			"current_body_published":current.rect==space.body_rectangle(actor),
			"all_actors_revisited":int(space.query_counts.actor_index_actor_visits)-visits==world.facts.actors.size(),
			"facts_and_rng_unchanged":world.freeze()==before
		}
		space.end_route_query()
		evidence = {"ok":not checks.values().has(false),"checks":checks,"from":from,"to":to,"actual_motion":actual}
		return result

func run_case(suite: RefCounted) -> Dictionary:
	var raw: Dictionary = _raw_refresh(suite)
	var posture: Dictionary = _posture_refresh(suite)
	var compound: Dictionary = _compound_generations()
	var accepted: Dictionary = _accepted_refresh(suite)
	return {"ok":raw.ok and posture.ok and compound.ok and accepted.ok,"raw_owner_refresh":raw,"supported_posture":posture,"compound_generations":compound,"real_accepted_sweep":accepted}

# These calculations begin from explicit legal boundary inputs. They test
# observation of changed facts, not arrival, departure or elapsed movement.
func _force_refresh(space: HospitalSpace, world: WorldState) -> Dictionary:
	var before: Dictionary = world.freeze()
	var visits: int = int(space.query_counts.actor_index_actor_visits)
	var builds: int = int(space.query_counts.actor_index_builds)
	space._indexed_revision = -1
	space.begin_dynamic_route_query(world)
	space.end_route_query()
	var checks: Dictionary = {
		"all_actors_revisited":int(space.query_counts.actor_index_actor_visits)-visits==world.facts.actors.size(),
		"one_complete_refresh":int(space.query_counts.actor_index_builds)==builds+1,
		"facts_and_rng_unchanged":before==world.freeze(),
		"closed_scope":space._route_queries.is_empty(),
		"legal_boundary":world.validate(space.content).is_empty()
	}
	return {"ok":not checks.values().has(false),"checks":checks}

# Independent literal standing S49 bodies; no production geometry/index is
# used to derive the expected identities or strict edge-touch behavior.
func _literal_bodies_match(world: WorldState, space: HospitalSpace) -> bool:
	var probes: Array[Rect2] = [Rect2(0,0,96,96),Rect2(43,79,3,3),Rect2(49,87,3,3),Rect2(45,83,3,3)]
	for probe: Rect2 in probes:
		var expected: Array[String] = []
		for id: String in world.facts.actors:
			var actor: Dictionary = world.facts.actors[id]
			if actor.location.kind!="floor" or int(actor.location.floor_id)!=1: continue
			var origin: Vector2 = Vector2(float(actor.location.cell[0]),float(actor.location.cell[1]))
			var size: Vector2 = Vector2(0.7,0.7)/1.5
			var rectangle: Rect2 = Rect2(origin+(Vector2.ONE-size)*0.5,size)
			if probe.intersects(rectangle,false): expected.append(id)
		expected.sort()
		if space._actor_index.candidates(1,probe)!=expected: return false
	return true

func _raw_refresh(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var world: WorldState = sim.world
	world.put("actors",ACTOR,suite._actor(ACTOR,"core:S49",[44,80]))
	world.put("actors",OTHER,suite._actor(OTHER,"core:S49",[46,84]))
	var space: HospitalSpace = HospitalSpace.new(suite.content)
	space._ensure_actor_index(world)
	var record: BodyIndex.Record = space._actor_index.record(ACTOR)
	var original_rect: Rect2 = record.rect
	var revision: int = world.revision
	var checks: Dictionary = {"initial_literal_projection":_literal_bodies_match(world,space)}
	var observations: Array = []
	world.facts.actors[ACTOR].location.cell = [50,88]
	observations.append(_force_refresh(space,world))
	checks.raw_same_revision_refresh = world.revision==revision and record==space._actor_index.record(ACTOR) and record.rect!=original_rect and _literal_bodies_match(world,space)
	world.put("actors",ADDED,suite._actor(ADDED,"core:S49",[44,80]))
	world.erase("actors",OTHER)
	observations.append(_force_refresh(space,world))
	checks.same_count_add_and_remove = not space._actor_index._records.has(OTHER) and space._actor_index._records.has(ADDED) and _literal_bodies_match(world,space)
	var floor_location: Dictionary = world.facts.actors[ACTOR].location.duplicate(true)
	world.facts.actors[ACTOR].location = {"kind":"outside"}
	observations.append(_force_refresh(space,world))
	checks.floor_to_outside_removes_body = not space._actor_index._records.has(ACTOR) and _literal_bodies_match(world,space)
	world.facts.actors[ACTOR].location = floor_location
	observations.append(_force_refresh(space,world))
	checks.outside_to_floor_republishes_body = space._actor_index._records.has(ACTOR) and _literal_bodies_match(world,space)
	world.facts.actors.clear()
	observations.append(_force_refresh(space,world))
	checks.empty_owner_has_no_bodies = space._actor_index._records.is_empty() and not space._actor_index._has_current_records and _literal_bodies_match(world,space)
	world.facts.actors[ACTOR] = suite._actor(ACTOR,"core:S49",[44,80])
	observations.append(_force_refresh(space,world))
	checks.nonempty_after_empty = _literal_bodies_match(world,space)
	for observation: Dictionary in observations:
		if not observation.ok: checks.complete_readonly_refreshes = false
	if not checks.has("complete_readonly_refreshes"): checks.complete_readonly_refreshes = true
	var result: Dictionary = {"ok":not checks.values().has(false),"checks":checks,"observations":observations}
	sim.dispose()
	return result

func _posture_refresh(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	var world: WorldState = sim.world
	HospitalFactory._add_room(world,{"id":"generation_ward","type":"core:ward","anchor":[50,66],"size":[12,12],"door":{"definition_id":"core:DR01","offset":4}},suite.content)
	HospitalFactory._add_facility(world,{"id":BED,"definition_id":"core:EQ05","anchor":[54,69],"size":suite.content.facility_definition("core:EQ05").footprint.duplicate(),"room_id":"generation_ward"},suite.content)
	world.facts.actors[ACTOR] = suite._actor(ACTOR,"core:S49",[44,82])
	world.touch()
	var space: HospitalSpace = HospitalSpace.new(suite.content)
	space._ensure_actor_index(world)
	var record: BodyIndex.Record = space._actor_index.record(ACTOR)
	var standing_size: Vector2 = record.rect.size
	var actor: Dictionary = world.facts.actors[ACTOR]
	var reason: String = space.reserve_facility(world,BED,ACTOR,ACTOR)
	if not reason.is_empty():
		sim.dispose()
		return {"ok":false,"reservation_error":reason}
	# A legal supported-pose input, not a claim that arrival was simulated.
	actor.posture = "lying"
	actor.support_facility_id = BED
	actor.location = space.support_location(world,actor,world.facts.facilities[BED])
	var observations: Array = [_force_refresh(space,world)]
	var current: BodyIndex.Record = space._actor_index.record(ACTOR)
	var cold: HospitalSpace = HospitalSpace.new(suite.content)
	var cold_world: WorldState = WorldState.new(world.freeze())
	cold._ensure_actor_index(cold_world)
	var checks: Dictionary = {
		"same_owner_record_reused":current==record,
		"supported_pose_changes_body":current.rect.size!=standing_size,
		"lying_matches_facts_only_cold_projection":current.rect==cold._actor_index.record(ACTOR).rect
	}
	actor.posture = "standing"
	actor.erase("support_facility_id")
	actor.location = {"kind":"floor","floor_id":1,"cell":[44,82],"height_m":0.0}
	actor.facing = PI*0.5
	observations.append(_force_refresh(space,world))
	checks.standing_restores_real_size = current.rect.size==standing_size and current.rect==space.body_rectangle(actor)
	for observation: Dictionary in observations:
		if not observation.ok: checks.complete_readonly_refreshes = false
	if not checks.has("complete_readonly_refreshes"): checks.complete_readonly_refreshes = true
	var result: Dictionary = {"ok":not checks.values().has(false),"checks":checks,"observations":observations}
	sim.dispose()
	return result

func _compound_generations() -> Dictionary:
	# Two legal compound geometries have the same broad box and different
	# protected arms. Literal strict-overlap probes define the expected result.
	var index: BodyIndex = BodyIndex.new()
	var first: Array[Rect2] = [Rect2(10,10,1,4),Rect2(10,13,4,1)]
	var second: Array[Rect2] = [Rect2(10,10,1,4),Rect2(10,10,4,1)]
	var bottom: Rect2 = Rect2(13.25,13.25,0.25,0.25)
	var top: Rect2 = Rect2(13.25,10.25,0.25,0.25)
	var gap: Rect2 = Rect2(12,12,0.25,0.25)
	index.update_compound("compound",1,first)
	var record: BodyIndex.Record = index.record("compound")
	var broad: Rect2 = record.rect
	var checks: Dictionary = {"first_literal_regions":index.candidates(1,bottom)==["compound"] and index.candidates(1,top).is_empty() and index.candidates(1,gap).is_empty()}
	index.begin_boundary({"compound":true})
	checks.unpublished_generation_is_empty = index.candidates(1,broad).is_empty() and not index._has_current_records
	index.update_compound("compound",1,second)
	checks.same_bbox_replaces_exact_regions = index.record("compound")==record and record.rect==broad and record.regions==second and not is_same(record.regions,second) and index.candidates(1,bottom).is_empty() and index.candidates(1,top)==["compound"] and index.candidates(1,gap).is_empty()
	index.begin_boundary({"compound":true})
	index.update("compound",1,broad)
	checks.single_after_compound_clears_regions = record.regions.is_empty() and index.candidates(1,gap)==["compound"]
	index.begin_boundary({"compound":true})
	index.update("compound",2,broad)
	checks.floor_change_moves_native_entry = index.candidates(1,broad).is_empty() and index.candidates(2,broad)==["compound"]
	index.begin_boundary({})
	checks.removal_and_empty_generation = index._records.is_empty() and index.candidates(2,broad).is_empty() and not index._has_current_records
	return {"ok":not checks.values().has(false),"checks":checks}

func _accepted_refresh(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation = suite._fixture()
	suite._add_actor(sim,ACTOR,"core:S49",[44,80])
	var observer: AcceptedRefreshMovement = AcceptedRefreshMovement.new(sim.space)
	observer.subject_id = ACTOR
	sim.space.movement = observer
	var reason: String = sim.space.request_move(sim.world,ACTOR,1,[46,80])
	var ticks: int = 0
	while reason.is_empty() and observer.evidence.is_empty() and ticks<20:
		suite._movement_tick(sim)
		ticks += 1
	var checks: Dictionary = {
		"request_accepted":reason.is_empty(),
		"real_step_observed":not observer.evidence.is_empty() and bool(observer.evidence.get("ok",false)),
		"sweeps_expire_at_phase_end":sim.space._actor_index._sweeps.is_empty(),
		"legal_final_world":sim.world.validate(suite.content).is_empty()
	}
	var result: Dictionary = {"ok":not checks.values().has(false),"checks":checks,"actual_ticks":ticks,"evidence":observer.evidence,"request_error":reason}
	sim.dispose()
	return result
