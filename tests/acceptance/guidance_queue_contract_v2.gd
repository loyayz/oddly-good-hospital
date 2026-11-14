extends "res://tests/acceptance/floor_guidance.gd"

class Probe extends HospitalVisitQueues:
 var watched:String=""
 var calls:Array=[]
 func _queue_point(world:WorldState,actor_id:String,desk_id:String)->Dictionary:
  var p:Dictionary=super._queue_point(world,actor_id,desk_id)
  if actor_id==watched:calls.append({"tick":world.sim_tick,"at":world.facts.actors[actor_id].location.cell.duplicate(),"target":p.get("cell",[]).duplicate(),"moving":world.facts.moves.has(actor_id)})
  return p
 func _walk_to_queue(actor_id:String,floor_id:int,cell:Array,world:WorldState,visit:Dictionary,current:Dictionary)->void:
  super._walk_to_queue(actor_id,floor_id,cell,world,visit,current)
  if actor_id==watched and not calls.is_empty() and calls.back().tick==world.sim_tick and calls.back().target==cell:
   calls.back().issued=world.facts.moves.get(actor_id,{}).get("target_cell",[])==cell

func run_rules(database:HospitalContent)->Dictionary:
 _content=database
 var cases:Array=[_changing_tail(),_changing_tail(true),_leave_rejoin(),_nurse_pause()]
 return {"ok":cases.all(func(c:Dictionary)->bool:return c.ok),"cases":cases}

func _changing_tail(long_service:bool=false)->Dictionary:
 var old_registry:ContentRegistry=_content.registry
 if long_service:
  var fixture_data:Dictionary=_content.registry._data.duplicate(true)
  fixture_data.rules.guidance.nurse_seconds=11.0
  _content.registry=ContentRegistry.new(fixture_data)
 var x:Dictionary=_base(true)
 x.g=Probe.new(_content,x.space);x.g.clinic=x.c;x.g.waiting=x.l;x.c.floor_guidance=x.g;x.l.floor_guidance=x.g
 var near:Dictionary=_visit(x,"near",[48,85])
 if long_service:
  for tick:int in 500:
   _step(x)
   if x.g.state(x.world,near.id).get("phase","")=="working":break
 var far:Dictionary=_visit(x,"far",[35,94])
 x.g.watched=far.actor_id
 var joins:int=0;var leaves:int=0;var stable:bool=true;var checks:int=0;var prior:Array=x.g._desk_queue(x.world,"guide").duplicate()
 for tick:int in 700:
  var state:Dictionary=x.g.state(x.world,far.id)
  var before:Dictionary=x.world.facts.moves.get(far.actor_id,{}).duplicate(true)
  var underway:bool=not before.is_empty() and state.get("phase","")=="seek" and before.get("floor_guidance_key","")==state.get("request_key","")
  var calls:int=x.g.calls.size()
  if underway:
   x.g.advance_waiting(x.world,far,x.world.facts.tickets[far.ticket_id]);checks+=1
   stable=stable and x.g.calls.size()==calls and x.world.facts.moves.get(far.actor_id,{}).get("target_cell",[])==before.target_cell and not state.has("queue_seq")
  _step(x)
  var queue:Array=x.g._desk_queue(x.world,"guide").duplicate()
  if underway:
   if near.id in queue and not near.id in prior:joins+=1
   if near.id in prior and not near.id in queue:leaves+=1
  prior=queue
  if not x.g.state(x.world,far.id).get("receipts",[]).is_empty():break
 var checks_out:Dictionary={"other_patient_really_joined_during_trip":joins>0 or long_service,"other_patient_really_left_during_trip":leaves>0,"no_lookup_retarget_or_preclaim_during_trip":checks>0 and stable,"far_completed_service":not x.g.state(x.world,far.id).get("receipts",[]).is_empty(),"valid":x.world.validate(_content).is_empty()}
 # Every later lookup must occur at the preceding recorded endpoint; no fake tail mutation.
 var arrived_before_lookup:bool=true
 for i:int in range(1,x.g.calls.size()):
  var a:Dictionary=x.g.calls[i-1];var b:Dictionary=x.g.calls[i]
  arrived_before_lookup=arrived_before_lookup and not b.moving and (not a.get("issued",false) or ConvoyTrail.point(b.at).distance_to(ConvoyTrail.point(a.target))<0.01)
 checks_out.arrival_precedes_next_tail_lookup=arrived_before_lookup
 checks_out.first_lookup_only_after_approach=not x.g.calls.is_empty() and not x.g.calls.front().moving and x.g.calls.front().at!=[35,94]
 if long_service:
  var changed_after_arrival:bool=false
  for i:int in range(1,x.g.calls.size()):
   if x.g.calls[i-1].target!=x.g.calls[i].target:changed_after_arrival=true
  checks_out.different_tail_still_present_at_arrival=changed_after_arrival
 var out:Dictionary={"case":"real-long-service-tail" if long_service else "real-changing-tail","ok":checks_out.values().all(func(v:Variant)->bool:return v==true),"checks":checks_out,"joins":joins,"leaves":leaves,"observed_steps":checks,"lookups":x.g.calls.duplicate(true),"first_service":x.g.state(x.world,near.id).get("receipts",[]).duplicate(true)}
 _dispose(x);_content.registry=old_registry;return out

func _leave_rejoin()->Dictionary:
 var x:Dictionary=_base(true)
 var v:Dictionary=_visit(x,"leave",[50,85])
 var admitted:Dictionary=_admit_then_pause(x,v)
 # External activity takes movement ownership after natural admission.
 x.g._cancel_own_move(x.world,v.actor_id,x.g.state(x.world,v.id))
 x.world.facts.staff.guide_nurse.on_shift=false
 var s:Dictionary=x.g.state(x.world,v.id)
 var number:int=int(s.get("queue_seq",-1))
 var reason:String=x.space.request_move(x.world,v.actor_id,1,[53,89])
 var removed:bool=false
 for tick:int in 400:
  x.space.advance(x.world);x.g.dispatch(x.world);x.world.facts.sim_tick+=1
  if not s.has("queue_seq"):removed=true
  if not x.world.facts.moves.has(v.actor_id):break
 var reached:bool=x.space.at(x.world,v.actor_id,1,[53,89])
 var staffed:bool=_restaff_only(x)
 var new_number:int=-1
 for tick:int in 700:
  _step(x)
  if s.has("queue_seq"):new_number=int(s.queue_seq);break
 var out:Dictionary={"case":"real-departure-rejoin","ok":admitted.ok and reason.is_empty() and removed and reached and staffed and new_number>number,"admitted":admitted.ok,"admission_detail":admitted,"external_move_error":reason,"physically_left_and_reached":reached,"old_number_removed":removed,"old_number":number,"new_number":new_number}
 _dispose(x);return out

func _nurse_pause()->Dictionary:
 var x:Dictionary=_base(true)
 var v:Dictionary=_visit(x,"nurse_pause_v2",[50,85])
 var admitted:bool=_admit_then_pause(x,v).ok
 var row:Dictionary=x.g.state(x.world,v.id)
 var number:int=int(row.get("queue_seq",-1))
 x.world.facts.staff.guide_nurse.on_shift=false
 var preserved:bool=admitted
 for tick:int in 150:
  _step(x)
  preserved=preserved and int(row.get("queue_seq",-2))==number and row.get("receipts",[]).is_empty()
 var paused:bool=not x.g._desk_usable(x.world,"guide")
 x.world.facts.staff.guide_nurse.on_shift=true
 var completed:bool=false
 var trace:Array=[]
 for tick:int in 700:
  _step(x)
  if tick>=680:
   var nm:Dictionary=x.world.facts.moves.get("guide_nurse",{})
   trace.append({"tick":x.world.sim_tick,"nurse_cell":x.world.facts.actors.guide_nurse.location.cell.duplicate(),"patient_cell":x.world.facts.actors[v.actor_id].location.cell.duplicate(),"target":nm.get("target_cell",[]).duplicate(),"sequence":nm.get("request_sequence",-1),"local":nm.get("local_move",{}).duplicate(true)})
  if not row.get("receipts",[]).is_empty():completed=true;break
 var out:Dictionary={"case":"natural-admission-nurse-pause","ok":admitted and preserved and paused and completed,"admitted":admitted,"number":number,"preserved_through_pause":preserved,"actually_unstaffed":paused,"last_twenty_steps":trace,"resumed_completed":completed,"validation":x.world.validate(_content),"state":row.duplicate(true),"nurse":x.world.facts.staff.guide_nurse.duplicate(true),"moves":x.world.facts.moves.duplicate(true)}
 _dispose(x);return out
