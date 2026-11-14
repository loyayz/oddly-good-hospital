extends SceneTree
var suite = preload("res://tests/acceptance/space.gd").new()
func _initialize() -> void: call_deferred("_run")
func _run() -> void:
 suite.content = HospitalContent.new()
 var rows: Array = []
 for size: int in [1,2,3,8]: rows.append(_journey(size))
 rows.append(_journey(3,[42,80]))
 rows.append(_journey(3,[58,86],true))
 rows.append(_journey(2,[58.25,86.5]))
 rows.append(_journey(2,[52,80]))
 rows.append(_door())
 rows.append(_atomic_block())
 rows.append(_trail_geometry())
 rows.append(_one_cell_proof())
 rows.append(_retarget_atomic())
 rows.append(_fractional_cross_floor())
 var ok: bool = true
 for row: Dictionary in rows:
  ok = ok and bool(row.ok)
  print(JSON.stringify(row))
 var out: Dictionary = {"ok":ok,"rows":rows}
 var args: PackedStringArray = OS.get_cmdline_user_args()
 if not args.is_empty(): FileAccess.open(args[0],FileAccess.WRITE).store_string(JSON.stringify(out,"  "))
 quit(0 if ok else 1)
func _group(size: int, mixed: bool = false) -> HospitalSimulation:
 var sim: HospitalSimulation = suite._fixture()
 var members: Array = []
 for i: int in size:
  var id: String = "queue_"+str(i)
  members.append(id)
  suite._add_actor(sim,id,"core:S02" if mixed and i==1 else "core:S49",[54-2*i,80])
 var form: Dictionary = ConvoyTrail.formation(sim.space,sim.world,members[0],members,Vector2.RIGHT)
 for id: String in members:
  sim.world.facts.actors[id].location.cell = form.targets[id]
  sim.space.sync_actor(sim.world,id)
 return sim
func _journey(size: int, target: Array = [58,86], mixed: bool = false) -> Dictionary:
 var sim: HospitalSimulation = _group(size,mixed)
 var world: WorldState = sim.world
 var members: Array = []
 for i: int in size: members.append("queue_"+str(i))
 var reason: String = sim.space.request_group_move(world,members[0],members,1,target)
 var errors: Array = []
 var steps: int = 0
 var proposals: int = 0
 var restored: bool = false
 for i: int in 600:
  if not reason.is_empty(): break
  var before: int = int(sim.space.query_counts.get("convoy_leader_checks",0))
  suite._movement_tick(sim)
  proposals += int(sim.space.query_counts.get("convoy_leader_checks",0))-before
  if int(sim.space.query_counts.get("convoy_leader_checks",0))-before>1: errors.append("More than one leader permission per frame")
  steps += 1
  var validation: String = world.validate(suite.content)
  if not validation.is_empty(): errors.append(validation)
  for a: int in size:
   for b: int in range(a+1,size):
    if sim.space.body_rectangle(world.facts.actors[members[a]]).intersects(sim.space.body_rectangle(world.facts.actors[members[b]]),false): errors.append("Group bodies overlap")
  if not restored and i==10 and world.facts.moves.has(members[0]):
   var copy: WorldState = WorldState.new(world.freeze())
   var save_reason: String = copy.validate(suite.content)
   if not save_reason.is_empty(): errors.append("Restore: "+save_reason)
   restored = save_reason.is_empty()
  if not errors.is_empty() or not world.facts.moves.has(members[0]): break
 var arrived: bool = sim.space.at(world,members[0],1,target) and not world.facts.moves.has(members[0])
 var result: Dictionary = {"case":"queue_"+str(size)+("_behind_goal" if target==[42,80] else "_mixed_bodies" if mixed else "_fractional_goal" if target==[58.25,86.5] else "_current_tail_goal" if target==[52,80] else ""),"ok":reason.is_empty() and errors.is_empty() and arrived and proposals>0,"request":reason,"steps":steps,"leader_proposals":proposals,"arrived":arrived,"errors":errors,"restored":restored,"movement":world.facts.moves.get(members[0],{}) if not arrived else {}}
 sim.dispose()
 return result
func _atomic_block() -> Dictionary:
 var sim: HospitalSimulation = _group(3)
 var world: WorldState = sim.world
 var members: Array = ["queue_0","queue_1","queue_2"]
 var reason: String = sim.space.request_group_move(world,"queue_0",members,1,[58,80])
 if not reason.is_empty(): sim.dispose();return {"case":"blocked_atomic","ok":false,"reason":reason}
 var movement: Dictionary = world.facts.moves.queue_0
 suite._add_actor(sim,"blocker","core:S49",[55,80])
 # Place the actual blocker face 0.05 cells beyond the stationary front,
 # inside the next real 0.2-cell sweep, without starting in overlap.
 var face: float = sim.space.body_rectangle(world.facts.actors.blocker).position.x
 world.facts.actors.blocker.location.cell[0] += 55.05-face
 sim.space.sync_actor(world,"blocker")
 var actors: Dictionary = world.facts.actors.duplicate(true)
 var trail: Dictionary = movement.convoy.duplicate(true)
 var reservations: Dictionary = world.facts.adaptations.duplicate(true)
 var motion: HospitalMovement.MotionResult = sim.space.movement._move_step(world,world.facts.actors.queue_0,movement,{"kind":"floor","floor_id":1,"cell":[55,80]})
 var rejected: bool = motion.blocked and motion.actual_motion==Vector2.ZERO
 var unchanged: bool = actors==world.facts.actors and trail==movement.convoy and reservations==world.facts.adaptations
 var history: Array[Rect2] = ConvoyTrail.regions(trail)
 var middle: Rect2 = history[0]
 var tail_protected: bool = not sim.space._dynamic_clear(world,"intruder",1,Rect2(middle.get_center(),Vector2.ONE*0.25),[])
 var result: Dictionary = {"case":"blocked_atomic","ok":rejected and unchanged and tail_protected,"rejected":rejected,"unchanged":unchanged,"tail_protected":tail_protected}
 sim.dispose()
 return result
func _trail_geometry() -> Dictionary:
 var sim: HospitalSimulation = _group(3)
 var m: Array = ["queue_0","queue_1","queue_2"]
 var made: Dictionary = ConvoyTrail.create(sim.space,sim.world,"queue_0",m)
 var fractional: Dictionary = made.convoy.duplicate(true)
 fractional.centers.erase(m[2])
 fractional.points = [[61,35.000004],[61,36.200001],[61,36],[60.399998,36]]
 var corner_valid: bool = ConvoyTrail._trail_separation_error(fractional).is_empty()
 var corner: Dictionary = ConvoyTrail.propose(fractional,Vector2(60.199997,36),false)
 var rejected: bool = false
 var safe: bool = true
 for i: int in 30:
  var snapshot: Dictionary = made.convoy.duplicate(true)
  var reverse: Dictionary = ConvoyTrail.propose(made.convoy,ConvoyTrail.point(made.convoy.points[-1])-Vector2.RIGHT*0.2)
  if not reverse.ok:
   rejected = true
   safe = safe and snapshot==made.convoy
   break
  made.convoy.points = reverse.points
  var poses: Dictionary = ConvoyTrail.positions(made.convoy,m)
  for a: int in m.size():
   for b: int in range(a+1,m.size()):
    var aa: Dictionary = sim.world.facts.actors[m[a]].duplicate(true)
    var bb: Dictionary = sim.world.facts.actors[m[b]].duplicate(true)
    aa.location.cell = poses[m[a]].cell;aa.facing=poses[m[a]].facing
    bb.location.cell = poses[m[b]].cell;bb.facing=poses[m[b]].facing
    if sim.space.body_rectangle(aa).intersects(sim.space.body_rectangle(bb),false): safe=false
 var result: Dictionary = {"case":"no_reverse_overlap","ok":rejected and safe and corner_valid and not corner.ok,"rejected_before_overlap":rejected,"safe":safe,"fractional_corner_valid":corner_valid,"fractional_overlap_rejected":not corner.ok}
 sim.dispose()
 return result

func _one_cell_proof() -> Dictionary:
 var sim: HospitalSimulation=_group(2)
 var members: Array=["queue_0","queue_1"]
 var made: Dictionary=ConvoyTrail.create(sim.space,sim.world,"queue_0",members)
 if not made.ok: sim.dispose();return {"case":"one_cell_trail_proof","ok":false,"reason":made.reason}
 var before: Dictionary=sim.world.freeze()
 var paths: Array=[
  [Vector2(55,80),Vector2(55,81),Vector2(56,81)],
  [Vector2(54,81),Vector2(53,81),Vector2(53,82)],
  [Vector2(54,79),Vector2(53,79),Vector2(53,80)],
  [Vector2(53,80)]]
 var same: bool=true
 var valid: bool=true
 var accepted: int=0
 var rejected: int=0
 for path: Array in paths:
  var trial: Dictionary=made.convoy.duplicate(true)
  var pieces: Dictionary=made.convoy.duplicate(true)
  for target: Vector2 in path:
   var whole: Dictionary=ConvoyTrail.propose(trial,target,false)
   var split_ok: bool=true
   while ConvoyTrail.point(pieces.points[-1]).distance_to(target)>0.001:
    var next: Vector2=ConvoyTrail.point(pieces.points[-1]).move_toward(target,0.25)
    var part: Dictionary=ConvoyTrail.propose(pieces,next,false)
    if not part.ok: split_ok=false;break
    pieces.points=part.points
   same=same and whole.ok==split_ok
   if not whole.ok: rejected+=1;break
   accepted+=1
   trial.points=whole.points
   same=same and trial.points==pieces.points
   valid=valid and ConvoyTrail._trail_separation_error(trial).is_empty() and not whole.has("front") and not whole.has("history")
 # This trail is legal at the current boundary. While its head moves left
 # by .25, the tail also moves left by .25; their one-cell envelopes only
 # touch. The old point [52,80] has already left the retained trail.
 var curved: Dictionary=made.convoy.duplicate(true)
 curved.points=[[52,80],[51.75,80],[51.75,80.5],[53,80.5]]
 var legal_curved: bool=ConvoyTrail._trail_separation_error(curved).is_empty()
 var departed_tail: Dictionary=ConvoyTrail.propose(curved,Vector2(52.75,80.5),false)
 if departed_tail.ok:
  curved.points=departed_tail.points
  valid=valid and ConvoyTrail._trail_separation_error(curved).is_empty()
 var minimum_body: bool=int(made.convoy.size)==1
 var result: Dictionary={"case":"one_cell_trail_proof","ok":minimum_body and same and valid and accepted>0 and rejected>0 and legal_curved and departed_tail.ok and before==sim.world.freeze(),"minimum_body_queue":minimum_body,"same_as_continuous_substeps":same,"accepted_states_valid":valid,"accepted_segments":accepted,"rejected_segments":rejected,"obsolete_tail_not_a_blocker":legal_curved and departed_tail.ok,"readonly":before==sim.world.freeze()}
 sim.dispose()
 return result

func _door() -> Dictionary:
 var sim: HospitalSimulation = suite._fixture()
 var world: WorldState = sim.world
 var built: CommandResult = suite._command(sim,"build_room",suite._room("door_room",[35,68],[8,8]))
 if not built.accepted:
  sim.dispose()
  return {"ok":false,"case":"queue_door","reason":"fixture room failed"}
 var door: Dictionary = suite._doors(world,"door_room")[0]
 suite._add_actor(sim,"leader","core:S49",[36,73])
 suite._add_actor(sim,"member","core:S49",[36,71])
 var formation: Dictionary = ConvoyTrail.formation(sim.space,world,"leader",["leader","member"],Vector2.DOWN)
 world.facts.actors.member.location.cell = formation.targets.member.duplicate()
 sim.space.sync_actor(world,"member")
 var request: String = sim.space.request_group_move(world,"leader",["leader","member"],1,[36,80])
 var safe: bool = true
 var valid: bool = true
 var crossed: bool = false
 var unreserved: bool = true
 var arrived: bool = false
 var last_reason: String = ""
 var ticks: int = 0
 for index: int in 300:
  suite._movement_tick(sim)
  ticks += 1
  valid = valid and world.validate(suite.content).is_empty()
  safe = safe and not sim.space.body_rectangle(world.facts.actors.leader).intersects(sim.space.body_rectangle(world.facts.actors.member),false)
  var opening: Rect2 = sim.space._door_rect(door,int(door.span))
  crossed = crossed or sim.space.body_rectangle(world.facts.actors.leader).intersects(opening,false)
  unreserved = unreserved and not world.facts.adaptations.has(door.id)
  last_reason = world.facts.moves.get("leader",{}).get("waiting_reason","")
  if not world.facts.moves.has("leader") and sim.space.at(world,"leader",1,[36,80]):
   arrived = true
   break
 var result: Dictionary = {"ok":request.is_empty() and safe and valid and crossed and unreserved and arrived,"case":"queue_door","request":request,"safe":safe,"valid":valid,"physical_crossing":crossed,"unreserved":unreserved,"actual_goal":arrived,"ticks":ticks,"last_reason":last_reason,"leader":world.facts.actors.leader.location,"member":world.facts.actors.member.location}
 sim.dispose()
 return result

func _retarget_atomic() -> Dictionary:
 var sim: HospitalSimulation = _group(2)
 var world: WorldState = sim.world
 var members: Array = ["queue_0","queue_1"]
 var request: String = sim.space.request_group_move(world,"queue_0",members,1,[58,80])
 var cases: Array = [[1,[NAN,80]],[1,[INF,80]],[1,[80]],[1,[true,80]],[1,[-1,80]],[0,[58,80]],[1,[96,80]]]
 var safe: bool = request.is_empty()
 var rejected: int = 0
 for item: Array in cases:
  var before: Dictionary = world.freeze()
  var reason: String = sim.space.request_group_move(world,"queue_0",members,int(item[0]),item[1])
  if not reason.is_empty(): rejected+=1
  safe = safe and not reason.is_empty() and before==world.freeze()
 sim.dispose()
 return {"case":"invalid_retarget_atomic","ok":safe,"rejected":rejected,"cases":cases.size()}

func _fractional_cross_floor() -> Dictionary:
 var sim: HospitalSimulation = suite._transit_fixture()
 suite._add_actor(sim,"fractional_head","core:S49",[44.25,80.25])
 suite._add_actor(sim,"fractional_tail","core:S49",[42.25,80.25])
 var world: WorldState = sim.world
 var members: Array = ["fractional_head","fractional_tail"]
 var before: Dictionary = world.freeze()
 var quote: Dictionary = sim.space.route_cost(world,members[0],2,[46,84],members,{},true)
 var readonly: bool = before==world.freeze()
 var request: String = sim.space.request_group_move(world,members[0],members,2,[46,84])
 var safe: bool = true
 var bounded: bool = true
 var validation: String = ""
 var ticks: int = 0
 var crossed_door: bool = false
 var rode_together: bool = false
 for tick: int in 600:
  if not request.is_empty() or not world.facts.moves.has(members[0]): break
  var location: Dictionary = world.facts.actors[members[0]].location
  var head: Array = location.get("cell",location.get("crossing_cell",[]))
  var checks: int = int(sim.space.query_counts.get("convoy_leader_checks",0))
  suite._movement_tick(sim)
  ticks = tick+1
  var actor: Dictionary = world.facts.actors[members[0]]
  var next: Array = actor.location.get("cell",actor.location.get("crossing_cell",[]))
  if not head.is_empty() and not next.is_empty():
   bounded = bounded and ConvoyTrail.point(head).distance_to(ConvoyTrail.point(next))<=sim.space.walking_speed(actor)*WorldState.TICK_SECONDS+0.0001
  bounded = bounded and int(sim.space.query_counts.get("convoy_leader_checks",0))-checks<=1
  var rectangles: Array = []
  for id: String in members:
   var member: Dictionary = world.facts.actors[id]
   var cell: Array = member.location.get("cell",member.location.get("crossing_cell",[]))
   if not cell.is_empty(): rectangles.append(sim.space._actor_rect(member,ConvoyTrail.point(cell)))
  if rectangles.size()==2:
   safe = safe and not rectangles[0].intersects(rectangles[1],false)
   if actor.location.has("crossing_cell"): crossed_door = true
  elif rectangles.is_empty() and actor.location.kind=="transit":
   var riders: Array = world.facts.connectors[actor.location.connector_id].riders
   safe = safe and members.all(func(id: String)->bool:return id in riders)
   rode_together = true
  else: safe = false
  validation = world.validate(suite.content)
  if not validation.is_empty() or not safe or not bounded: break
 var arrived: bool = not world.facts.moves.has(members[0]) and sim.space.at(world,members[0],2,[46,84])
 var result: Dictionary = {"case":"fractional_start_cross_floor","ok":quote.get("ok",false) and readonly and request.is_empty() and arrived and safe and bounded and crossed_door and rode_together and validation.is_empty(),"quote":quote,"readonly":readonly,"request":request,"arrived":arrived,"safe":safe,"bounded":bounded,"crossed_door":crossed_door,"rode_together":rode_together,"validation":validation,"ticks":ticks}
 sim.dispose()
 return result
