extends "res://tests/acceptance/public_select_absent.gd"

# The existing world type index is shared by all services. Selection must
# consult its requested type buckets rather than enumerate facility records.
class CountingWorld extends WorldState:
	var definition_queries: Array = []
	var facility_enumerations: int = 0
	func facility_ids(definition_id: String) -> Array:
		definition_queries.append(definition_id)
		return super.facility_ids(definition_id)
	func ids(collection: String) -> Array:
		if collection=="facilities": facility_enumerations += 1
		return super.ids(collection)

func run_index_case(database: HospitalContent) -> Dictionary:
	_content = database
	var x: Dictionary = _areas()
	_visit(x,"absent_select",[38,74])
	x.world.touch()
	# Validate the identical source before construction so validation itself
	# cannot prewarm or increment the measured world's facility index.
	var checks: Dictionary = {"legal_input":x.world.validate(database).is_empty()}
	var world: CountingWorld = CountingWorld.new(x.world.freeze())
	var areas: CountingAreas = _probe()
	var rows: Array = []
	var original: Dictionary = world.freeze()
	var entries: Dictionary = {"keep":{"unchanged":true}}
	var result: Dictionary = areas.select(world,ACTOR,["core:FUR07"],[""],"toilet",[],MAX_TICKS,entries)
	checks.cold_absent_uses_one_existing_index_build = result.is_empty() and world.definition_queries==["core:FUR07"] and world.facility_enumerations==1
	checks.absent_keeps_geometry_and_body_queries_cold = areas.ensure_calls==0 and areas.space.dynamic_begins==0 and areas.space.actor_index_calls==0
	checks.readonly_facts_and_output = world.freeze()==original and entries=={"keep":{"unchanged":true}}
	var buckets: Dictionary = world._facility_definitions
	var chairs: Array = world.facility_ids("core:FUR09")
	# Ordinary dispatch boundaries retain the same static membership. Both
	# unknown and duplicate definitions are valid conservative presence asks.
	for definitions: Array in [["core:FUR07"],["core:FUR07","unknown","core:FUR07"],[]]:
		world.facts.sim_tick += 1
		world.touch(false)
		world.definition_queries.clear()
		world.facility_enumerations = 0
		var before: Dictionary = world.freeze()
		result = areas.select(world,ACTOR,definitions,[""],"seat",[],MAX_TICKS,entries)
		rows.append({"definitions":definitions,"ok":result.is_empty() and world.definition_queries==definitions and world.facility_enumerations==0 and areas.ensure_calls==0 and world.freeze()==before and is_same(buckets,world._facility_definitions) and is_same(chairs,world._facility_definitions["core:FUR09"])})
	checks.warm_absent_only_reads_requested_buckets = rows.all(func(row: Dictionary)->bool:return row.ok)
	# Patients use actual public-floor furniture; no removed waiting room.
	# Further type reads inside the real region index do not extend presence lookup.
	world.definition_queries.clear()
	result = areas.select(world,ACTOR,["core:FUR07","core:FUR09","unknown"],[""],"seat")
	checks.match_stops_presence_lookup_and_keeps_real_selection = world.definition_queries.slice(0,2)==["core:FUR07","core:FUR09"] and not "unknown" in world.definition_queries and result.get("area",{}).get("facility_id","")=="west_chair" and areas.space.dynamic_begins==1
	# Failure is a live filter, not cached definition absence. It must recover
	# on the next ordinary tick without rebuilding static membership.
	for failed: bool in [true,false]:
		for facility: Dictionary in world.facts.facilities.values(): facility.failed = failed
		world.touch(false)
		world.definition_queries.clear()
		result = areas.select(world,ACTOR,["core:FUR09"],[""],"seat")
		checks["live_failure" if failed else "live_recovery"] = result.is_empty()==failed and world.definition_queries[0]=="core:FUR09" and is_same(chairs,world._facility_definitions["core:FUR09"])
	checks.no_premature_ownership = world.facts.adaptations.is_empty() and world.facts.waiting_life.seats.is_empty()
	# Build commits replace facts on the same WorldState. Equal facility
	# counts must not retain old definition membership through that setter.
	x.world.facts.facilities.clear()
	_facility(x,"west_light","core:FUR19",[36,68])
	_facility(x,"east_light","core:FUR19",[50,68])
	x.world.touch()
	checks.equal_count_replacement_input_is_legal = x.world.validate(database).is_empty() and x.world.facts.facilities.size()==world.facts.facilities.size()
	world.facts = x.world.freeze()
	var previous_ensure: int = areas.ensure_calls
	result = areas.select(world,ACTOR,["core:FUR09"],[""],"seat")
	checks.same_world_fact_replacement_discards_old_type = result.is_empty() and areas.ensure_calls==previous_ensure and world.facility_ids("core:FUR09").is_empty() and world.facility_ids("core:FUR19")==["east_light","west_light"]
	world.facts = original.duplicate(true)
	result = areas.select(world,ACTOR,["core:FUR09"],[""],"seat")
	checks.same_world_fact_restore_recovers_type = result.get("area",{}).get("facility_id","")=="west_chair" and world.facility_ids("core:FUR19").is_empty() and world.facility_ids("core:FUR09")==["east_chair","west_chair"]
	checks.legal_final_and_closed_queries = world.validate(database).is_empty() and areas.space._route_queries.is_empty()
	_release(x)
	_owners.clear()
	return {"ok":not checks.values().has(false),"checks":checks,"observations":rows,"scope":"Static type lookup and real read-only region selection; actual arrival and occupancy are verified separately."}


func run_membership_case(database: HospitalContent) -> Dictionary:
	_content=database
	var x: Dictionary=_areas()
	var world: CountingWorld=CountingWorld.new(x.world.freeze())
	var original: Dictionary=world.freeze()
	var checks: Dictionary={"legal_input":world.validate(database).is_empty()}
	var chairs: Array=world.facility_ids("core:FUR09")
	checks.cold_sorted=chairs==["east_chair","west_chair"] and world.facility_enumerations==1
	world.facility_enumerations=0
	for index: int in 3:
		world.facts.facilities.west_chair.cell[0]+=0.25
		world.touch()
		var before: Dictionary=world.freeze()
		checks["layout_only_verified_reuse_"+str(index)]=world.facility_ids("core:FUR09")==["east_chair","west_chair"] and is_same(chairs,world._facility_definitions["core:FUR09"]) and world.facility_enumerations==0 and world.freeze()==before
	world.facts.facilities.west_chair.cell=original.facilities.west_chair.cell.duplicate()
	world.touch()
	world.facility_ids("core:FUR09")
	world.facts.facilities.west_chair.definition_id="core:FUR19"
	world.collection_changed("facilities")
	world.touch()
	checks.same_count_type_edit_rebuilds=world.facility_ids("core:FUR09")==["east_chair"] and world.facility_ids("core:FUR19")==["west_chair"]
	world.facts.facilities.west_chair.definition_id="core:FUR09"
	world.collection_changed("facilities")
	world.touch()
	world.facility_ids("core:FUR09")
	var renamed: Dictionary=world.facts.facilities.west_chair.duplicate(true)
	renamed.id="renamed_chair"
	world.facts.facilities.erase("west_chair")
	world.facts.facilities.renamed_chair=renamed
	world.collection_changed("facilities")
	world.touch()
	checks.same_count_remove_add_rebuilds_sorted=world.facility_ids("core:FUR09")==["east_chair","renamed_chair"]
	world.facts.facilities=original.facilities.duplicate(true)
	checks.same_count_container_replacement_without_touch_rebuilds=world.facility_ids("core:FUR09")==["east_chair","west_chair"] and world.facility_ids("core:FUR19").is_empty()
	world.facts.facilities.erase("west_chair")
	checks.count_change_without_touch_rebuilds=world.facility_ids("core:FUR09")==["east_chair"]
	world.facts.facilities.west_chair=original.facilities.west_chair.duplicate(true)
	checks.reinsert_without_touch_rebuilds=world.facility_ids("core:FUR09")==["east_chair","west_chair"]
	var missing: Array=world.facility_ids("missing_type")
	missing.append("caller")
	checks.missing_bucket_is_independent=world.facility_ids("missing_type").is_empty()
	world.facility_enumerations=0
	world.touch(false)
	checks.ordinary_revision_retains_classification=world.facility_ids("core:FUR09")==["east_chair","west_chair"] and world.facility_enumerations==0
	var cold: WorldState=WorldState.new(world.freeze())
	checks.fact_only_restore_rebuilds_membership=cold._facility_definitions.is_empty() and cold.facility_ids("core:FUR09")==["east_chair","west_chair"] and cold.freeze()==world.freeze()
	world.facts.facilities.clear()
	checks.clear_and_empty=world.facility_ids("core:FUR09").is_empty() and world._facility_definitions.is_empty()
	world.facts=original.duplicate(true)
	checks.full_fact_replacement_and_legal_final=world.facility_ids("core:FUR09")==["east_chair","west_chair"] and world.validate(database).is_empty()
	_release(x)
	return {"checks":checks,"scope":"Legal pre-query state; classification and source invalidation only, no movement or use is claimed."}
