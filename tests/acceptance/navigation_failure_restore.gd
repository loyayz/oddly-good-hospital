extends RefCounted

func run(content: HospitalContent) -> Dictionary:
	var world: WorldState=HospitalFactory.create(HospitalSnapshots.uuid(),"导航结果恢复",false,content)
	var sim: HospitalSimulation=HospitalSimulation.new(world,content)
	world.facts.actors["walker"]={"id":"walker","name":"walker","species_id":"core:S49","location":{"kind":"floor","floor_id":1,"cell":[44,80],"height_m":0.0},"facing":0.0,"posture":"standing"}
	for cell: Array in [[39,80],[41,80],[40,79],[40,81]]:world.facts.floors.overrides["1"].blocked.append(cell)
	world.touch()
	var request: String=sim.space.request_floor_move(world,"walker",1,[40,80])
	var checks: Dictionary={"unattempted_request_has_no_result":sim.space.movement_failure(world,"walker").is_empty()}
	sim.space.advance(world,1)
	var before: Dictionary=world.freeze()
	var hot: Dictionary=sim.space.movement_failure(world,"walker")
	var loaded: WorldState=WorldState.new(before.duplicate(true))
	var cold: HospitalSpace=HospitalSpace.new(content)
	var cold_result: Dictionary=cold.movement_failure(loaded,"walker")
	checks.legal_input=world.validate(content).is_empty()
	checks.actual_dispatch_publishes_unreachable=request.is_empty() and hot.get("status","")=="unreachable" and world.facts.moves.walker.has("route_failure")
	checks.current_format_restore_keeps_actual_result=cold_result==hot
	checks.readonly_and_no_extra_dispatch=world.freeze()==before and loaded.freeze()==before and int(cold.query_counts.get("route_dispatches",0))==0
	var retained: Dictionary=loaded.facts.moves.walker.route_failure
	checks.repeated_observation_keeps_same_owned_result=cold.movement_failure(loaded,"walker")==hot and is_same(retained,loaded.facts.moves.walker.route_failure)
	var invalid: WorldState=WorldState.new(before.duplicate(true))
	invalid.facts.moves.walker.route_failure={"sequence":"bad"}
	checks.malformed_result_rejected=not invalid.validate(content).is_empty()
	invalid = WorldState.new(before.duplicate(true))
	invalid.facts.moves.walker.route_failure.basis.pop_back()
	checks.failure_without_observed_body_rejected = not invalid.validate(content).is_empty()
	loaded.facts.floors.overrides["1"].blocked.erase([41,80]);loaded.touch()
	var opened: Dictionary=loaded.freeze()
	checks.changed_geometry_invalidates_without_new_search=cold.movement_failure(loaded,"walker").is_empty() and loaded.freeze()==opened and int(cold.query_counts.get("route_dispatches",0))==0
	loaded.facts.floors.overrides["1"].blocked=before.floors.overrides["1"].blocked.duplicate(true);loaded.touch()
	checks.identical_complete_inputs_keep_original_result=cold.movement_failure(loaded,"walker")==hot
	var second: String=sim.space.request_floor_move(world,"walker",1,[44,82])
	checks.new_request_clears_previous_result=second.is_empty() and not world.facts.moves.walker.has("route_failure") and sim.space.movement_failure(world,"walker").is_empty()
	var actor: Dictionary=world.facts.actors.walker
	var zero: Rect2=sim.space.body_rectangle(actor)
	var shape: HospitalSpace.ActorShape=sim.space._actor_shapes.walker
	actor.facing=PI*0.5
	checks.cardinal_square_shares_shape=sim.space.body_rectangle(actor)==zero and sim.space._actor_shapes.walker==shape
	actor.posture="lying"
	checks.pose_change_rebuilds_shape=sim.space.body_rectangle(actor).has_area() and sim.space._actor_shapes.walker!=shape and sim.space._actor_shapes.walker.posture=="lying"
	actor.posture="standing";actor.facing=0.0
	checks.body_returns_to_original=sim.space.body_rectangle(actor)==zero
	sim.dispose()
	checks.merge(_reservation_boundary(content))
	return {"ok":not checks.values().has(false),"checks":checks,"failure":hot,"validation":world.validate(content)}

func _reservation_boundary(content: HospitalContent) -> Dictionary:
	var suite: RefCounted=load("res://tests/acceptance/operations.gd").new()
	suite._content=content
	var f: Dictionary=suite._new("失败结果的实际预约依赖")
	suite._staff(f,"owner","cleaner",[36,92])
	f.w.facts.actors.owner.species_id="core:S53";f.w.touch()
	f.s.space.sync_actor(f.w,"owner")
	var placed: bool=suite._place(f,"chair","core:FUR05",[44,80])
	f.w.facts.actors["walker"]={"id":"walker","name":"walker","species_id":"core:S49","location":{"kind":"floor","floor_id":1,"cell":[40,86],"height_m":0.0},"facing":0.0,"posture":"standing"}
	for cell: Array in [[39,80],[41,80],[40,79],[40,81]]:f.w.facts.floors.overrides["1"].blocked.append(cell)
	f.w.touch()
	var reserved: String=f.s.space.reserve_facility(f.w,"chair","owner","owner")
	# The impossible destination is structural. An unrelated chair reservation
	# neither establishes nor removes this actual attempt's failure.
	var request: String=f.s.space.request_floor_move(f.w,"walker",1,[40,80])
	f.s.space.movement._dispatch_routes(f.w,f.w.present_actor_count())
	var result: Dictionary=f.s.space.movement_failure(f.w,"walker")
	var checks: Dictionary={"reservation_input_legal":placed and reserved.is_empty() and request.is_empty() and f.w.validate(content).is_empty(),"real_reservation_attempt_publishes_result":result.get("status","")=="unreachable"}
	var loaded: WorldState=WorldState.new(f.w.freeze())
	var cold: HospitalSpace=HospitalSpace.new(content)
	checks.reservation_failure_restores=cold.movement_failure(loaded,"walker")==result and loaded.validate(content).is_empty()
	f.s.space.release_adaptations(f.w)
	var released: Dictionary=f.w.freeze()
	checks.released_reservation_keeps_actual_attempt_without_search=not f.w.facts.adaptations.has("chair") and f.s.space.movement_failure(f.w,"walker")==result and f.w.freeze()==released
	var static_result: Dictionary=f.s.space.movement_failure(f.w,"walker")
	checks.actual_result_omits_runtime_reservation_projection=static_result.get("status","")=="unreachable" and not f.w.facts.moves.walker.route_failure.floors[0].has("occupancy")
	var revision: int=f.w.geometry_revision
	reserved=f.s.space.reserve_facility(f.w,"chair","owner","owner")
	checks.unrelated_reservation_keeps_static_failure=reserved.is_empty() and revision==f.w.geometry_revision and f.s.space.movement_failure(f.w,"walker")==static_result
	loaded=WorldState.new(f.w.freeze());cold=HospitalSpace.new(content)
	checks.static_failure_with_reservation_restores=cold.movement_failure(loaded,"walker")==static_result and loaded.validate(content).is_empty()
	f.s.dispose()
	return checks
