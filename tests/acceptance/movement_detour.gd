extends RefCounted

class CollisionOnlyMovement extends HospitalMovement:
 func _plan_half_pass(_world: WorldState, _actor: Dictionary, _movement: Dictionary, _forward: Vector2, _sensor: Rect2, _nearby: Array) -> bool:
  return false

class FirstContactMovement extends HospitalMovement:
 var original_stop: Array=[]
 func _init(geometry: HospitalSpace) -> void:
  super(geometry)
 func _move_step(world: WorldState, actor: Dictionary, movement: Dictionary, segment: Dictionary) -> MotionResult:
  var result: MotionResult=super._move_step(world,actor,movement,segment)
  if result!=null and not result.blocker_actor_ids.is_empty() and original_stop.is_empty() and not movement.has("local_move") and segment.kind=="floor": original_stop=segment.cell.duplicate()
  return result

# Explicit movement boundaries. Actors are placed only when declaring inputs;
# every tested retreat, side step, return and arrival is a real movement tick.
func run(suite: RefCounted) -> Dictionary:
 var rows: Array=[]
 rows.append(_head_on(suite,false))
 rows.append(_head_on(suite,true))
 rows.append(_head_on(suite,false,true))
 rows.append(_stationary(suite,false))
 rows.append(_stationary(suite,true))
 rows.append(_backward(suite,false,false))
 rows.append(_backward(suite,true,false))
 rows.append(_backward(suite,true,true))
 rows.append(_backward(suite,true,false,true))
 rows.append(_convoy_cannot_back_into_tail(suite))
 rows.append(_convoy_continues_from_side(suite))
 rows.append(_double_corner_rejoin(suite))
 var ok: bool=true
 for row: Dictionary in rows: ok=ok and bool(row.ok)
 return {"ok":ok,"cases":rows}

func _tick(suite: RefCounted, sim: HospitalSimulation, ids: Array) -> String:
 var before: Dictionary={}
 for id: String in ids: before[id]=sim.space.body_rectangle(sim.world.facts.actors[id])
 suite._movement_tick(sim)
 for i: int in ids.size():
  var id: String=ids[i]
  var actor: Dictionary=sim.world.facts.actors[id]
  var after: Rect2=sim.space.body_rectangle(actor)
  if before[id].get_center().distance_to(after.get_center())>sim.space.walking_speed(actor)*WorldState.TICK_SECONDS+0.0001: return "Step exceeded real walking budget: "+id
  for j: int in range(i+1,ids.size()):
   var other: String=ids[j]
   var end: Rect2=sim.space.body_rectangle(sim.world.facts.actors[other])
   if after.intersects(end,false) or BodySweep.intersects(before[id],after,before[other],end): return "Body/swept overlap: "+id+"/"+other
 return sim.world.validate(suite.content)

func _head_on(suite: RefCounted, swap: bool, repeat_target: bool=false) -> Dictionary:
 var sim: HospitalSimulation=suite._fixture()
 sim.space.movement=CollisionOnlyMovement.new(sim.space)
 var start_a: Array=[34,88] if not swap else [40,80]
 var start_b: Array=[34,92] if not swap else [42,80]
 var goal_a: Array=[34,94] if not swap else start_b
 var goal_b: Array=[34,66] if not swap else start_a
 suite._add_actor(sim,"a","core:S49",start_a)
 suite._add_actor(sim,"b","core:S49",start_b)
 var requests: Array=[sim.space.request_move(sim.world,"a",1,goal_a),sim.space.request_move(sim.world,"b",1,goal_b)]
 var sequences: Dictionary={"a":sim.world.facts.moves.a.request_sequence,"b":sim.world.facts.moves.b.request_sequence}
 var errors: Array=[];var unilateral: bool=true;var order_kept: bool=true;var bypass_seen: bool=false;var resumed_before_partner_finished: bool=false
 var samples: Dictionary={};var first_detouring: String="";var steps: int=0
 for tick: int in 350:
  if repeat_target:
   if sim.world.facts.moves.has("a"): sim.space.request_move(sim.world,"a",1,goal_a)
   if sim.world.facts.moves.has("b"): sim.space.request_move(sim.world,"b",1,goal_b)
  var before: Dictionary={}
  for id: String in ["a","b"]: before[id]=sim.world.facts.actors[id].location.cell.duplicate()
  var error: String=_tick(suite,sim,["a","b"])
  if not error.is_empty(): errors.append(error);break
  steps=tick+1
  var count: int=0
  for id: String in ["a","b"]:
   var move: Dictionary=sim.world.facts.moves.get(id,{})
   if move.is_empty(): continue
   order_kept=order_kept and move.request_sequence==sequences[id] and not move.has("yield_partner") and not move.get("yielding",false)
   if move.has("local_move"):
    count+=1;bypass_seen=true
    if first_detouring.is_empty(): first_detouring=id
    var phase: String="return_target" if move.local_move.has("rejoin") else "local_target"
    if not samples.has(phase): samples[phase]=_restore_boundary(suite,sim,id,["a","b"])
    if phase=="return_target" and before[id]!=sim.world.facts.actors[id].location.cell and sim.world.facts.moves.has("b" if id=="a" else "a"): resumed_before_partner_finished=true
  unilateral=unilateral and count<=1
  if sim.world.facts.moves.is_empty(): break
 var arrived: bool=sim.space.at(sim.world,"a",1,goal_a) and sim.space.at(sim.world,"b",1,goal_b) and sim.world.facts.moves.is_empty()
 var saves_ok: bool=not samples.is_empty()
 for result: Dictionary in samples.values(): saves_ok=saves_ok and result.ok
 var dispatches: int=int(sim.space.query_counts.get("route_dispatches",0))
 var result: Dictionary={"case":"same_goal_reissued_every_tick" if repeat_target else "exchange_current_goals" if swap else "equal_head_on_long_other_journey","ok":requests==["",""] and errors.is_empty() and unilateral and order_kept and bypass_seen and resumed_before_partner_finished and arrived and saves_ok and dispatches==2,"requests":requests,"errors":errors,"one_actor_detours":unilateral,"original_sequences_preserved":order_kept,"local_detour_observed":bypass_seen,"resumed_while_other_still_moving":resumed_before_partner_finished,"both_arrived":arrived,"ticks":steps,"global_route_dispatches":dispatches,"restored_phases":samples,"remaining":sim.world.facts.moves.duplicate(true)}
 sim.dispose();return result

func _stationary(suite: RefCounted, release: bool) -> Dictionary:
 var sim: HospitalSimulation=suite._fixture()
 suite._add_actor(sim,"walker","core:S49",[35,70])
 var request: String=sim.space.request_move(sim.world,"walker",1,[45,70])
 suite._movement_tick(sim)
 var sequence: int=int(sim.world.facts.moves.walker.request_sequence)
 suite._add_actor(sim,"blocker","core:S49",[40,70])
 var departed: bool=false;var rejoin: Array=[];var errors: Array=[];var original: bool=true;var release_sent: bool=false;var release_error: String="";var choices: Array=[];var samples: Dictionary={}
 for tick: int in 180:
  var error: String=_tick(suite,sim,["walker","blocker"])
  if not error.is_empty(): errors.append(error);break
  var move: Dictionary=sim.world.facts.moves.get("walker",{})
  var cell: Array=sim.world.facts.actors.walker.location.cell
  if not is_equal_approx(float(cell[1]),70.0): departed=true
  if departed and rejoin.is_empty() and is_equal_approx(float(cell[1]),70.0): rejoin=cell.duplicate()
  if not move.is_empty():
   original=original and move.target_cell==[45,70] and int(move.request_sequence)==sequence
   if move.has("local_move"):
    var phase: String="return_target" if move.local_move.has("rejoin") else "local_target"
    if not samples.has(phase): samples[phase]=_restore_boundary(suite,sim,"walker",["walker","blocker"])
    if release and not release_sent:
     release_error=sim.space.request_move(sim.world,"blocker",1,[40,67]);release_sent=true
    if phase=="return_target" and choices.is_empty(): choices=move.local_move.rejoin.cell.duplicate()
  if move.is_empty(): break
 var expected: Array=[40,70] if release else [41,70]
 var intended: Array=[40,70]
 var arrived: bool=not sim.world.facts.moves.has("walker") and sim.space.at(sim.world,"walker",1,[45,70])
 var saves_ok: bool=not samples.is_empty()
 for result: Dictionary in samples.values(): saves_ok=saves_ok and result.ok
 var dispatches: int=int(sim.space.query_counts.get("route_dispatches",0))
 var result: Dictionary={"case":"return_original_blocked_cell_when_freed" if release else "attempt_blocked_cell_before_successor","ok":request.is_empty() and errors.is_empty() and original and arrived and choices.size()==2 and rejoin.size()==2 and ConvoyTrail.point(choices).distance_to(ConvoyTrail.point(intended))<0.0001 and ConvoyTrail.point(rejoin).distance_to(ConvoyTrail.point(expected))<0.0001 and saves_ok and dispatches==(2 if release else 1) and release_error.is_empty(),"errors":errors,"original_goal_and_sequence":original,"rejoin_choice":choices,"expected_first_intention":intended,"actual_first_rejoin":rejoin,"expected_first_rejoin":expected,"arrived":arrived,"global_route_dispatches":dispatches,"release_error":release_error,"restored_phases":samples,"remaining":sim.world.facts.moves.duplicate(true)}
 sim.dispose();return result

func _backward(suite: RefCounted, no_history: bool, sealed: bool, crossing_release: bool=false) -> Dictionary:
 var sim: HospitalSimulation=suite._fixture()
 var start: Array=[39.4,70] if no_history else [35,70]
 suite._add_actor(sim,"walker","core:S49",start)
 var request: String=sim.space.request_move(sim.world,"walker",1,[45,70])
 suite._movement_tick(sim)
 # Declare blockers only after the original route exists. No tested movement
 # or completed retreat is fabricated by this input boundary.
 suite._add_actor(sim,"front","core:S49",[40.2 if no_history else 40.0,70])
 suite._add_actor(sim,"left","core:S49",[39.6 if no_history else 39.4,69.3])
 suite._add_actor(sim,"right","core:S49",[39.6 if no_history else 39.4,70.7])
 var ids: Array=["walker","front","left","right"]
 if sealed:
  suite._add_actor(sim,"rear","core:S49",[39.0,70]);ids.append("rear")
 var errors: Array=[];var back_seen: bool=false;var actual_back: bool=false;var released: bool=false;var before_back: float=0;var restored: Dictionary={};var initial: Array=sim.world.facts.actors.walker.location.cell.duplicate()
 for tick: int in 220:
  var before: Array=sim.world.facts.actors.walker.location.cell.duplicate()
  var error: String=_tick(suite,sim,ids)
  if not error.is_empty(): errors.append(error);break
  var move: Dictionary=sim.world.facts.moves.get("walker",{})
  if move.has("local_move") and float(move.local_move.target.cell[0])<float(before[0])-0.001:
   back_seen=true
   if before_back==0: before_back=float(before[0])
   if restored.is_empty(): restored=_restore_boundary(suite,sim,"walker",ids)
  actual_back=actual_back or float(sim.world.facts.actors.walker.location.cell[0])<float(before[0])-0.001
  if actual_back and not released:
   sim.space.request_move(sim.world,"left",1,[36,68] if crossing_release else [40,67])
   sim.space.request_move(sim.world,"right",1,[36,73] if crossing_release else [40,74])
   released=true
  if sealed and tick==30: break
  if move.is_empty(): break
 var arrived: bool=not sim.world.facts.moves.has("walker") and sim.space.at(sim.world,"walker",1,[45,70])
 var unchanged: bool=sim.world.facts.actors.walker.location.cell==initial
 var ok: bool=request.is_empty() and errors.is_empty() and (unchanged and not actual_back if sealed else back_seen and actual_back and arrived and restored.get("ok",false))
 var result: Dictionary={"case":"second_mover_crosses_existing_detour" if crossing_release else "three_sides_sealed_waits_safely" if sealed else "fresh_start_without_history_checks_back" if no_history else "both_sides_blocked_retreats_before_bypass","ok":ok,"errors":errors,"back_phase_seen":back_seen,"actual_backward_step":actual_back,"actual_arrival":arrived,"sealed_position_unchanged":unchanged,"restored_back_phase":restored,"remaining":sim.world.facts.moves.duplicate(true)}
 sim.dispose();return result

func _restore_boundary(suite: RefCounted, sim: HospitalSimulation, id: String, ids: Array) -> Dictionary:
 var input: Dictionary=sim.world.freeze()
 var encoder: HospitalJsonStream=HospitalJsonStream.new()
 var path: String="user://movement-detour-current.json"
 if not encoder.encode(path,input,func(_bytes:int)->bool:return true): return {"ok":false,"error":encoder.error}
 var decoder: HospitalJsonStream=HospitalJsonStream.new()
 var decoded: Dictionary=decoder.decode(path,encoder.bytes,encoder.digest,func(_bytes:int)->bool:return true)
 if not decoded.ok: return {"ok":false,"error":decoder.error}
 var restored: WorldState=WorldState.new(decoded.value)
 var validation: String=restored.validate(suite.content)
 var exact: bool=restored.freeze()==input
 var a: HospitalSimulation=HospitalSimulation.new(WorldState.new(input.duplicate(true)),suite.content)
 var b: HospitalSimulation=HospitalSimulation.new(restored,suite.content)
 var first: String=_tick(suite,a,ids)
 var second: String=_tick(suite,b,ids)
 var continued: bool=first.is_empty() and second.is_empty() and a.world.freeze()==b.world.freeze()
 a.dispose();b.dispose()
 if input.moves[id].has("local_move"):
  var corrupt:Dictionary=_local_corrupt_states(input,id,suite)
  return {"ok":validation.is_empty() and exact and continued and corrupt.ok,"stream_exact":exact,"validation":validation,"same_safe_next_real_tick":continued,"next_errors":[first,second],"corrupt_states":corrupt}
 var rejected: Array=[];var accepted_bad: Array=[]
 var probes: Array=["bad_phase","diagonal","nonfinite_direction","fractional_back_cursor","long_prefix","foreign_prefix","false_completed_prefix","pending_route","back_other_floor","wrong_ride_start","missing_connector"]
 for probe: String in probes:
  var snapshot: Dictionary=input.duplicate(true)
  var move: Dictionary=snapshot.moves[id]
  var state: Dictionary=move.detour
  match probe:
   "bad_phase": state.phase="winner"
   "diagonal": state.direction=[1,1]
   "nonfinite_direction": state.direction=[NAN,0]
   "fractional_back_cursor": state.back_cursor=-0.5
   "long_prefix": move.path=[{"kind":"floor","floor_id":1,"cell":[40,70]},{"kind":"floor","floor_id":1,"cell":[41,70]}]
   "foreign_prefix": move.path=[{"kind":"floor","floor_id":999,"cell":[40,70]}]
   "false_completed_prefix":
    state.phase="aside";move.cursor=1;move.path=[{"kind":"floor","floor_id":1,"cell":[60,70]}]
   "pending_route": move.route_pending=true
   "back_other_floor": state.backtrack=[{"kind":"floor","floor_id":999,"cell":[40,70]}];state.back_cursor=0
   "wrong_ride_start": state.ride={"kind":"connector","connector_id":"missing","from":2,"to":3}
   "missing_connector": state.ride={"kind":"connector","connector_id":"missing","from":1,"to":2}
  var world: WorldState=WorldState.new(snapshot)
  var error: String=world.validate(suite.content)
  if error.is_empty(): accepted_bad.append(probe)
  else: rejected.append(probe)
 return {"ok":validation.is_empty() and exact and continued and accepted_bad.is_empty(),"phase":input.moves[id].detour.phase,"stream_exact":exact,"validation":validation,"same_safe_next_real_tick":continued,"next_errors":[first,second],"rejected_corrupt_states":rejected,"accepted_bad_states":accepted_bad}

func _convoy_cannot_back_into_tail(suite: RefCounted) -> Dictionary:
 var sim: HospitalSimulation=suite._fixture()
 suite._add_actor(sim,"head","core:S49",[44,82])
 suite._add_actor(sim,"tail","core:S49",[42,82])
 var request: String=sim.space.request_group_move(sim.world,"head",["head","tail"],1,[48,82])
 suite._movement_tick(sim)
 suite._add_actor(sim,"front","core:S49",[45.1,82])
 suite._add_actor(sim,"left","core:S49",[44.2,81])
 suite._add_actor(sim,"right","core:S49",[44.2,83])
 var original: Dictionary=sim.world.facts.moves.head.convoy.duplicate(true)
 var sequence: int=int(sim.world.facts.moves.head.request_sequence)
 var frozen: Dictionary=sim.world.freeze()
 var back_target: Array=[float(sim.world.facts.actors.head.location.cell[0])-2.0,82.0]
 var rejects_tail: bool=not sim.space.movement._detour_path_clear(sim.world,sim.world.facts.actors.head,sim.world.facts.moves.head,[{"kind":"floor","floor_id":1,"cell":back_target}])
 var query_readonly: bool=frozen==sim.world.freeze()
 var poses: Dictionary={"head":sim.world.facts.actors.head.location.duplicate(true),"tail":sim.world.facts.actors.tail.location.duplicate(true)}
 var safe: bool=true;var leader_only: bool=true;var errors: Array=[]
 for tick: int in 35:
  var count: int=int(sim.space.query_counts.get("convoy_leader_checks",0))
  var error: String=_tick(suite,sim,["head","tail","front","left","right"])
  if not error.is_empty(): errors.append(error);safe=false;break
  leader_only=leader_only and int(sim.space.query_counts.get("convoy_leader_checks",0))-count<=1
 var unchanged: bool=sim.world.facts.moves.has("head") and sim.world.facts.moves.head.convoy==original and sim.world.facts.actors.head.location==poses.head and sim.world.facts.actors.tail.location==poses.tail
 var pending: Dictionary=sim.world.facts.moves.get("head",{})
 var same_journey: bool=sim.space.at(sim.world,"head",1,[48,82]) if pending.is_empty() else pending.request_sequence==sequence and pending.target_cell==[48,82]
 var dispatches: int=int(sim.space.query_counts.get("route_dispatches",0))
 var result: Dictionary={"case":"convoy_back_cannot_enter_own_tail","ok":request.is_empty() and safe and rejects_tail and query_readonly and leader_only and same_journey,"errors":errors,"blocked_group_positions_and_trail_unchanged":unchanged,"rejects_direct_reverse_into_own_tail":rejects_tail,"reverse_proof_readonly":query_readonly,"one_leader_check_per_tick":leader_only,"keeps_original_journey":same_journey,"route_dispatches":dispatches}
 sim.dispose();return result

func _convoy_continues_from_side(suite: RefCounted) -> Dictionary:
 var sim: HospitalSimulation=suite._fixture()
 var target: Array=[53,82]
 suite._add_actor(sim,"head","core:S49",[44,82])
 suite._add_actor(sim,"tail","core:S49",[42,82])
 var request: String=sim.space.request_group_move(sim.world,"head",["head","tail"],1,target)
 suite._movement_tick(sim)
 var sequence: int=int(sim.world.facts.moves.head.request_sequence)
 suite._add_actor(sim,"front","core:S49",[45.1,82])
 var restored: Dictionary={}
 var resumed: bool=false
 var same_journey: bool=true
 var error: String=""
 for tick: int in 180:
  error=_tick(suite,sim,["head","tail","front"])
  var move: Dictionary=sim.world.facts.moves.get("head",{})
  if not error.is_empty() or move.is_empty(): break
  same_journey=same_journey and move.request_sequence==sequence and move.target_cell==target
  if restored.is_empty() and move.get("detour",{}).get("phase","")=="aside":
   restored=_restore_boundary(suite,sim,"head",["head","tail","front"])
  if move.get("route_pending",false):
   resumed=resumed or (not move.has("detour") and absf(float(sim.world.facts.actors.head.location.cell[1])-82.0)>0.01)
 var arrived: bool=sim.space.at(sim.world,"head",1,target) and not sim.world.facts.moves.has("head")
 var result: Dictionary={"case":"convoy_continues_from_actual_side_step","ok":request.is_empty() and error.is_empty() and restored.get("ok",false) and resumed and same_journey and arrived,"error":error,"restored":restored,"resumed_at_side":resumed,"same_journey":same_journey,"arrived":arrived,"remaining":sim.world.facts.moves.get("head",{}).duplicate(true)}
 sim.dispose();return result

# A legal room entrance is around both an idle body and public furniture.
# Reaching its nearest original route cell needs bends on both axes; no
# global route request or displacement of the stationary actor is allowed.
func _double_corner_rejoin(suite: RefCounted) -> Dictionary:
 var sim: HospitalSimulation=suite._fixture()
 var observer:=FirstContactMovement.new(sim.space)
 sim.space.movement=observer
 HospitalFactory._add_room(sim.world,{"id":"corner_room","type":"core:treatment","anchor":[42,84],"size":[6,6],"door":{"definition_id":"core:DR04","offset":2}},suite.content)
 HospitalFactory._add_facility(sim.world,{"id":"corner_workstation","definition_id":"core:FUR05","anchor":[43,92],"size":[2,1],"room_id":null},suite.content)
 HospitalFactory._add_facility(sim.world,{"id":"corner_chair","definition_id":"core:FUR09","anchor":[41,92],"size":[1,1],"room_id":null},suite.content)
 HospitalFactory._add_facility(sim.world,{"id":"corner_machine","definition_id":"core:M09","anchor":[45,85],"size":[2,2],"room_id":"corner_room"},suite.content)
 sim.world.touch()
 suite._add_actor(sim,"walker","core:S49",[40,91])
 var request: String=sim.space.request_move(sim.world,"walker",1,[47,86])
 suite._movement_tick(sim)
 var original: Array=sim.world.facts.moves.get("walker",{}).get("path",[]).duplicate(true)
 var sequence: int=int(sim.world.facts.moves.get("walker",{}).get("request_sequence",-1))
 suite._add_actor(sim,"blocker","core:S49",[44,91])
 suite._add_actor(sim,"patient","core:S49",[45,87])
 var errors: Array=[];var choice: Array=[];var exact: bool=true;var restored: Dictionary={};var trace: Array=[]
 for tick: int in 300:
  var error: String=_tick(suite,sim,["walker","blocker","patient"])
  if not error.is_empty(): errors.append(error);break
  var movement: Dictionary=sim.world.facts.moves.get("walker",{})
  exact=exact and sim.space.at(sim.world,"blocker",1,[44,91]) and not sim.world.facts.moves.has("blocker")
  if not movement.is_empty():
   exact=exact and int(movement.request_sequence)>=sequence and movement.target_cell==[47,86] and int(movement.target_floor)==1
   if movement.has("local_move") and movement.local_move.has("rejoin") and choice.is_empty():
    choice=movement.local_move.rejoin.cell.duplicate()
    restored=_restore_boundary(suite,sim,"walker",["walker","blocker","patient"])
  if tick%25==0 or movement.is_empty(): trace.append({"tick":tick,"position":sim.world.facts.actors.walker.location.cell.duplicate(),"local_move":movement.get("local_move",{}).duplicate(true)})
  if movement.is_empty(): break
 var arrived: bool=sim.space.at(sim.world,"walker",1,[47,86]) and not sim.world.facts.moves.has("walker")
 # The built wall/door geometry owns the issued path. Check its first real
 # blocked stop, rather than a coordinate from the removed room definition.
 var first_intention: bool=choice.size()==2 and observer.original_stop.size()==2 and ConvoyTrail.point(choice).distance_to(ConvoyTrail.point(observer.original_stop))<0.0001
 var dispatches: int=int(sim.space.query_counts.get("route_dispatches",0))
 var result: Dictionary={"case":"intended_return_around_furniture_and_entrance","ok":request.is_empty() and errors.is_empty() and exact and first_intention and arrived and restored.get("ok",false) and dispatches>=1 and dispatches<=2,"request":request,"errors":errors,"original_goal_and_stationary_blocker_preserved":exact,"first_intended_rejoin":choice,"actual_first_blocked_stop":observer.original_stop,"arrived":arrived,"global_route_dispatches":dispatches,"restore":restored,"trace":trace,"original_path":original,"remaining":sim.world.facts.moves.duplicate(true)}
 sim.dispose();return result

# Ownership, finite same-floor motion, cursor integrity and original-route
# membership replace obsolete phase/prefix shape checks. No safety class is
# discarded merely because the single-person representation changed.
func _local_corrupt_states(input:Dictionary,id:String,suite:RefCounted)->Dictionary:
 var rejected:Array=[];var accepted:Array=[]
 var probes:Array=["unknown_phase","empty_original","diagonal","nonfinite_origin","fractional_cursor","fractional_resume","huge_resume","foreign_target","false_completed_route","pending_route","retreat_other_floor","bad_original_segment","missing_connector","old_yielding","old_yielding_false","old_partner","wrong_rejoin_endpoint","changed_suffix","invalid_retreat_flag","solo_with_convoy_detour"]
 for probe:String in probes:
  var snapshot:Dictionary=input.duplicate(true)
  var move:Dictionary=snapshot.moves[id];var local:Dictionary=move.local_move
  var position:Array=snapshot.actors[id].location.cell
  match probe:
   "solo_with_convoy_detour":
    var target:Dictionary=local.target.duplicate(true)
    move.erase("local_move")
    move.path=[target];move.cursor=0
    move.detour={"phase":"aside","ride":{},"direction":[1,0],"backtrack":[],"back_cursor":-1}
   "unknown_phase":local.phase="winner"
   "empty_original":move.path=[];move.cursor=0
   "diagonal":local.target.cell=[float(position[0])+1,float(position[1])+1]
   "nonfinite_origin":local.origin=[NAN,0]
   "fractional_cursor":move.cursor=0.5
   "fractional_resume":local.rejoin={"index":0.5,"cell":position.duplicate()}
   "huge_resume":local.rejoin={"index":move.path.size(),"cell":position.duplicate()}
   "foreign_target":local.target.floor_id=999
   "false_completed_route":move.cursor=move.path.size()
   "pending_route":move.route_pending=true
   "retreat_other_floor":local.retreat=true;local.erase("rejoin");local.target.floor_id=999
   "bad_original_segment":move.path[int(move.cursor)]=false
   "missing_connector":move.path[int(move.cursor)]={"kind":"connector","connector_id":"missing","from":1,"to":2}
   "old_yielding":move.yielding=true
   "old_yielding_false": move.yielding=false
   "old_partner":move.yield_partner=id
   "wrong_rejoin_endpoint":local.erase("retreat");local.rejoin={"index":int(move.cursor),"cell":[999,999]}
   "changed_suffix":local.erase("retreat");local.rejoin={"index":int(move.cursor),"cell":[999,999]};move.path[int(move.cursor)]={"kind":"floor","floor_id":1,"cell":[998,998]}
   "invalid_retreat_flag":local.retreat="back"
  var error:String=WorldState.new(snapshot).validate(suite.content)
  if error.is_empty():accepted.append(probe)
  else:rejected.append(probe)
 return {"ok":accepted.is_empty(),"rejected":rejected,"accepted_bad_states":accepted}
