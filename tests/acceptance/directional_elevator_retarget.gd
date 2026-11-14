extends SceneTree
# A real boarding invitation survives a local replan and is withdrawn by an
# actual destination change.
const Cases=preload("res://tests/acceptance/space.gd")
var suite=Cases.new()
func _initialize()->void:call_deferred("run")

func _replan_while_invited(facts: Dictionary) -> Dictionary:
 var sim := HospitalSimulation.new(WorldState.new(facts.duplicate(true)),suite.content)
 var movement: Dictionary = sim.world.facts.moves.rider
 var call: Dictionary = movement.lift_boarding_call.duplicate(true)
 var sequence: int = movement.request_sequence
 # Start at the real invitation boundary. Only the replan is called directly.
 sim.space.movement._replan_goal(sim.world,movement,true)
 var waypoint: Dictionary = movement.get("route_waypoint",{})
 var kept_invitation: bool = waypoint.get("cell",[])==call.entry_cell and waypoint.get("floor_id",0)==call.floor_id and movement.lift_boarding_call==call and movement.request_sequence==sequence
 var at_entry: bool = false
 var boarded: bool = false
 var arrived: bool = false
 var validation: String = sim.world.validate(suite.content)
 for step: int in 800:
  if not validation.is_empty(): break
  suite._movement_tick(sim)
  var rider: Dictionary = sim.world.facts.actors.rider
  at_entry = at_entry or sim.space.at(sim.world,"rider",int(call.floor_id),call.entry_cell)
  boarded = boarded or rider.location.kind=="transit"
  arrived = sim.space.at(sim.world,"rider",2,[48,82]) and not sim.world.facts.moves.has("rider")
  validation = sim.world.validate(suite.content)
  if arrived: break
 var evidence: Dictionary = {"ok":kept_invitation and at_entry and boarded and arrived and validation.is_empty(),"kept_invitation_and_order":kept_invitation,"walked_to_issued_entrance":at_entry,"boarded":boarded,"arrived_original_destination":arrived,"validation":validation}
 sim.dispose()
 return evidence

func run()->void:
 suite.content=HospitalContent.new();var args:=OS.get_cmdline_user_args();var stem:String=args[0] if not args.is_empty() else ""
 var s:HospitalSimulation=suite._fixture();suite._history_height(s,3)
 var built:CommandResult=suite._command(s,"connector_build",{"definition_id":"core:VC03","floor_id":1,"cell":[36,69]})
 var cid:String=suite._connection(s);var extensions:Array=[]
 for floor:int in [2,3]:extensions.append(suite._command(s,"connector_extend",{"connection_id":cid,"floor_id":floor}).to_record())
 suite._add_actor(s,"rider","core:S49",[44,82],1)
 var request:String=s.space.request_move(s.world,"rider",2,[48,82]);var c:Dictionary=s.world.facts.connectors[cid]
 var captured:bool=false;var errors:Array=[];var trace:Array=[]
 for i:int in 600:
  suite._movement_tick(s)
  var validation:String=s.world.validate(suite.content)
  if not validation.is_empty():errors.append(validation);break
  var m:Dictionary=s.world.facts.moves.get("rider",{})
  if c.has("door_approach") and m.has("lift_boarding_call") and s.world.facts.actors.rider.location.kind=="floor":captured=true;break
 var before:Dictionary=s.world.freeze();var before_tick:int=s.world.sim_tick
 var changed:String="not captured"
 if captured:changed=s.space.request_move(s.world,"rider",3,[48,82])
 if captured and (c.has("door_approach") or s.world.facts.moves.rider.has("lift_boarding_call")): errors.append("Retarget retained the old walk to the door")
 var after_request:Dictionary=s.world.freeze();var complete:bool=false;var boarded:bool=false;var steps:int=0
 for i:int in 2400:
  if not captured or not errors.is_empty():break
  suite._movement_tick(s);steps=i+1
  var v:String=s.world.validate(suite.content)
  if not v.is_empty():errors.append(v);break
  var m:Dictionary=s.world.facts.moves.get("rider",{});var a:Dictionary=s.world.facts.actors.rider
  boarded=boarded or a.location.kind=="transit"
  if i%20==0:trace.append({"tick":s.world.sim_tick,"actor":a.duplicate(true),"move":m.duplicate(true),"connector":c.duplicate(true)})
  complete=s.space.at(s.world,"rider",3,[48,82]) and not s.world.facts.moves.has("rider")
  if complete:break
 var replan: Dictionary = _replan_while_invited(before) if captured else {"ok":false}
 var report:Dictionary={"ok":built.accepted and extensions.all(func(e:Dictionary)->bool:return e.accepted) and request.is_empty() and captured and changed.is_empty() and boarded and complete and replan.ok and errors.is_empty(),"source":"Actual boarding invitation and independent retarget and local replan branches","replan":replan,"build":built.to_record(),"extend":extensions,"initial_request":request,"captured_floor_call":captured,"capture_tick":before_tick,"retarget_reason":changed,"steps":steps,"actual_boarding_after_retarget":boarded,"arrived_new_floor":complete,"errors":errors,"final_move":s.world.facts.moves.get("rider",{}).duplicate(true),"final_actor":s.world.facts.actors.rider.duplicate(true),"final_connector":c.duplicate(true)}
 if not stem.is_empty():
  FileAccess.open(stem+"-input.bin",FileAccess.WRITE).store_var(before,true)
  FileAccess.open(stem+"-after-request.bin",FileAccess.WRITE).store_var(after_request,true)
  FileAccess.open(stem+"-final.bin",FileAccess.WRITE).store_var(s.world.freeze(),true)
  FileAccess.open(stem+"-trace.json",FileAccess.WRITE).store_string(JSON.stringify(trace,"\t"))
  FileAccess.open(stem+".json",FileAccess.WRITE).store_string(JSON.stringify(report,"\t"))
 print(JSON.stringify(report));s.dispose();quit(0 if report.ok else 1)
