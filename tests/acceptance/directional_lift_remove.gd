extends "res://tests/acceptance/directional_elevator_contract.gd"
func run()->void:
 var args:=OS.get_cmdline_user_args();var boundary:String=args[1] if args.size()>1 else "loaded"
 suite.content=HospitalContent.new();var s:=fixture();var id:String=suite._connection(s);var c:Dictionary=s.world.facts.connectors[id]
 suite._add_actor(s,"person","core:S49",[42,80],1)
 var reason:String=s.space.request_move(s.world,"person",2,[45,82]);var found:bool=false
 for i:int in 600:
  suite._movement_tick(s)
  var has_queue:bool=c.get("landing_queues",{}).values().any(func(line:Array)->bool:return not line.is_empty())
  if c.phase!="idle":continue
  if boundary=="walking":found=c.has("door_approach") and not has_queue and c.riders.is_empty()
  elif boundary=="queued":found=has_queue and c.riders.is_empty()
  else:found=not c.riders.is_empty()
  if found:break
 var before:Dictionary=s.world.freeze()
 if not args.is_empty():FileAccess.open(args[0]+".input.bin",FileAccess.WRITE).store_var(before,true)
 var labels:Dictionary={"walking":"walking_to_door","queued":"arrived_queue_idle","loaded":"loaded_idle"}
 var result:Dictionary={"ok":false,"actual_boundary":found,"boundary_kind":labels[boundary],"request_reason":reason}
 if found:
  var r:CommandResult=suite._command(s,"connector_remove",{"connection_id":id})
  result.command=r.to_record();result.rejected=not r.accepted
  result.original_connector_preserved=s.world.facts.connectors==before.connectors
  result.original_people_preserved=s.world.facts.actors==before.actors and s.world.facts.moves==before.moves
  result.ledger_preserved=s.world.facts.ledger==before.ledger
  result.validation=s.world.validate(suite.content)
  result.ok=result.rejected and result.original_connector_preserved and result.original_people_preserved and result.ledger_preserved and result.validation.is_empty()
 if not args.is_empty():
  FileAccess.open(args[0]+".final.bin",FileAccess.WRITE).store_var(s.world.freeze(),true)
  FileAccess.open(args[0],FileAccess.WRITE).store_string(JSON.stringify(result,"\t"))
 s.dispose();print(JSON.stringify(result));quit(0 if result.ok else 1)
