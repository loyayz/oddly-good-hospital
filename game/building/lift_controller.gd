class_name LiftController
extends RefCounted

# Physical landing queues and a car manifest. No passenger is reserved for a
# future journey: only the currently open door may invite its actual FIFO head.
const Landing = preload("res://game/building/lift_landing_queue.gd")

static func initialize(c: Dictionary) -> void:
	if c.has("lift_control_version"):return
	assert(c.phase=="idle" and c.riders.is_empty())
	c.lift_control_version=1
	c.direction=0
	c.landing_queues={}
	c.passenger_groups=[]
	c.active_group=""

static func group(c: Dictionary, id: String) -> Dictionary:
	for g: Dictionary in c.passenger_groups:
		if g.actor_id==id: return g
	return {}

static func _leaders(g: Dictionary) -> Array:
	return g.get("leader_ids",[g.actor_id])

static func _riders(c: Dictionary) -> void:
	c.riders=[]
	for g: Dictionary in c.passenger_groups:
		for id: String in g.members: c.riders.append(id)

static func capacity(space: HospitalSpace, c: Dictionary) -> int:
	return int(space.content.definition("vertical_connectors",c.definition_id).max_passengers)

static func _fits(space: HospitalSpace, c: Dictionary, entry: Dictionary) -> bool:
	return c.riders.size()+entry.members.size()<=capacity(space,c)

static func _service_blocked(c: Dictionary) -> bool:
	return bool(c.get("maintenance_block",false)) or bool(c.get("upgrading_block",false))

static func begin(space: HospitalSpace, world: WorldState, c: Dictionary, actor: Dictionary, segment: Dictionary) -> void:
	if c.phase!="idle" or int(c.floor_id)!=int(segment.from): return
	for g: Dictionary in c.passenger_groups:
		if g.to==c.floor_id: return
	# An invitation is not acceptance: equipment state can change while the
	# group walks to the door. Recheck at the actual boarding boundary.
	if _service_blocked(c) or bool(c.get("pending_failure",false)): return
	if bool(c.get("failed",false)) and int(segment.to)>=int(segment.from): return
	var entry: Dictionary=c.get("door_approach",{})
	if entry.is_empty(): entry=head(c,int(segment.from),int(c.direction))
	if entry.is_empty() or not actor.id in _leaders(entry): return
	if actor.id!=str(entry.actor_id): return
	if not _entry_ready(space,world,c,entry): return
	if _fits(space,c,entry): _board(space,world,c,entry)

static func _entry_ready(space: HospitalSpace, world: WorldState, c: Dictionary, entry: Dictionary) -> bool:
	for owner: String in _leaders(entry):
		var m: Dictionary=world.facts.moves.get(owner,{})
		if m.is_empty() or m.has("local_move") or m.has("detour") or m.get("route_pending",false): return false
		var a: Dictionary=world.facts.actors[owner]
		var trip: Dictionary=HospitalTransit.journey(m)
		if trip.is_empty() or int(trip.to)!=int(entry.destination): return false
		if m.has("convoy"):
			var plan: Dictionary=ConvoyPortal.plan(space,world,c,owner,m.members,m.convoy)
			if not plan.ok or not space.at(world,owner,int(entry.floor_id),plan.entry) or not HospitalTransit._convoy_entry_aligned(m.convoy,plan): return false
		else:
			var target: Array=entry.get("entry_cells",{}).get(owner,c.anchor)
			if not space.at(world,owner,int(entry.floor_id),target): return false
		if a.location.kind!="floor": return false
	return true

static func _board(space: HospitalSpace, world: WorldState, c: Dictionary, entry: Dictionary) -> void:
	if not Landing.has_required_companions(entry.members,space.lift_landings._current_family(world)):
		space.lift_landings.remove(world,c,entry)
		return
	var group := {"actor_id":entry.actor_id,"leader_ids":entry.leader_ids.duplicate(),"members":entry.members.duplicate(),
		"from":int(c.floor_id),"to":int(entry.destination),"entry_cells":entry.entry_cells.duplicate(true),
		"receipt":"lift:%s:%s:%s"%[c.id,entry.actor_id,world.sim_tick]}
	c.passenger_groups.append(group)
	c.phase="boarding";c.active_group=group.actor_id;c.primary_actor_id=group.actor_id
	c.from=c.floor_id;c.to=c.floor_id;c.remaining_ticks=0
	_riders(c)
	for owner: String in group.leader_ids:
		var movement: Dictionary = world.facts.moves[owner]
		movement.cursor=movement.path.size()
		for id: String in movement.get("members",[owner]):
			var actor: Dictionary = world.facts.actors[id]
			actor.location={"kind":"transit","connector_id":c.id,"from":group.from,"to":group.to,"crossing_cell":actor.location.cell}
			space._sync_actor(world,id)
		if movement.has("convoy"): space._sync_convoy(world,movement)
	space.lift_landings.remove(world,c,entry)

static func _service_done(c: Dictionary) -> void:
	c.phase="idle";c.active_group="";c.remaining_ticks=0
	c.erase("primary_actor_id")
	c.erase("waiting_reason")

static func _boarding_step(space: HospitalSpace, world: WorldState, c: Dictionary, g: Dictionary) -> void:
	var done: bool = true
	for owner: String in g.leader_ids:
		var movement: Dictionary = world.facts.moves[owner]
		var actor: Dictionary = world.facts.actors[owner]
		if not actor.location.has("crossing_cell"): continue
		var shape: Dictionary = movement.get("convoy",{})
		var size: float = float(shape.size) if not shape.is_empty() else space.clearance(actor)
		var span: float = float(shape.spacing)*(movement.members.size()-1) if not shape.is_empty() else 0.0
		var inward := -Vector2(Landing._normal(c))
		var target: Vector2 = ConvoyTrail.point(g.entry_cells[owner])+inward*(size+span)
		if not _cross(space,world,c,movement,target,inward):
			done=false
			continue
		for id: String in movement.get("members",[owner]):
			world.facts.actors[id].location.erase("crossing_cell")
			space._sync_actor(world,id)
		if movement.has("convoy"): space._sync_convoy(world,movement)
	if done: _service_done(c)

static func _start_alighting(space: HospitalSpace, world: WorldState, c: Dictionary, g: Dictionary) -> void:
	c.phase="alighting";c.active_group=g.actor_id;c.primary_actor_id=g.actor_id;c.remaining_ticks=0
	var outward := Vector2(Landing._normal(c))
	var facing: float = atan2(outward.x,outward.y)
	var clearance: Rect2 = Landing.door_area(space,c)
	for owner: String in g.leader_ids:
		var movement: Dictionary = world.facts.moves[owner]
		var actor: Dictionary = world.facts.actors[owner]
		var shape: Dictionary = movement.get("convoy",{})
		var size: float = float(shape.size) if not shape.is_empty() else space.clearance(actor)
		var start: Vector2 = ConvoyTrail.point(g.entry_cells[owner])-outward*size
		var landing: Vector2 = _alighting_target(g,movement,outward)
		if shape.is_empty():
			clearance=clearance.merge(space._actor_rect(actor,landing,facing))
			actor.location.crossing_cell=[start.x,start.y]
			actor.facing=facing
			space._sync_actor(world,owner)
		else:
			clearance=clearance.merge(Rect2(landing+Vector2.ONE*float(shape.shift),Vector2.ONE*size))
			var tail: Vector2 = start-outward*float(shape.spacing)*(movement.members.size()-1)
			shape.floor_id=c.floor_id
			shape.points=[[tail.x,tail.y],[start.x,start.y]] if movement.members.size()>1 else [[start.x,start.y]]
			_publish_convoy(space,world,movement,facing)
	Landing.ask_to_clear_door(space,world,c,clearance)

static func _alighting_target(group: Dictionary, movement: Dictionary, outward: Vector2) -> Vector2:
	var shape: Dictionary = movement.get("convoy",{})
	var span: float = float(shape.spacing)*(movement.members.size()-1) if not shape.is_empty() else 0.0
	return ConvoyTrail.point(group.entry_cells[movement.actor_id])+outward*(span+Landing.BOARDING_LANE)

static func _alighting_step(space: HospitalSpace, world: WorldState, c: Dictionary, g: Dictionary) -> void:
	var outward := Vector2(Landing._normal(c))
	var done: bool = true
	for owner: String in g.leader_ids:
		var movement: Dictionary = world.facts.moves[owner]
		if not _cross(space,world,c,movement,_alighting_target(g,movement,outward),outward): done=false
	if not done: return
	for owner: String in g.leader_ids:
		var movement: Dictionary = world.facts.moves[owner]
		for id: String in movement.get("members",[owner]):
			var actor: Dictionary = world.facts.actors[id]
			actor.location={"kind":"floor","floor_id":int(c.floor_id),"cell":actor.location.crossing_cell}
			space._sync_actor(world,id)
		if movement.has("convoy"): space._sync_convoy(world,movement)
		movement.travelled.append(space.movement._checkpoint(world.facts.actors[owner]))
	_record_use(space,world,c,g)
	c.passenger_groups.erase(g);_riders(c);_service_done(c)
	for next: Dictionary in c.passenger_groups:
		if int(next.to)!=int(c.floor_id): continue
		_start_alighting(space,world,c,next)
		break

static func _publish_convoy(space: HospitalSpace, world: WorldState, movement: Dictionary, facing: float) -> void:
	var poses: Dictionary = ConvoyTrail.positions(movement.convoy,movement.members,facing)
	for id: String in movement.members:
		var actor: Dictionary = world.facts.actors[id]
		actor.location.crossing_cell=poses[id].cell
		actor.facing=poses[id].facing
		space._sync_actor(world,id)
	space._sync_convoy(world,movement)

# Walk the actual doorway segment. The landing still has walls and bodies.
static func _cross(space: HospitalSpace, world: WorldState, c: Dictionary, movement: Dictionary, target: Vector2, direction: Vector2) -> bool:
	var owner: String = movement.actor_id
	var actor: Dictionary = world.facts.actors[owner]
	var start: Vector2 = ConvoyTrail.point(actor.location.crossing_cell)
	if start==target: return true
	var next: Vector2 = start.move_toward(target,space.walking_speed(actor)*WorldState.TICK_SECONDS)
	var delta: Vector2 = next-start
	var facing: float = atan2(direction.x,direction.y)
	var shape: Dictionary = movement.get("convoy",{})
	var bounds: Rect2 = space._actor_rect(actor,start,facing)
	var proxy: Dictionary = actor
	if not shape.is_empty():
		var shift := Vector2.ONE*float(shape.shift)
		var size := Vector2.ONE*float(shape.size)
		bounds=Rect2(start+shift,size).merge(Rect2(ConvoyTrail.point(shape.points[0])+shift,size))
		proxy=ConvoyTrail.proxy(world,movement)
	var outside: Rect2 = Landing.outside(c,bounds.merge(Rect2(bounds.position+delta,bounds.size)))
	var floor_id: int = int(c.floor_id)
	var sweep: BodyIndex.Record
	if outside.has_area():
		var reason: String = space.navigation.structural_clearance(world,proxy,floor_id).rectangle_reason(outside)
		if not reason.is_empty():
			c.waiting_reason=reason
			return false
		sweep=BodyIndex.Record.new()
		sweep.id=owner;sweep.sweep_from=outside;sweep.sweep_to=outside;sweep.regions=[outside]
		var result := HospitalMovement.MotionResult.new()
		var members: Array = movement.get("members",[owner])
		space.movement._movement_contacts(world,owner,floor_id,outside,[sweep],members,result)
		if result.blocked:
			space.movement.yield_walking_blockers(world,floor_id,outside,result.blocker_actor_ids,members)
			c.waiting_reason="等待电梯门外通路让空"
			return false
	if shape.is_empty():
		actor.location.crossing_cell=[next.x,next.y]
		actor.facing=facing
		space._sync_actor(world,owner)
	else:
		for i: int in shape.points.size():
			var point: Vector2 = ConvoyTrail.point(shape.points[i])+delta
			shape.points[i]=[point.x,point.y]
		shape.points[-1]=[next.x,next.y]
		_publish_convoy(space,world,movement,facing)
	if sweep!=null: space._actor_index.commit_sweep(sweep,floor_id)
	return next==target

static func _record_use(space: HospitalSpace, world: WorldState, c: Dictionary, g: Dictionary) -> void:
	if not c.has("use_receipts"): c.use_receipts={}
	if c.use_receipts.has(g.receipt): return
	c.use_receipts[g.receipt]=world.sim_tick;c.used=true
	var d: Dictionary=space.content.definition("vertical_connectors",c.definition_id)
	var condition: float=float(c.get("condition",100))
	for row: Dictionary in space.content.balance.equipment.classes:
		if row.id==d.equipment_class:
			c.condition=maxf(0,condition-float(row.wear_per_use))
			break
	if float(c.get("condition",100))!=condition: world.fact_record_changed("equipment_condition",str(c.id))

static func head(c: Dictionary, floor_id: int, direction: int) -> Dictionary:
	if bool(c.get("failed",false)) and direction>0: return {}
	var entry: Dictionary=Landing.head(c,floor_id,direction)
	return entry

static func demands(c: Dictionary) -> Array:
	var result: Array=[]
	for g: Dictionary in c.passenger_groups:
		if not int(g.to) in result: result.append(int(g.to))
	for key: String in c.landing_queues:
		if bool(c.get("failed",false)) and int(key.get_slice(":",1))>0: continue
		if c.landing_queues[key].is_empty(): continue
		var floor_id: int=int(key.get_slice(":",0))
		if not floor_id in result: result.append(floor_id)
	result.sort();return result

static func choose_direction(c: Dictionary) -> int:
	var floor_id: int=int(c.floor_id);var direction: int=int(c.direction)
	var floors: Array=demands(c)
	if direction!=0 and floors.any(func(f:int)->bool:return (f-floor_id)*direction>0): return direction
	if direction!=0 and not head(c,floor_id,direction).is_empty(): return direction
	if direction!=0 and (floors.any(func(f:int)->bool:return (f-floor_id)*direction<0) or not head(c,floor_id,-direction).is_empty()): return -direction
	if not head(c,floor_id,1).is_empty(): return 1
	if not head(c,floor_id,-1).is_empty(): return -1
	var best: int=0;var distance: int=MAX_TICK
	for target: int in floors:
		if target==floor_id: continue
		var d: int=absi(target-floor_id)
		if d<distance or d==distance and target>floor_id: best=signi(target-floor_id);distance=d
	return best

const MAX_TICK: int=9223372036854775807
static func next_stop(c: Dictionary) -> int:
	var here: int=int(c.floor_id);var dir: int=int(c.direction);var nearest: int=here;var farthest: int=here
	for f: int in demands(c):
		if (f-here)*dir<=0: continue
		if farthest==here or (f-farthest)*dir>0: farthest=f
		var serves: bool=not head(c,f,dir).is_empty()
		for g: Dictionary in c.passenger_groups:
			if int(g.to)==f: serves=true
		if serves and (nearest==here or (f-nearest)*dir<0): nearest=f
	return nearest if nearest!=here else farthest

static func advance(space: HospitalSpace, world: WorldState, c: Dictionary) -> void:
	if c.phase in ["riding","empty_riding"]:
		c.remaining_ticks=maxi(0,int(c.remaining_ticks)-1)
		if int(c.remaining_ticks)>0: return
		c.floor_id=int(c.to);_service_done(c)
	if c.phase=="boarding": _boarding_step(space,world,c,group(c,str(c.active_group)));return
	if c.phase=="alighting": _alighting_step(space,world,c,group(c,str(c.active_group)));return
	for g: Dictionary in c.passenger_groups:
		if int(g.to)!=int(c.floor_id): continue
		_start_alighting(space,world,c,g)
		return
	# Idle is an open-door boundary and may still have passengers. Finish
	# every already accepted destination (including the current group's pending
	# physical boarding) before failure changes the permitted service direction.
	# Do not admit or divert toward any new landing demand during that drain.
	if not c.passenger_groups.is_empty() and (bool(c.get("pending_failure",false)) or _service_blocked(c)):
		var committed: Dictionary=c.duplicate()
		committed.landing_queues={}
		committed.direction=choose_direction(committed)
		c.direction=int(committed.direction)
		var destination: int=next_stop(committed)
		if destination!=int(c.floor_id): _start_leg(space,world,c,destination,true)
		return
	if bool(c.get("pending_failure",false)): space.lift_landings.withdraw(world,c,1)
	HospitalTransit._finish_failure(world,c)
	if _service_blocked(c):
		c.waiting_reason="等待维修或升级完成"
		return
	var walking: Dictionary = c.get("door_approach",{})
	if not walking.is_empty():
		if Landing.invitation_active(world,c,walking): return
		space.lift_landings.remove(world,c,walking)
	# Failure restricts passenger direction, not empty-car repositioning.
	# Filtered demands contain only legal down calls; SCAN can therefore
	# reach the farthest upper call empty before turning down to board.
	c.direction = -1 if bool(c.get("failed",false)) and not c.passenger_groups.is_empty() else choose_direction(c)
	if int(c.direction)==0: c.waiting_reason="";return
	var entry: Dictionary=head(c,int(c.floor_id),int(c.direction))
	if not entry.is_empty():
		if Landing.invitation_active(world,c,entry): return
		if _fits(space,c,entry):
			Landing.release(space,world,c,entry)
			c.waiting_reason="等待本站队首完整同行组实际登梯"
			return
		elif c.passenger_groups.is_empty():
			c.waiting_reason="队首同行组超过电梯人数上限"
			return
		else:
			c.waiting_reason="队首同行组等待剩余人数容量"
		_leave_floor(space,world,c)
		return
	_leave_floor(space,world,c)

static func _leave_floor(space: HospitalSpace, world: WorldState, c: Dictionary) -> void:
	var target: int=next_stop(c)
	if target==int(c.floor_id) and (not HospitalTransit._lowering(c) or c.passenger_groups.is_empty()):
		c.direction=-int(c.direction);target=next_stop(c)
	if target==int(c.floor_id): return
	_start_leg(space,world,c,target)

static func _start_leg(space: HospitalSpace, world: WorldState, c: Dictionary, target: int, committed: bool=false) -> void:
	var travel: int=HospitalTransit._travel_ticks(space,c,int(c.floor_id),target,committed)
	if travel<0:
		c.waiting_reason="电梯行程时间超出可表示范围";return
	space.lift_landings.withdraw(world,c,1)
	space.lift_landings.withdraw(world,c,-1)
	c.from=int(c.floor_id);c.to=target
	c.remaining_ticks=travel
	c.phase="empty_riding" if c.passenger_groups.is_empty() else "riding"
