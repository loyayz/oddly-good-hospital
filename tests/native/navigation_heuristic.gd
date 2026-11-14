extends SceneTree

func _initialize() -> void:
	var content: HospitalContent = HospitalContent.new()
	var world: WorldState = HospitalFactory.create(HospitalSnapshots.uuid(),"候诊通行",false,content)
	var space: HospitalSpace = HospitalSpace.new(content)
	var start: Vector2i = Vector2i(40,70)
	var goal: Vector2i = Vector2i(45,70)
	var actor: Dictionary = {"id":"walker","name":"候诊人","species_id":"core:S49","location":{"kind":"floor","floor_id":1,"cell":[40,70],"height_m":0.0},"facing":0.0,"posture":"standing"}
	world.put("actors","walker",actor)
	var cache: NavigationCache = space._navigation
	var graph: FloorNavigation = cache.graph(space,world,1,actor,[],{})
	var checks: Dictionary = {}
	var distances_ok: bool = true
	for from_id: int in [0,95,96,1234,9215]:
		for to_id: int in [0,95,96,8096,9215]:
			var distance: int = absi(from_id%96-to_id%96)+absi(from_id/96-to_id/96)
			distances_ok = distances_ok and graph._estimate_cost(from_id,to_id)==float(distance)
	checks.manhattan = distances_ok
	var complete: Dictionary = cache.cached_floor_path(space,world,1,actor,graph,graph.geometry,start,goal)
	if complete.get("ok",false):
		checks.distance = complete.walking_distance==5
		complete.cells.clear()
		var again: Dictionary = cache.cached_floor_path(space,world,1,actor,graph,graph.geometry,start,goal)
		checks.independent_path = again.cells==[[41,70],[42,70],[43,70],[44,70],[45,70]]
	else: checks.distance = false
	var navigation: HospitalNavigation = HospitalNavigation.new(space)
	var bounds: Dictionary = {"landings":[],"unknown":false}
	checks.unscoped = navigation.waiting_travel_ticks(world,"walker",1,goal,bounds).is_empty()
	space.begin_dynamic_route_query(world)
	var waiting: Dictionary = navigation.waiting_travel_ticks(world,"walker",1,goal,bounds)
	checks.sealed_ticks = waiting.get("travel_ticks",-1)==ceili(5.0/space.walking_speed(actor)/WorldState.TICK_SECONDS)
	checks.no_landing = navigation.waiting_travel_ticks(world,"walker",2,goal,{"landings":[],"unknown":true}).is_empty()
	checks.safe_fractional = space.public_areas.safe_wait(world,"walker",1,[40.25,70.0])
	space.end_route_query()
	world.put("actors","other",{"id":"other","name":"路人","species_id":"core:S49","location":{"kind":"floor","floor_id":1,"cell":[40.25,70.0],"height_m":0.0},"facing":0.0,"posture":"standing"})
	space.sync_actor(world,"other")
	checks.occupied_fractional = not space.public_areas.safe_wait(world,"walker",1,[40.25,70.0])
	print(JSON.stringify(checks))
	quit(1 if checks.values().has(false) else 0)
