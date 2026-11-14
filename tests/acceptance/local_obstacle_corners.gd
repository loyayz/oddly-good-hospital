extends RefCounted

func run(content: HospitalContent, selected: Array) -> Dictionary:
 var suite: RefCounted=load("res://tests/acceptance/space.gd").new()
 suite.content=content
 var rows: Array=[]
 for id: String in selected:
  match id:
   "LOCAL-REJOIN-RESUME-REQUEST": rows.append(_resume_request(suite))
   "LOCAL-REJOIN-RESUME-LANDING": rows.append(_resume_landing(suite))
   "LOCAL-FIXED-REGIONS": rows.append(_fixed_regions(suite))
   _: rows.append({"case":id,"ok":false,"error":"Unknown case"})
 return {"ok":not rows.is_empty() and rows.all(func(row: Dictionary)->bool:return row.ok),"cases":rows}

func _fixed_regions(suite: RefCounted)->Dictionary:
 var sim: HospitalSimulation=suite._fixture()
 suite._add_actor(sim,"fixed_walker","core:S49",[40,80])
 suite._add_actor(sim,"fixed_body","core:S49",[41,80])
 var geometry:=HospitalSpace.new(suite.content)
 geometry._ensure_actor_index(sim.world)
 var service:=HospitalMovement.new(geometry)
 var actor: Dictionary=sim.world.facts.actors.fixed_walker
 var fixed: Array=["fixed_body"]
 var side:=Vector2(40,81)
 var forward:=Vector2(41,80)
 var before: Dictionary=sim.world.freeze()
 var clear: bool=service._local_fixed_exit_clear(sim.world,actor,side,fixed)
 var blocked: bool=not service._local_fixed_exit_clear(sim.world,actor,forward,fixed)
 var readonly: bool=before==sim.world.freeze()
 # Declare a later independent input and publish it through its spatial owner.
 sim.world.facts.actors.fixed_body.location.cell=[42,80]
 sim.world.touch(false)
 geometry.sync_actor(sim.world,"fixed_body")
 before=sim.world.freeze()
 var fresh_clear: bool=service._local_fixed_exit_clear(sim.world,actor,forward,fixed)
 readonly=readonly and before==sim.world.freeze()
 # A non-floor body without exposed indexed regions cannot prove a bypass.
 sim.world.facts.actors.fixed_body.location={"kind":"outside"}
 sim.world.touch(false)
 geometry.sync_actor(sim.world,"fixed_body")
 before=sim.world.freeze()
 var fails_closed: bool=not service._local_fixed_exit_clear(sim.world,actor,side,fixed)
 readonly=readonly and before==sim.world.freeze()
 var checks: Dictionary={"clear_and_blocked_exits":clear and blocked,"next_query_reads_current_body":fresh_clear,"missing_regions_remain_blocked":fails_closed,"readonly":readonly}
 var result: Dictionary={"case":"LOCAL-FIXED-REGIONS","ok":not checks.values().has(false),"checks":checks}
 sim.dispose()
 return result

# A legal completed local stop is beyond the reach of the original leg's
# adjacent connectors. The normal route queue continues the same request.
func _resume_request(suite: RefCounted) -> Dictionary:
 var sim: HospitalSimulation=suite._fixture()
 var goal: Array=[48,70]
 var stop: Array=[40,73]
 suite._add_actor(sim,"walker","core:S49",stop)
 suite._add_actor(sim,"fixed_body","core:S49",[46,74])
 sim.world.facts.move_request_next=1
 sim.world.facts.moves["walker"]={"actor_id":"walker","path":[{"kind":"floor","floor_id":1,"cell":goal.duplicate()}],"cursor":0,
  "travelled":[{"kind":"floor","floor_id":1,"cell":stop.duplicate()}],"blocked_since":-1,"target_floor":1,"target_cell":goal.duplicate(),
  "request_sequence":1,"local_move":{"origin":[40,70],"target":{"kind":"floor","floor_id":1,"cell":stop.duplicate()}}}
 sim.world.touch()
 var validation: String=sim.world.validate(suite.content)
 var probe: RefCounted=load("res://tests/acceptance/movement_detour.gd").new()
 var restore: Dictionary=probe._restore_boundary(suite,sim,"walker",["walker","fixed_body"])
 var stale: Dictionary=sim.world.freeze()
 stale.moves.walker.local_move.corners=[{"kind":"floor","floor_id":1,"cell":[41,73]}]
 var stale_error: String=WorldState.new(stale).validate(suite.content)
 var first_error: String=probe._tick(suite,sim,["walker","fixed_body"])
 var move: Dictionary=sim.world.facts.moves.walker
 var handoff: bool=sim.space.at(sim.world,"walker",1,stop) and move.get("route_pending",false) and not move.has("local_move")
 var errors: Array=[]
 var retained: bool=true
 for tick: int in 160:
  var error: String=probe._tick(suite,sim,["walker","fixed_body"])
  if not error.is_empty():errors.append(error);break
  move=sim.world.facts.moves.get("walker",{})
  if move.is_empty():break
  retained=retained and int(move.request_sequence)==1 and move.target_cell==goal
 var arrived: bool=sim.space.at(sim.world,"walker",1,goal) and not sim.world.facts.moves.has("walker")
 var dispatches: int=int(sim.space.query_counts.get("route_dispatches",0))
 var checks: Dictionary={"valid_input":validation.is_empty(),"handoff_at_real_position":first_error.is_empty() and handoff,"safe_steps":errors.is_empty(),
  "saved_boundary_restores":restore.get("ok",false),"unsupported_corner_state_rejected":not stale_error.is_empty(),"same_goal_and_request":retained,
  "original_goal_reached":arrived,"one_route_dispatch":dispatches==1,"fixed_actor_kept":sim.space.at(sim.world,"fixed_body",1,[46,74])}
 sim.dispose()
 return {"case":"LOCAL-REJOIN-RESUME-REQUEST","ok":not checks.values().has(false),"checks":checks,"validation":validation,"first_error":first_error,"errors":errors,"restore":restore,"dispatches":dispatches}

func _resume_landing(suite: RefCounted) -> Dictionary:
 var sim: HospitalSimulation=suite._fixture()
 suite._history_height(sim,2)
 var built: CommandResult=suite._command(sim,"connector_build",{"definition_id":"core:VC03","floor_id":1,"cell":[36,69]})
 var id: String=suite._connection(sim)
 var extended: CommandResult=suite._command(sim,"connector_extend",{"connection_id":id,"floor_id":2})
 var goal: Array=[48,82]
 suite._add_actor(sim,"walker","core:S49",[44,82])
 var actor: Dictionary=sim.world.facts.actors.walker
 var request: String=sim.space.request_move(sim.world,"walker",2,goal)
 var issued: bool=suite._wait(sim,func()->bool:
  var move: Dictionary=sim.world.facts.moves.get("walker",{})
  return HospitalTransit.journey(move).get("connector_id","")==id and sim.space.movement._local_floor_segment(actor,move),20,suite._movement_tick.bind(sim))
 if not issued:
  sim.dispose()
  return {"case":"LOCAL-REJOIN-RESUME-LANDING","ok":false,"checks":{"issued_cross_floor_journey":false}}
 var move: Dictionary=sim.world.facts.moves.walker
 var sequence: int=int(move.request_sequence)
 # Legal input at a completed local stop before reaching the queue area.
 var origin: Vector2=ConvoyTrail.point(actor.location.cell)
 var direction: Vector2=(ConvoyTrail.point(move.path[move.cursor].cell)-origin).sign()
 var side: Vector2=Vector2(-direction.y,direction.x)*3.0
 var stop: Dictionary={}
 for candidate: Vector2 in [origin+side,origin-side]:
  if sim.space.movement._local_path_clear(sim.world,actor,candidate):
   stop=sim.space.movement._floor_point(actor,candidate)
   break
 if stop.is_empty():
  sim.dispose()
  return {"case":"LOCAL-REJOIN-RESUME-LANDING","ok":false,"checks":{"legal_side_stop":false}}
 actor.location.cell=stop.cell.duplicate()
 sim.space.sync_actor(sim.world,"walker")
 move.local_move={"origin":[origin.x,origin.y],"target":stop}
 var validation: String=sim.world.validate(suite.content)
 suite._movement_tick(sim)
 var handoff: bool=not move.has("local_move") and move.get("route_pending",false) and not move.has("route_waypoint")
 var arrived: bool=false
 var boarded: bool=false
 var retained: bool=true
 var error: String=""
 for tick: int in 700:
  suite._movement_tick(sim)
  error=sim.world.validate(suite.content)
  if not error.is_empty():break
  boarded=boarded or actor.location.kind=="transit"
  move=sim.world.facts.moves.get("walker",{})
  if move.is_empty():
   arrived=sim.space.at(sim.world,"walker",2,goal)
   break
  retained=retained and move.target_cell==goal and int(move.target_floor)==2 and int(move.request_sequence)==sequence
 var checks: Dictionary={"built":built.accepted and extended.accepted,"valid_input":validation.is_empty() and request.is_empty(),
  "movement_resumes_original_journey":handoff,"same_request":retained,"actually_boarded":boarded,"actually_arrived":arrived,"world_valid":error.is_empty()}
 sim.dispose()
 return {"case":"LOCAL-REJOIN-RESUME-LANDING","ok":not checks.values().has(false),"checks":checks,"validation":validation,"error":error}
