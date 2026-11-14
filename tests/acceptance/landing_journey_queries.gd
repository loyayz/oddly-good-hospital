extends RefCounted

# Calculation boundaries use real production routes. Actual FIFO, boarding,
# alighting, family grouping and restore are covered by the transit cases.
func run(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation=suite._transit_fixture()
	suite._add_actor(sim,"query_walker","core:S49",[52,82])
	var world: WorldState=sim.world
	var connection_id: String=suite._connection(sim)
	var cross: Dictionary=sim.space.route(world,"query_walker",2,[44,80],[],{},false,{"next_leg":true})
	var local: Dictionary=sim.space.route(world,"query_walker",1,[46,80])
	if not cross.ok or not local.ok: return suite._done(sim,false,{"cross":cross,"local":local})
	var movement: Dictionary={"actor_id":"query_walker","cursor":0,"path":cross.path}
	var before: Dictionary=world.freeze()
	var first: Dictionary=HospitalTransit.journey(movement)
	var checks: Dictionary={"real_terminal_connector":first.get("connector_id","")==connection_id and int(first.from)==1 and int(first.to)==2 and first==cross.path[-1]}
	var connector_index: int=cross.path.size()-1
	var same_trip: bool=true
	for cursor: int in range(connector_index+1):
		movement.cursor=cursor
		same_trip=same_trip and HospitalTransit.journey(movement)==first
	checks.same_trip_during_the_walk=same_trip
	movement.cursor=connector_index+1
	checks.cursor_after_connector=HospitalTransit.journey(movement).is_empty()
	movement.cursor=connector_index-cross.path.size()
	checks.negative_cursor=HospitalTransit.journey(movement)==first
	movement.path=cross.path.duplicate(true)
	checks.equal_array_replacement=HospitalTransit.journey(movement)==first
	movement.cursor=0
	movement.path=local.path
	checks.new_local_route=HospitalTransit.journey(movement).is_empty()
	movement.route_waypoint={"continuation":cross.path}
	checks.waypoint_uses_original_journey=HospitalTransit.journey(movement)==first
	movement.route_waypoint.continuation=local.path
	checks.replaced_continuation=HospitalTransit.journey(movement).is_empty()
	movement.erase("route_waypoint")
	movement.detour={"phase":"aside","ride":first}
	checks.detour_keeps_boarding_segment=HospitalTransit.journey(movement)==first and not LiftLandingQueue._has_continuation(movement,connection_id)
	movement.erase("detour")
	checks.readonly=world.freeze()==before
	# Production retargeting and route publication must not retain the previous
	# query's trip. Both observations follow actual movement ticks.
	var requested: String=sim.space.request_move(world,"query_walker",2,[44,80])
	suite._movement_tick(sim)
	var connection: Dictionary=world.facts.connectors[connection_id]
	var ride: Dictionary=HospitalTransit.journey(world.facts.moves.query_walker)
	checks.real_dispatch_current_ride=requested.is_empty() and ride==first
	checks.remote_walk_has_no_queue_target=not world.facts.moves.query_walker.has("route_waypoint") and connection.landing_queues.is_empty()
	var retargeted: String=sim.space.request_move(world,"query_walker",1,[46,80])
	suite._movement_tick(sim)
	checks.real_retarget_releases=retargeted.is_empty() and not sim.space.lift_landings.queued("query_walker")
	# Reach the actual landing with two walkers. Stable registered metadata is
	# read-only; changing a live request must not retain that old obligation.
	suite._add_actor(sim,"query_second","core:S49",[46,80])
	var first_request: String=sim.space.request_move(world,"query_walker",2,[44,80])
	var second_request: String=sim.space.request_move(world,"query_second",2,[46,80])
	var registered: bool=false
	var queue_checks: Dictionary={}
	for tick: int in 240:
		suite._movement_tick(sim)
		for line: Array in connection.landing_queues.values():
			for entry: Dictionary in line:
				if entry.actor_id!="query_second": continue
				registered=entry.leader_ids==["query_second"] and entry.members==["query_second"] and int(entry.destination)==2
		if registered: break
	checks.actual_registered_group=first_request.is_empty() and second_request.is_empty() and registered
	if registered: queue_checks=_queue_checks(suite,sim,connection_id)
	checks.stable_queue_observed=not queue_checks.is_empty()
	for name: String in queue_checks: checks[name]=queue_checks[name]
	var changed: String=sim.space.request_move(world,"query_second",1,[46,80])
	suite._movement_tick(sim)
	checks.registered_retarget_releases=changed.is_empty() and not sim.space.lift_landings.queued("query_second") and not connection.landing_queues.values().any(func(line: Array)->bool:return line.any(func(entry: Dictionary)->bool:return entry.actor_id=="query_second"))
	var actor: Dictionary=world.facts.actors.query_second
	var stop: String=sim.space.request_move(world,"query_second",int(actor.location.floor_id),actor.location.cell)
	var cancelled: bool=sim.space.cancel_ground_move(world,"query_second")
	checks.cancelled_move_is_removed=stop.is_empty() and cancelled and not world.facts.moves.has("query_second") and not sim.space.lift_landings.queued("query_second")
	var frozen: Dictionary=world.freeze()
	var cold: WorldState=WorldState.new(frozen.duplicate(true))
	var restored_landings: LiftLandingQueue = LiftLandingQueue.new()
	restored_landings.bind(cold)
	checks.cold_traffic_reads_same_facts=not restored_landings.queued("query_second") and world.freeze()==frozen
	checks.merge(_actual_tail(suite))
	checks.merge(_tail_at_plot_edge(suite))
	return suite._done(sim,checks.values().all(func(ok: bool)->bool:return ok),{"checks":checks})

func _actual_tail(suite: RefCounted) -> Dictionary:
	var sim: HospitalSimulation=suite._transit_fixture()
	var car: Dictionary=sim.world.facts.connectors[suite._connection(sim)]
	var anchor: Vector2=ConvoyTrail.point(car.anchor)
	car.floor_id=2
	suite._add_actor(sim,"actual_head","core:S49",[anchor.x+8,anchor.y+4])
	var head: String=sim.space.request_move(sim.world,"actual_head",2,[48,82])
	var known_head: bool=suite._wait(sim,func() -> bool: return LiftLandingQueue.head(car,1,1).get("actor_id")=="actual_head",160,suite._movement_tick.bind(sim))
	var first: Dictionary=LiftLandingQueue.head(car,1,1)
	var resumed_waiting: bool=false
	if known_head:
		var movement: Dictionary=sim.world.facts.moves.actual_head
		var sequence: int=movement.request_sequence
		var position: Array=sim.world.facts.actors.actual_head.location.cell.duplicate()
		sim.space.movement._replan_goal(sim.world,movement,true)
		sim.space.movement._dispatch_routes(sim.world,sim.world.present_actor_count())
		resumed_waiting=(
			not movement.has("lift_boarding_call") and is_same(LiftLandingQueue.head(car,1,1),first) and movement.request_sequence==sequence
			and sim.world.facts.actors.actual_head.location.cell==position
			and sim.world.validate(sim.space.content).is_empty()
		)
	suite._add_actor(sim,"tail_walker","core:S49",[anchor.x+9,anchor.y+10])
	var request: String=sim.space.request_move(sim.world,"tail_walker",2,[50,82])
	sim.space.movement._dispatch_routes(sim.world,sim.world.present_actor_count())
	var walker: Dictionary=sim.world.facts.moves.tail_walker
	var no_early_tail: bool=walker.has("queue_approach") and not walker.has("queue_area") and not sim.space.lift_landings.queued("tail_walker")
	var reached_tail: bool=suite._wait(sim,func() -> bool: return sim.space.lift_landings.queued("tail_walker"),160,suite._movement_tick.bind(sim))
	var passed: bool=head.is_empty() and request.is_empty() and known_head and no_early_tail and reached_tail and walker.has("queue_area") and sim.world.validate(sim.space.content).is_empty()
	sim.dispose()
	return {"nearby_walker_uses_real_tail":passed,"uninvited_replan_keeps_arrival_order":resumed_waiting}

func _tail_at_plot_edge(suite: RefCounted) -> Dictionary:
	# The 7-cell shaft and 3-cell repair apron must both fit the owned plot.
	var sim: HospitalSimulation=suite._transit_fixture([54,72])
	var connector_id: String=suite._connection(sim)
	var car: Dictionary=sim.world.facts.connectors.get(connector_id,{})
	if car.is_empty():
		sim.dispose()
		return {"plot_edge_landing_created":false}
	var row_y: float=float(car.anchor[1])
	suite._add_actor(sim,"edge_first","core:S49",[63.0,row_y])
	var first_request: String=sim.space.request_move(sim.world,"edge_first",2,[45,80])
	suite._movement_tick(sim)
	suite._add_actor(sim,"edge_second","core:S49",[62.0,row_y+2.0])
	var second_request: String=sim.space.request_move(sim.world,"edge_second",2,[49,80])
	sim.space.movement._dispatch_routes(sim.world,sim.world.present_actor_count())
	var no_early_join: bool=first_request.is_empty() and second_request.is_empty() and car.landing_queues.get("1:1",[]).is_empty()
	var arrived: Array[String]=[]
	var boarded: Array[String]=[]
	for tick: int in 600:
		suite._movement_tick(sim)
		for entry: Dictionary in car.landing_queues.get("1:1",[]):
			if not entry.actor_id in arrived: arrived.append(entry.actor_id)
		for group: Dictionary in car.passenger_groups:
			if not group.actor_id in boarded: boarded.append(group.actor_id)
		if sim.space.at(sim.world,"edge_first",2,[45,80]) and sim.space.at(sim.world,"edge_second",2,[49,80]):
			var passed: bool=arrived.size()==2 and boarded==arrived and sim.world.validate(sim.space.content).is_empty()
			sim.dispose()
			return {"plot_edge_no_early_join":no_early_join,"plot_edge_real_fifo_transport":passed}
	sim.dispose()
	return {"plot_edge_no_early_join":no_early_join,"plot_edge_real_fifo_transport":false}

func _queue_checks(suite: RefCounted, sim: HospitalSimulation, connector_id: String) -> Dictionary:
	var world: WorldState=sim.world
	var connection: Dictionary=world.facts.connectors[connector_id]
	var queue: Array=connection.landing_queues.get("1:1",[])
	if queue.is_empty(): return {}
	var entry: Dictionary=queue.back()
	var before: Dictionary=world.freeze()
	var route_builds: int=sim.space.query_counts.floor_route_builds
	var checks: Dictionary={"stable_arrivals_reused":is_same(queue,connection.landing_queues.get("1:1")) and is_same(entry,queue.back()) and world.freeze()==before and sim.space.query_counts.floor_route_builds==route_builds}
	checks.queue_has_no_position_state=not (entry.has("cell") or entry.has("owner_cells") or entry.has("layout_basis"))
	var restored:=WorldState.new(before)
	var restore_error: String=restored.validate(sim.space.content)
	checks.arrived_queue_restores=restore_error.is_empty() and restored.facts.connectors[connector_id].landing_queues==connection.landing_queues
	world.facts.actors.unrelated_landing_body=suite._actor("unrelated_landing_body","core:S50",[54,84],1)
	world.touch(false)
	sim.space.sync_actor(world,"unrelated_landing_body")
	var with_body: Dictionary=world.freeze()
	checks.unrelated_body_preserves_queue=world.freeze()==with_body and sim.space.query_counts.floor_route_builds==route_builds
	world.facts.floors.overrides["1"].blocked.append([52,90])
	world.touch()
	var edited: Dictionary=world.freeze()
	checks.unrelated_edit_preserves_queue=world.freeze()==edited
	return checks
