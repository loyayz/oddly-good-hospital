extends "res://tests/acceptance/rooms_areas_guidance.gd"

# Each public facility keeps its own bounded area across unrelated changes.
func run_case(database: HospitalContent) -> Dictionary:
	content=database
	var x: Dictionary=_base()
	x.checks.facilities=_facility(x,"west","core:FUR17",[36,81]) and _facility(x,"east","core:FUR17",[55,81])
	var areas: HospitalPublicAreas=x.sim.space.public_areas
	var index: HospitalFacilityAreaIndex=x.sim.space.public_areas._facility_areas
	var west: Dictionary=areas.region(x.world,areas.for_facility(x.world,"west"))
	var east: Dictionary=areas.region(x.world,areas.for_facility(x.world,"east"))
	x.world.touch()
	areas._ensure(x.world)
	x.checks.unrelated_revision_retains_views=is_same(west,index.by_facility.west) and is_same(east,index.by_facility.east)
	x.world.facts.facilities.west.failed=true
	x.world.touch()
	areas._ensure(x.world)
	x.checks.failure_changes_use_not_membership=is_same(west,index.by_facility.west)
	x.checks.local_wall=_command(x,"build_wall",{"edges":[{"axis":"y","line":38,"low":79,"high":84}]}).accepted
	areas._ensure(x.world)
	x.checks.only_affected_projection_rebuilt=not is_same(west,index.by_facility.west) and is_same(east,index.by_facility.east)
	x.checks.wall_stops_spread=not index.by_facility.west.cells.has(Vector2i(38,81))
	var old_ref: Dictionary=index.by_facility.west.ref.duplicate(true)
	x.checks.move=_command(x,"build_move",{"target_id":"west","floor_id":1,"cell":[39,86]}).accepted
	areas._ensure(x.world)
	x.checks.old_projection_removed=areas.region(x.world,old_ref).is_empty() and not areas.for_facility(x.world,"west").is_empty()
	return _finish(x,{"scope":"bounded facility areas before and after a wall or facility move"})
