class_name HospitalMovement
extends RefCounted

const PhysicalQueue = preload("res://game/building/physical_queue.gd")

# Conservative binary32 position allowance on the bounded floor, including
# accumulated rounding along an ordinary leg. This is only an endpoint budget
# correction; body and sweep collision predicates retain their strict edges.
const POSITION_ROUNDING: float = 2.0*FloorNavigation.SIDE/8388608.0
const RETURN_CONTACT_REGION_CELLS: float = 2.0

class MotionResult:
	extends RefCounted
	# One synchronous attempt, never a second copy of a journey or world fact.
	var requested_motion: Vector2 = Vector2.ZERO
	var actual_motion: Vector2 = Vector2.ZERO
	var blocker_actor_ids: Array[String] = []
	var static_reason: String = ""
	# Only private return-proof consumers request an existence witness.
	var first_contact_only: bool = false
	func reset() -> void:
		requested_motion=Vector2.ZERO
		actual_motion=Vector2.ZERO
		blocker_actor_ids.clear()
		static_reason=""
	var blocked: bool:
		get: return not static_reason.is_empty() or not blocker_actor_ids.is_empty()

# Private to one synchronous return search. Contacts only borrow
# these objects; they never retain or mutate the sweep, or change motion fields.
class ReturnContactScratch:
	extends RefCounted
	var sweep: BodyIndex.Record = BodyIndex.Record.new()
	var result: MotionResult = MotionResult.new()
	var sweeps: Array[BodyIndex.Record] = [sweep]
	var queries: Dictionary = {}
	func _init() -> void:
		result.first_contact_only = true

var _space: WeakRef
var space: HospitalSpace:
	get: return _space.get_ref()

var _retreat_contacts: Dictionary = {}
var _route_checks: Dictionary = {}
var _sensing_directions: Dictionary = {}
var _world: WeakRef
var _route_actors: Dictionary = {}
var _route_moves: Dictionary = {}
var _route_environment: Array = []
var _pending_world: WeakRef
var _pending_routes: Dictionary = {}
var _ready_routes: PlatformRouteQueue
var _delayed_routes: PlatformRouteQueue
# Journey ownership is independent of the disposable spatial projection.
# Rebuild once on world/moves replacement, then maintain official group writes.
var _membership_world: WeakRef
var _membership_moves: Dictionary = {}
var _member_owners: Dictionary = {}

func _ensure_membership(world: WorldState) -> void:
	if _membership_world!=null and _membership_world.get_ref()==world and is_same(_membership_moves,world.facts.moves): return
	_membership_world = weakref(world)
	_membership_moves = world.facts.moves
	_member_owners.clear()
	for movement: Dictionary in world.facts.moves.values():
		if movement.has("convoy"): _register_members(movement)

func _register_members(movement: Dictionary) -> void:
	for index: int in movement.members.size():
		_member_owners[movement.members[index]] = {"owner":movement.actor_id,"index":index}

func _unregister_members(movement: Dictionary) -> void:
	for id: String in movement.get("members",[]):
		if _member_owners.get(id,{}).get("owner","")==movement.actor_id: _member_owners.erase(id)

func _member_owner(world: WorldState, actor_id: String) -> String:
	_ensure_membership(world)
	var entry: Variant = _member_owners.get(actor_id)
	if entry==null: return ""
	var movement: Dictionary = world.facts.moves.get(entry.owner,{})
	var members: Array = movement.get("members",[])
	# Direct external erasure of a journey must not leave stale ownership.
	if not movement.has("convoy") or int(entry.index)>=members.size() or members[int(entry.index)]!=actor_id:
		_member_owners.erase(actor_id)
		return ""
	return str(entry.owner)


func _init(geometry: HospitalSpace) -> void:
	_space = weakref(geometry)

func request_move(world: WorldState, actor_id: String, floor_id: int, target: Array) -> String:
	# Followers have no journey of their own. A live journey belongs to its
	# actor, including the leader of a convoy.
	var journey: Variant = world.facts.moves.get(actor_id)
	if journey!=null: return _retarget(world,journey,floor_id,target)
	var owner: String = _member_owner(world,actor_id)
	if not owner.is_empty() and owner!=actor_id: return "等待当前队列完成后独立移动"
	var actor: Dictionary = world.facts.actors[actor_id]
	if actor.location.kind!="floor":
		return "角色正在竖向通行或院外"
	if actor.get("posture","standing") == "lying":
		var facility: Dictionary = space.facility_layout(world,actor.support_facility_id)
		world.put("moves",actor_id,{"actor_id":actor_id,"path":[{"kind":"support_exit","floor_id":int(facility.floor_id),"cell":facility.patient_cell.duplicate()}],
			"cursor":0,"travelled":[_checkpoint(actor)],"blocked_since":-1,"target_floor":floor_id,"target_cell":target.duplicate()})
		if space.public_areas!=null: space.public_areas.changed(world)
		return ""
	var reason: String = space.navigation.destination_reason(world,actor,floor_id,Vector2(float(target[0]),float(target[1])))
	if not reason.is_empty():
		return reason
	world.put("moves",actor_id,{"actor_id":actor_id,"path":[],"cursor":0,
		"travelled":[_checkpoint(actor)],"blocked_since":-1,"target_floor":floor_id,"target_cell":target.duplicate()})
	_queue_route(world,world.facts.moves[actor_id])
	if space.public_areas!=null: space.public_areas.changed(world)
	return ""

# Publish a prepared floor path through normal movement ownership.
func request_floor_path(world: WorldState, actor_id: String, path: Array) -> String:
	var destination: Dictionary = path[-1]
	var reason: String = space.request_floor_move(world,actor_id,int(destination.floor_id),destination.cell)
	if not reason.is_empty(): return reason
	var movement: Dictionary = world.facts.moves[actor_id]
	movement.path = path
	movement.cursor = 0
	movement.route_pending = false
	_pending_routes.erase(actor_id)
	_route_checks.erase(actor_id)
	_refresh_sensing_cell(world,world.facts.actors[actor_id],movement)
	return ""

func _retarget(world: WorldState, previous: Dictionary, floor_id: int, target: Array) -> String:
	# Scalar equality accepts int/float forms without rounding distinct targets.
	# Malformed group goals must still reach the existing destination validator.
	if previous.target_floor==floor_id and ConvoyTrail._finite_point(target) and previous.target_cell[0]==target[0] and previous.target_cell[1]==target[1]:
		# Accepting an identical destination may still transfer task ownership.
		previous.erase("waiting_seat_id")
		previous.erase("waiting_need_id")
		previous.erase("waiting_safety_visit")
		previous.erase("floor_guidance_key")
		previous.erase("guidance_nurse_desk")
		previous.erase("floor_only")
		return previous.get("waiting_reason","")
	var actor: Dictionary = world.facts.actors[previous.actor_id]
	var reason: String = _convoy_goal_reason(world,previous,floor_id,target) if previous.has("convoy") else space.navigation.destination_reason(world,actor,floor_id,Vector2(float(target[0]),float(target[1])))
	if not reason.is_empty(): return reason
	space.lift_landings.cancel_waiting(world,previous.actor_id)
	previous.erase("waiting_seat_id")
	previous.erase("waiting_need_id")
	previous.erase("waiting_safety_visit")
	previous.erase("floor_guidance_key")
	previous.erase("guidance_nurse_desk")
	previous.erase("floor_only")
	previous.erase("route_waypoint")
	previous.erase("detour")
	previous.erase("route_capability_error")
	previous.erase("lift_pick")
	previous.erase("queue_area")
	previous.erase("queue_approach")
	previous.erase("queue_goal")
	previous.erase("route_filter")
	previous.target_floor = floor_id
	previous.target_cell = target.duplicate()
	previous.erase("route_retry_tick")
	previous.erase("waiting_reason")
	if actor.location.kind=="transit": previous.replan_after_transit = true
	elif previous.path.is_empty() or int(previous.cursor)>=previous.path.size() or previous.path[int(previous.cursor)].kind!="support_exit":
		_replan_goal(world,previous,bool(previous.get("route_pending",false)))
	if space.public_areas!=null: space.public_areas.changed(world)
	return previous.get("waiting_reason","")

func request_group_move(world: WorldState, primary_id: String, members: Array, floor_id: int, target: Array) -> String:
	if members.is_empty() or members[0]!=primary_id: return "队列首位必须为队长"
	if world.facts.moves.has(primary_id):
		var previous: Dictionary = world.facts.moves[primary_id]
		if not previous.has("convoy") or previous.members!=members: return "等待原队列结束后再变更成员"
		return _retarget(world,previous,floor_id,target)
	var seen: Dictionary = {}
	for id: String in members:
		if not world.facts.actors.has(id) or seen.has(id): return "队列成员不存在或重复"
		seen[id] = true
		if world.facts.actors[id].location.kind!="floor" or world.facts.moves.has(id): return "等待完整队列真实到场"
		if not _member_owner(world,id).is_empty(): return "成员已有队列归属"
	var created: Dictionary = ConvoyTrail.create(space,world,primary_id,members)
	if not created.ok: return created.reason
	var actor: Dictionary = world.facts.actors[primary_id]
	var m: Dictionary = {"actor_id":primary_id,"members":members.duplicate(),"convoy":created.convoy,"path":[],"cursor":0,"travelled":[_checkpoint(actor)],"blocked_since":-1,"target_floor":floor_id,"target_cell":target.duplicate()}
	var proxy: Dictionary = ConvoyTrail.proxy(world,m)
	var query: RouteClearance = space.navigation.structural_clearance(world,proxy,int(actor.location.floor_id))
	var shift: Vector2 = Vector2.ONE*float(m.convoy.shift)
	for region: Rect2 in ConvoyTrail.regions(m.convoy):
		if not space._dynamic_clear(world,primary_id,int(actor.location.floor_id),region,members,false,true): return "队列集合尾迹已有占用"
	for i: int in range(1,m.convoy.points.size()):
		var reason: String = query.sweep_reason(ConvoyTrail.point(m.convoy.points[i-1])+shift,ConvoyTrail.point(m.convoy.points[i])+shift)
		if not reason.is_empty(): return reason
	var reason: String = _convoy_goal_reason(world,m,floor_id,target)
	if not reason.is_empty(): return reason
	world.put("moves",primary_id,m)
	_register_members(m)
	space._sync_convoy(world,m)
	_queue_route(world,m)
	if space.public_areas!=null: space.public_areas.changed(world)
	return ""

# The pending request owns its last actual planner failure. Tasks may react
# to that result until a new request or dispatch replaces it. Reservation/traffic
# changes do not erase a completed attempt; current movement permission is still
# checked separately. Body, target and structural changes invalidate the result.
func failure(world: WorldState, actor_id: String) -> Dictionary:
	var pending: Variant=world.facts.moves.get(actor_id)
	if pending==null:return {}
	var movement: Dictionary=pending
	var result: Variant=movement.get("route_failure")
	if result==null or not movement.get("route_pending",false):return {}
	var saved: Dictionary=result
	# Read only the last actually dispatched result. Invalid inputs wait for
	# the original queue to retry; this observation never performs a new search.
	if not _failure_current(world,movement,saved):return {}
	return {"status":"unreachable","reason":saved.reason,"floor_id":movement.target_floor,"cell":movement.target_cell.duplicate()}

func _failure_current(world: WorldState, movement: Dictionary, saved: Dictionary) -> bool:
	if int(saved.sequence)!=int(movement.get("request_sequence",-1)):return false
	if saved.basis!=_failure_body_basis(world,movement) or saved.connectors!=space.navigation.connection_basis(world):return false
	for floor: Dictionary in saved.floors:
		var id: int=int(floor.floor_id)
		if floor.static_version!=space._navigation.floor_static_version(space,world,id):return false
	return true

# Ground walking and landing queues may stop. A ride, support exit or group
# whose complete body has not reached the floor must finish its safe segment.
func cancel_ground(world: WorldState, actor_id: String) -> bool:
	var owner: String = _member_owner(world,actor_id)
	if not owner.is_empty() and owner!=actor_id: return false
	var movement: Dictionary = world.facts.moves.get(actor_id,{})
	if movement.is_empty():
		var actor: Dictionary = world.facts.actors[actor_id]
		return actor.location.kind=="floor" and actor.get("posture","standing")!="lying"
	for id: String in movement.get("members",[actor_id]):
		var actor: Dictionary = world.facts.actors[id]
		if actor.location.kind!="floor" or actor.get("posture","standing")=="lying": return false
	if int(movement.cursor)<movement.path.size() and int(movement.cursor)>=0 and movement.path[int(movement.cursor)].kind=="support_exit": return false
	space.lift_landings.cancel_waiting(world,actor_id)
	world.erase("moves",actor_id)
	if is_same(_route_moves,world.facts.moves): _remove_sensing_cell(actor_id)
	space._actor_index.end_clear_walk(actor_id)
	if movement.has("convoy"):
		_unregister_members(movement)
		space._end_convoy(world,movement)
	_pending_routes.erase(actor_id)
	_route_checks.erase(actor_id)
	if space.public_areas!=null: space.public_areas.changed(world)
	return true

func _failure_body_basis(world: WorldState, movement: Dictionary) -> Array:
	var result: Array = [movement.target_floor,movement.target_cell,movement.get("members",[]),movement.get("route_filter",{}),movement.get("floor_only",false),movement.get("route_waypoint",{})]
	for id: String in movement.get("members",[str(movement.actor_id)]):
		var actor: Dictionary = world.facts.actors[id]
		result.append([id,actor.location,_route_body_basis(actor)])
	return result

func _remember_failure(world: WorldState, movement: Dictionary, reason: String) -> void:
	var floors: Array=[]
	var actor: Dictionary=world.facts.actors[movement.actor_id]
	var candidates: Dictionary={int(actor.location.floor_id):true}
	for id: int in candidates:
		floors.append({"floor_id":id,"static_version":space._navigation.floor_static_version(space,world,id)})
	# The pending request owns its real planner outcome and compact input
	# identities. Graphs, geometry projections and service caches stay runtime-only.
	movement.route_failure={"sequence":int(movement.request_sequence),"basis":_failure_body_basis(world,movement).duplicate(true),"connectors":space.navigation.connection_basis(world).duplicate(true),"floors":floors,"reason":reason}
	if space.public_areas!=null:space.public_areas.changed(world)

func advance(world: WorldState, present_at_start: int = -1) -> void:
	# Read-only facility projections can temporarily replace the geometry
	# index's world. They never replace this world's actual journeys.
	var replaced: bool = _world==null or _world.get_ref()!=world or not is_same(_route_moves,world.facts.moves) or not is_same(_route_actors,world.facts.actors)
	if replaced:
		_route_checks.clear()
		_sensing_directions.clear()
		_world = weakref(world)
		_route_moves = world.facts.moves
		_route_actors = world.facts.actors
	space._actor_index.expire_sweeps()
	_retreat_contacts.clear()
	space._ensure_actor_index(world)
	if replaced: space._actor_index.sensing_directions = _sensing_directions
	space._sync_convoys(world)
	space.release_adaptations(world)
	space.lift_landings.bind(world)
	HospitalTransit.advance(space,world)
	_dispatch_routes(world,world.present_actor_count() if present_at_start<0 else present_at_start)
	space._ensure_actor_index(world)
	if replaced:
		for journey: Dictionary in world.facts.moves.values():
			_refresh_sensing_cell(world,world.facts.actors[journey.actor_id],journey)
	# Examine the structural sources once at the walking boundary. Changes
	# to an individual body or path retire that journey's proof at publication.
	var geometry: HospitalSpace = space
	var journeys: Dictionary = world.facts.moves
	var actors: Dictionary = world.facts.actors
	var navigation_cache: NavigationCache = geometry._navigation
	var sources: Array = [world.geometry_revision,navigation_cache.get_instance_id(),navigation_cache.invalidation_revision,geometry.navigation.connection_basis(world)]
	var route_sources_changed: bool = sources!=_route_environment
	_route_environment = sources
	var route_versions: Dictionary = {}
	for actor_id: String in world.ids("moves"):
		var current: Variant = journeys.get(actor_id)
		if current==null: continue
		var movement: Dictionary = current
		var actor: Dictionary = actors[actor_id]
		if _retreat_contacts.has(actor_id):
			_respond_to_retreat(world,actor,movement,_retreat_contacts[actor_id])
			_retreat_contacts.erase(actor_id)
		if movement.get("replan_after_transit",false) and actor.location.kind=="floor":
			movement.erase("replan_after_transit")
			_replan_goal(world,movement)
		if actor.location.kind == "transit" or movement.get("route_pending",false):
			continue
		# Final portal egress already spent this frame's leader walking budget.
		# Publishing a floor location does not grant a second movement attempt.
		if geometry._actor_index._sweeps.has(actor_id): continue
		var approach: Variant=movement.get("queue_approach",movement.get("queue_goal"))
		if approach!=null and actor.get("posture","standing")=="standing":
			if PhysicalQueue.reached_area(geometry,actor,approach):
				_finish_queue_approach(world,actor,movement)
				continue
		var current_local: Variant=movement.get("local_move")
		var cursor: int = int(movement.cursor)
		# A connector at the cursor ends this floor's walk. Transport owns
		# the wait, its usable stops and the actual boarding decision.
		if current_local==null and not movement.has("detour") and cursor>=0 and cursor<movement.path.size() and movement.path[cursor].kind=="connector":
			_remove_sensing_cell(actor_id)
			HospitalTransit.begin(geometry,world,actor,movement,movement.path[cursor])
			continue
		# Dispatch can legally publish outside or a supported body position
		# after real arrival but before this phase cleans the exhausted route.
		# Its last real checkpoint survives that handoff, including cold restore.
		var reached_target: bool = not movement.has("convoy") and cursor>=movement.path.size() and _target_checkpoint_reached(movement)
		var proof: Variant = _route_checks.get(actor_id)
		if current_local==null and not reached_target:
			if (route_sources_changed or proof==null or not proof.has("sequence")) and not _active_route_clear(world,actor,movement,route_versions):
				if cursor<movement.path.size() and movement.path[cursor].kind=="support_exit":
					_route_checks.erase(actor_id)
					movement.waiting_reason = "等待支撑设施离位通路恢复"
				else:
					_replan_goal(world,movement)
				continue
		if cursor==0 and current_local==null:
			movement.cursor = _initial_route_cursor(actor,movement.path,world)
			if movement.cursor!=0: _refresh_sensing_cell(world,actor,movement)
		if movement.has("local_move"):
			if not _local_resume(world,actor,movement): continue
			# Rejoining transfers movement back to the original route. Its
			# earlier proof may have expired while the local action was active.
			if not movement.has("local_move"):
				if int(movement.cursor)<movement.path.size() and not _active_route_clear(world,actor,movement,route_versions):
					movement.route_pending=true
					_replan_goal(world,movement,true)
					continue
				_refresh_sensing_cell(world,actor,movement)
		if movement.has("detour"):
			_continue_detour(world,actor,movement)
			if movement.get("route_pending",false): continue
			if movement.has("detour") and int(movement.cursor)>=movement.path.size(): continue
			if not movement.has("detour"): _refresh_sensing_cell(world,actor,movement)
		if int(movement.cursor) >= movement.path.size():
			var disembarked: bool = not movement.path.is_empty() and movement.path[-1].kind=="connector"
			if disembarked:
				movement.erase("route_filter")
				movement.erase("lift_pick")
			if (disembarked or not movement.has("convoy")) and not reached_target and not geometry.at(world,actor_id,int(movement.target_floor),movement.target_cell):
				# A restored or shortened path is not proof of arrival. Retain
				# the task and its order, and walk a newly proved remaining route.
				movement.route_pending = true
				_replan_goal(world,movement,true)
				continue
			_complete_move(world,actor_id,movement)
			continue
		var segment: Dictionary = movement.local_move.target if movement.has("local_move") else movement.path[int(movement.cursor)]
		if segment.kind == "connector":
			HospitalTransit.begin(geometry,world,actor,movement,segment)
			continue
		if proof!=null and proof.has("goal_wait"):
			if not route_sources_changed and _keep_goal_wait(world,actor,movement,segment,proof.goal_wait): continue
			proof.erase("goal_wait")
		var result: MotionResult = _move_step(world,actor,movement,segment)
		if result==null: continue
		if result.blocked:
			if segment.kind=="support_exit":
				# The supported actor must finish this exact exit before walking.
				# A mobile blocker can step clear on its own movement budget.
				var body: BodyIndex.Record = geometry._actor_index.record(actor_id)
				yield_walking_blockers(world,int(actor.location.floor_id),body.sweep_from.merge(body.sweep_to),result.blocker_actor_ids,[actor_id])
				continue
			if not movement.has("convoy") and movement.get("members",[actor.id]).size()==1:
				_local_collision(world,actor,movement,result)
				_refresh_sensing_cell(world,actor,movement)
				continue
			if movement.has("detour") and _detour_obstruction(world,actor,movement,result): continue
			if int(movement.blocked_since) < 0:
				movement.blocked_since = world.facts.sim_tick
			_yield(world,actor,movement,result)
	# A blocker that already took its step can take a local intent into the
	# next tick. No walker receives a second step in this boundary.
	for id: String in _retreat_contacts:
		var movement: Dictionary = world.facts.moves.get(id,{})
		_respond_to_retreat(world,world.facts.actors.get(id,{}),movement,_retreat_contacts[id])
	_retreat_contacts.clear()
	# Publish departure from a landing in this same movement boundary, before
	# other services quote transport or save the world. Active rides are untouched.
	space._actor_index.expire_sweeps()

func _finish_queue_approach(world: WorldState, actor: Dictionary, movement: Dictionary) -> void:
	movement.erase("queue_approach")
	var ride: Dictionary=HospitalTransit.journey(movement)
	if ride.is_empty():
		_complete_move(world,actor.id,movement)
		return
	movement.erase("local_move")
	movement.erase("detour")
	movement.path=[ride]
	movement.cursor=0
	movement.blocked_since=-1
	movement.travelled.append(_checkpoint(actor))
	_remove_sensing_cell(actor.id)
	space._actor_index.end_clear_walk(actor.id)
	_route_checks.erase(actor.id)

func _complete_move(world: WorldState, actor_id: String, movement: Dictionary) -> void:
	world.erase("moves",actor_id)
	_remove_sensing_cell(actor_id)
	space._actor_index.end_clear_walk(actor_id)
	_route_checks.erase(actor_id)
	if movement.has("convoy"):
		_unregister_members(movement)
		space._end_convoy(world,movement)
	if space.public_areas!=null: space.public_areas.changed(world)

# Only the last checkpoint counts: every accepted floor segment and completed
# transit appends its actually reached position. A truncated path therefore
# retains its integer neighbor, never the unvisited requested fraction.
func _target_checkpoint_reached(movement: Dictionary) -> bool:
	if movement.has("detour"): return false
	var travelled: Array = movement.get("travelled",[])
	if travelled.is_empty(): return false
	var last: Dictionary = travelled.back()
	return last.get("kind","")=="floor" and int(last.floor_id)==int(movement.target_floor) and ConvoyTrail.point(last.cell)==ConvoyTrail.point(movement.target_cell)

func _step_toward(start: Vector2, target: Vector2, budget: float) -> Vector2:
	var reach: float = budget+POSITION_ROUNDING
	if start.distance_squared_to(target)<=reach*reach: return target
	return start.move_toward(target,budget)

func _move_step(world: WorldState, actor: Dictionary, movement: Dictionary, segment: Dictionary) -> MotionResult:
	if movement.has("convoy"):
		# A partly entered corner is already part of the convoy's real trail.
		var contact: MotionResult = _convoy_turn_contact(world,actor,movement,segment)
		if contact!=null and contact.blocked: return contact
		return _move_convoy(world,actor,movement,segment)
	var hospital_space: HospitalSpace = space
	var floor_id: int = int(actor.location.floor_id)
	var local: bool = movement.has("local_move")
	var target: Vector2 = ConvoyTrail.point(segment.cell)
	var start: Vector2 = ConvoyTrail.point(actor.location.cell)
	var direction: Vector2 = target-start
	var facing: float = atan2(target.x-start.x,target.y-start.y)
	var shape: HospitalSpace.ActorShape = hospital_space._actor_shape(actor,facing)
	var next: Vector2 = _step_toward(start,target,shape.walking_speed*WorldState.TICK_SECONDS)
	if local and segment.kind=="floor":
		var reason: String = _local_sweep_reason(world,actor,floor_id,start,next,target)
		if not reason.is_empty():
			var blocked := MotionResult.new()
			blocked.requested_motion = next-start
			blocked.static_reason = reason
			return blocked
	var index: BodyIndex = hospital_space._actor_index
	var sweep: BodyIndex.Record = index.record(actor.id)
	sweep.sweep_from = sweep.rect
	sweep.sweep_to = shape.rectangle(next)
	var swept: Rect2 = sweep.sweep_from.merge(sweep.sweep_to)
	var nearby: Variant = null
	if not index.walk_is_clear(sweep,swept):
		# Continue through the next cell of the known route. Only a body
		# entering this area, or reaching its end, needs another query.
		var stretch: Rect2 = swept
		var sensor := Rect2()
		if not local and segment.kind=="floor" and (start.x==target.x or start.y==target.y):
			stretch = swept.merge(shape.rectangle(start.move_toward(target,1.0)))
			if not stretch.encloses(swept): stretch = swept
			var forward: Vector2 = index.sensing_directions.get(actor.id,Vector2.ZERO)
			if forward!=Vector2.ZERO and forward==direction.sign(): sensor = BodyIndex.forward_cell(sweep.rect,forward)
		var search: Rect2 = stretch.merge(sensor) if sensor.has_area() and not stretch.encloses(sensor) else stretch
		nearby = index._query(floor_id,search)
		var contact: MotionResult = _walk_contact(world,movement,sweep,swept,stretch,direction,nearby,sensor,next)
		if not local and movement.has("local_move"): return _move_step(world,actor,movement,movement.local_move.target)
		if contact!=null:
			contact.requested_motion = next-start
			return contact
	# Publishing the pose is the successful result. Traffic receives only
	# failed attempts and their actual blockers.
	if not local and movement.blocked_since>=0: movement.blocked_since = -1
	movement.erase("waiting_reason")
	actor.location.cell = [next.x,next.y]
	if movement.has("lift_boarding_call") and next!=start: hospital_space.lift_landings.started_boarding_walk(actor.id)
	hospital_space.record_door_crossing(world,floor_id,sweep.sweep_from,sweep.sweep_to)
	var leaving_support: bool = segment.kind=="support_exit"
	if leaving_support:
		actor.location.height_m = move_toward(float(actor.location.get("height_m",0)),0.0,shape.walking_speed*HospitalSpace.CELL_METERS*WorldState.TICK_SECONDS)
	actor.facing = facing
	index.commit_step(sweep,swept,nearby)
	if hospital_space.public_areas!=null: hospital_space.public_areas.actor_changed(world,actor.id,floor_id,sweep.sweep_from,floor_id,sweep.sweep_to)
	# Only the actual target earns a
	# reached checkpoint. Relative vector tolerance can advance a diagonal
	# stub while it is still farther away than the arrival tolerance.
	if next==target:
		if leaving_support:
			actor.posture = "standing"
			actor.location.height_m = 0.0
			actor.erase("support_facility_id")
			hospital_space._sync_actor(world,actor.id)
			movement.path = []
			movement.cursor = -1
			_queue_route(world,movement)
		movement.travelled.append({"kind":"floor","floor_id":actor.location.floor_id,"cell":segment.cell.duplicate()})
		if not local:
			movement.cursor += 1
			movement.erase("parked_contacts")
			_refresh_sensing_cell(world,actor,movement)
	return null

func _ensure_route_queue(world: WorldState) -> void:
	if _pending_world!=null and _pending_world.get_ref()==world: return
	_pending_world = weakref(world)
	_pending_routes.clear()
	_ready_routes = PlatformRouteQueue.new()
	_delayed_routes = PlatformRouteQueue.new()
	for id: String in world.facts.moves:
		if world.facts.moves[id].get("route_pending",false): _schedule_route(world,world.facts.moves[id])
	space.query_counts.route_dispatch_restores += 1

func _schedule_route(world: WorldState, movement: Dictionary) -> void:
	if is_same(_route_moves,world.facts.moves): _remove_sensing_cell(movement.actor_id)
	_pending_routes[movement.actor_id] = int(movement.request_sequence)
	if int(movement.get("route_retry_tick",0))>world.sim_tick:
		_delayed_routes.push({"id":movement.actor_id,"tick":int(movement.route_retry_tick),"sequence":int(movement.request_sequence)})
	else:
		_ready_routes.push({"id":movement.actor_id,"tick":int(movement.request_sequence)})

func _queue_route(world: WorldState, movement: Dictionary, preserve_order: bool = false) -> void:
	movement.erase("route_failure")
	_ensure_route_queue(world)
	if not preserve_order or not movement.has("request_sequence"):
		if movement.has("lift_boarding_call") or space.lift_landings.queued(movement.actor_id): space.lift_landings.cancel_waiting(world,movement.actor_id)
		world.facts.move_request_next = int(world.facts.get("move_request_next",0))+1
		movement.request_sequence = world.facts.move_request_next
	movement.route_pending = true
	_schedule_route(world,movement)

func _checkpoint(actor: Dictionary) -> Dictionary:
	return {"kind":"floor","floor_id":int(actor.location.floor_id),"cell":actor.location.cell.duplicate()}

func _replan_goal(world: WorldState, movement: Dictionary, preserve_order: bool = false) -> void:
	var call: Dictionary = movement.get("lift_boarding_call",{})
	var boarding_ride: Dictionary = HospitalTransit.journey(movement) if preserve_order and not call.is_empty() else {}
	movement.erase("route_failure")
	movement.erase("route_waypoint")
	movement.erase("detour")
	movement.erase("local_move")
	space._actor_index.end_clear_walk(movement.actor_id)
	_route_checks.erase(movement.actor_id)
	if not boarding_ride.is_empty() and boarding_ride.connector_id==call.connector_id:
		# A local replan keeps the issued entrance as its current destination.
		movement.path = [boarding_ride]
		movement.cursor = 0
		queue_waypoint(world,movement,int(call.floor_id),call.entry_cell,true)
		return
	if not preserve_order:
		_queue_route(world,movement)
	else:
		movement.route_pending=true
		_ensure_route_queue(world)
		_schedule_route(world,movement)

func actor_body_changed(world: WorldState, actor: Dictionary) -> void:
	if _world==null or _world.get_ref()!=world: return
	_refresh_sensing_cell(world,actor,world.facts.moves.get(actor.id,{}))
	var owner: String = _member_owner(world,actor.id)
	var proof: Variant = _route_checks.get(actor.id)
	if proof!=null and proof.has("body") and not space.navigation.route_body_matches(actor,proof.body):
		_route_checks.erase(actor.id)

# The route record owns one prepared current-floor query. It borrows canonical
# static geometry only; live bodies and sweeps stay in contacts.
func _route_geometry(world: WorldState, actor: Dictionary, floor_id: int) -> RouteClearance:
	return _prepared_geometry(world,actor,floor_id).query

func _prepared_geometry(world: WorldState, actor: Dictionary, floor_id: int) -> Dictionary:
	var active: bool=world.facts.moves.has(actor.id)
	var record: Variant=_route_checks.get(actor.id) if active else null
	var prepared: Variant=record.get("geometry") if record!=null else null
	if prepared!=null and prepared.world.get_ref()==world and prepared.cache.get_ref()==space._navigation and int(prepared.floor)==floor_id and int(prepared.revision)==world.geometry_revision and int(prepared.invalidation)==space._navigation.invalidation_revision and space.navigation.route_body_matches(actor,prepared.body):
		return prepared
	var query: RouteClearance=space.navigation.structural_clearance(world,actor,floor_id)
	var body: Array=record.get("body",[]) if record!=null else []
	if not space.navigation.route_body_matches(actor,body): body=space.navigation.route_body_basis(actor)
	prepared={"world":weakref(world),"cache":weakref(space._navigation),"floor":floor_id,"revision":world.geometry_revision,"invalidation":space._navigation.invalidation_revision,"body":body,"query":query}
	if active:
		# A local leg can be restored or continue before the original route
		# is revalidated. It owns geometry without a route proof.
		if record==null:
			record={}
			_route_checks[actor.id]=record
		record.geometry=prepared
	return prepared

func _local_sweep_reason(world: WorldState, actor: Dictionary, floor_id: int, start: Vector2, next: Vector2, target: Vector2) -> String:
	var geometry: Dictionary = _prepared_geometry(world,actor,floor_id)
	var query: RouteClearance = geometry.query
	if start.x==target.x or start.y==target.y:
		if geometry.get("local_target",Vector2.INF)==target:
			var from: Vector2 = geometry.local_start
			if start.clamp(from.min(target),from.max(target))==start: return ""
		if query.sweep_reason(start,target).is_empty():
			geometry.local_start=start
			geometry.local_target=target
			return ""
	# After an edit there can still be room to take the current real step.
	return query.sweep_reason(start,next)

func _active_route_clear(world: WorldState, actor: Dictionary, movement: Dictionary, versions: Dictionary) -> bool:
	if movement.has("convoy"): return _active_convoy_route_clear(world,actor,movement)
	space.query_counts.route_checks += 1
	var sequence: int = int(movement.get("request_sequence",0))
	var existing: Variant = _route_checks.get(actor.id)
	var record: Dictionary = {} if existing==null else existing
	if int(record.get("sequence",-1))!=sequence:
		var path: Array = movement.path
		var cursor: int = int(movement.cursor)
		var route_floor: int = int(actor.location.floor_id) if cursor<path.size() and path[cursor].kind!="connector" else 0
		var ride: Dictionary = HospitalTransit.terminal_ride(path,cursor)
		record = {"sequence":sequence,"floor":route_floor,"version":"","connector_id":str(ride.get("connector_id","")),"connection_basis":null,"body":[]}
	# Collision-index shapes are disposable when a read-only projection changes
	# its indexed world. A route instead owns the actual body facts it proved.
	var validated: bool = not record.body.is_empty()
	var body_changed: bool = validated and not space.navigation.route_body_matches(actor,record.body)
	var ground: int = record.floor
	var ground_version: String = ""
	if ground>0:
		ground_version = versions.get(ground,"")
		if ground_version.is_empty():
			ground_version = space._navigation.floor_static_version(space,world,ground)
			versions[ground] = ground_version
	var floor_changed: bool = record.version!=ground_version
	var connector_id: String = record.connector_id
	var connection_basis: Variant = null
	if not connector_id.is_empty():
		connection_basis = versions.get(connector_id)
		if connection_basis==null:
			var connection: Dictionary = world.facts.connectors.get(connector_id,{})
			if connection.is_empty(): return false
			connection_basis = HospitalTransit.route_basis(connection)
			versions[connector_id] = connection_basis
	var connection_changed: bool = record.connection_basis!=connection_basis
	if validated and not body_changed and not floor_changed and not connection_changed: return true
	space.query_counts.route_revalidations += 1
	# Reasons count checks which actually revalidate. An unproved route counts
	# only as unvalidated; an existing proof can have several changed reasons.
	var reasons: Array[String] = []
	if not validated: reasons.append("unvalidated")
	else:
		if body_changed: reasons.append("body")
		if floor_changed: reasons.append("floor")
		if connection_changed: reasons.append("connection")
	for reason: String in reasons:
		var key: String = "route_revalidation_"+reason
		space.query_counts[key] = int(space.query_counts.get(key,0))+1
	var current: Vector2 = ConvoyTrail.point(actor.location.cell)
	if not _route_segments_clear(world,actor,movement.path,int(movement.cursor),current): return false
	record.body = _route_body_basis(actor)
	record.version = ground_version
	record.connection_basis = connection_basis
	_route_checks[actor.id] = record
	return true

func _route_segments_clear(world: WorldState, actor: Dictionary, path: Array, cursor: int, current: Vector2) -> bool:
	var floor_id: int = int(actor.location.floor_id)
	var query: RouteClearance
	for index: int in range(cursor,path.size()):
		var segment: Dictionary = path[index]
		if segment.kind=="support_exit":
			var departure: RouteClearance = space.navigation.structural_clearance(world,actor,floor_id)
			var exit: Vector2 = Vector2(float(segment.cell[0]),float(segment.cell[1]))
			if not departure.support_exit_reason(space,world,actor,floor_id,current,exit).is_empty(): return false
			current = exit
			continue
		if segment.kind=="connector":
			var connection: Dictionary = world.facts.connectors.get(segment.connector_id,{})
			if connection.is_empty() or int(segment.from)!=floor_id or not space.navigation._can_ride(connection,floor_id,int(segment.to)) or not HospitalTransit.fits(space,world,connection,actor.id,[actor.id]).ok:
				return false
			break
		if int(segment.floor_id)!=floor_id:
			return false
		var target: Vector2 = Vector2(float(segment.cell[0]),float(segment.cell[1]))
		if query==null: query = space.navigation.structural_clearance(world,actor,floor_id)
		if not query.sweep_reason(current,target).is_empty():
			return false
		current = target
	return true

func _route_body_basis(actor: Dictionary) -> Array:
	return space.navigation.route_body_basis(actor)

# Invocation-local original-route iterator. No dynamic failure survives a tick.
func _next_rejoin_candidate(actor: Dictionary, movement: Dictionary) -> Dictionary:
	var search: Dictionary=movement.search
	var index: int=int(search.index)
	if index>=movement.path.size():return {}
	var segment: Dictionary=movement.path[index]
	if segment.kind!="floor" or int(segment.floor_id)!=int(actor.location.floor_id):return {}
	var previous: Vector2=ConvoyTrail.point(search.previous)
	var end: Vector2=ConvoyTrail.point(segment.cell)
	var delta: Vector2=end-previous
	if delta.x!=0.0 and delta.y!=0.0:
		# Exact fractional start/end stubs are original route endpoints, not
		# cardinal compressed segments. Do not invent intermediate cells.
		search.previous=segment.cell.duplicate();search.index=index+1
		return {"cell":segment.cell.duplicate(),"resume":index+1}
	var direction: Vector2=delta.sign()
	var coordinate: float=previous.x if direction.x!=0.0 else previous.y
	var limit: float=end.x if direction.x!=0.0 else end.y
	var sign_step: float=direction.x if direction.x!=0.0 else direction.y
	var next_coordinate: float=floorf(coordinate)+1.0 if sign_step>0.0 else ceilf(coordinate)-1.0
	var point: Vector2=end
	if sign_step!=0.0 and (limit-next_coordinate)*sign_step>0.0:
		point=Vector2(next_coordinate,previous.y) if direction.x!=0.0 else Vector2(previous.x,next_coordinate)
	search.previous=[point.x,point.y]
	if point==end:search.index=index+1
	return {"cell":[point.x,point.y],"resume":index+1 if point==end else index}

func _requested_route_quote(world: WorldState, movement: Dictionary) -> Dictionary:
	var waypoint: Dictionary = movement.get("route_waypoint",{})
	var floor_id: int = int(movement.target_floor) if waypoint.is_empty() else int(waypoint.floor_id)
	var cell: Array = movement.target_cell if waypoint.is_empty() else waypoint.cell
	if not waypoint.is_empty() and movement.has("convoy"):
		var call: Dictionary = movement.get("lift_boarding_call",{})
		if not call.is_empty() and floor_id==int(call.floor_id) and cell==call.entry_cell:
			var connection: Dictionary = world.facts.connectors.get(call.connector_id,{})
			if not connection.is_empty(): return LiftLandingQueue.convoy_boarding_route(space,world,connection,movement)
		return space.navigation.convoy_local_route(world,movement,floor_id,cell)
	if waypoint.is_empty() and not movement.get("floor_only",false):
		var filter: Dictionary = movement.get("route_filter",{}).duplicate()
		var ride: Dictionary = filter.get("ride",{})
		if movement.has("convoy") and not ride.is_empty():
			var connection: Dictionary = world.facts.connectors.get(ride.connector_id,{})
			if connection.is_empty() or not space.navigation._can_ride(connection,int(ride.from),int(ride.to)):
				filter.erase("ride")
				movement.route_filter.erase("ride")
		filter.next_leg = true
		filter.live_ride = true
		return space.route(world,movement.actor_id,floor_id,cell,movement.get("members",[]),{},false,filter)
	var boarding: Dictionary = movement.get("lift_boarding_call",{})
	if not boarding.is_empty() and cell==boarding.entry_cell and floor_id==boarding.floor_id:
		return space.navigation.boarding_floor_route(world,world.facts.actors[movement.actor_id],floor_id,cell,world.facts.connectors[boarding.connector_id])
	return space.navigation.exact_floor_route(world,world.facts.actors[movement.actor_id],floor_id,cell,movement.get("members",[]),{},waypoint.is_empty())

func _dispatch_routes(world: WorldState, present_at_start: int) -> void:
	_ensure_route_queue(world)
	while _delayed_routes.size()>0:
		var due: Dictionary = _delayed_routes.pop()
		if int(due.tick)>world.sim_tick:
			_delayed_routes.push(due)
			break
		if not _pending_routes.has(due.id) or int(_pending_routes[due.id])!=int(due.sequence): continue
		if not world.facts.moves.has(due.id):
			_pending_routes.erase(due.id)
			continue
		var movement: Dictionary = world.facts.moves[due.id]
		if not movement.get("route_pending",false):
			_pending_routes.erase(due.id)
			continue
		if int(movement.get("route_retry_tick",0))<=world.sim_tick:
			_ready_routes.push({"id":due.id,"tick":int(movement.request_sequence)})
	var budget: int = maxi(int(space.content.balance.pathfinding.minimum_actor_requests_per_tick),ceili(float(present_at_start)/float(space.content.balance.pathfinding.actors_per_request)))
	var dispatched: int = 0
	while dispatched<budget and _ready_routes.size()>0:
		space.query_counts.route_dispatch_scans += 1
		var item: Dictionary = _ready_routes.pop()
		var id: String = str(item.id)
		if not _pending_routes.has(id): continue
		if not world.facts.moves.has(id):
			_pending_routes.erase(id)
			continue
		var movement: Dictionary = world.facts.moves[id]
		if not movement.get("route_pending",false):
			_pending_routes.erase(id)
			continue
		if int(item.tick)!=int(movement.get("request_sequence",-1)): continue
		if int(movement.get("route_retry_tick",0))>world.sim_tick: continue
		dispatched += 1
		space.query_counts["route_dispatches"] = int(space.query_counts.get("route_dispatches",0))+1
		_pending_routes.erase(id)
		var waypoint: Dictionary = movement.get("route_waypoint",{})
		var quote: Dictionary = _requested_route_quote(world,movement)
		if not quote.ok:
			if quote.get("status","")=="unsupported":
				movement.route_capability_error=quote.reason
				push_error(quote.reason)
				continue
			movement.waiting_reason = quote.reason
			movement.route_retry_tick = world.sim_tick+int(space.content.balance.movement_courtesy.retry_hard_block_seconds)*10
			_schedule_route(world,movement)
			if quote.get("status","")=="unreachable":
				_remember_failure(world,movement,str(quote.reason))
			else:
				movement.erase("route_failure")
			continue
		movement.path = quote.path
		movement.cursor = 0
		if quote.has("queue_approach"): movement.queue_approach=quote.queue_approach
		if not _accept_static_proof(world,world.facts.actors[id],movement,quote.get("static_proof",{})):
			_route_checks.erase(id)
		if not waypoint.is_empty():
			movement.path.append_array(waypoint.continuation)
			movement.erase("route_waypoint")
		movement.route_pending = false
		movement.erase("route_failure")
		movement.erase("route_capability_error")
		movement.erase("route_retry_tick")
		movement.erase("waiting_reason")
		var ride: Dictionary = HospitalTransit.terminal_ride(movement.path)
		space.lift_landings.check_ride(world,id,ride)
		var actor: Dictionary = world.facts.actors[id]
		_refresh_sensing_cell(world,actor,movement)

# The quote proves the planned walk. A waypoint still needs its continuation checked.
# Live movement still checks actual contacts and the boarding handoff.
func _accept_static_proof(world: WorldState, actor: Dictionary, movement: Dictionary, proof: Dictionary) -> bool:
	if proof.is_empty() or proof.world.get_ref()!=world or movement.has("convoy") or movement.has("detour"): return false
	var floor_id: int = int(proof.floor)
	if actor.location.kind!="floor" or int(actor.location.floor_id)!=floor_id: return false
	var waypoint: Dictionary = movement.get("route_waypoint",{})
	var target_floor: int = int(movement.target_floor if waypoint.is_empty() else waypoint.floor_id)
	var target_cell: Array = movement.target_cell if waypoint.is_empty() else waypoint.cell
	if target_floor!=int(proof.target_floor) or target_cell!=proof.target: return false
	if proof.origin!=Vector2(float(actor.location.cell[0]),float(actor.location.cell[1])) or proof.path!=movement.path or not space.navigation.route_body_matches(actor,proof.body): return false
	if proof.version!=space._navigation.floor_static_version(space,world,floor_id): return false
	var connector_id: String = proof.connector_id
	var connection_basis: Variant = proof.connection_basis
	if not waypoint.is_empty() and not waypoint.continuation.is_empty():
		var continuation: Array = waypoint.continuation
		if not connector_id.is_empty() or not _route_segments_clear(world,actor,continuation,0,ConvoyTrail.point(target_cell)): return false
		var ride: Dictionary = HospitalTransit.terminal_ride(continuation)
		if not ride.is_empty():
			connector_id = ride.connector_id
			connection_basis = HospitalTransit.route_basis(world.facts.connectors[connector_id])
	elif not connector_id.is_empty():
		var connection: Dictionary = world.facts.connectors.get(connector_id,{})
		if connection.is_empty() or HospitalTransit.route_basis(connection)!=connection_basis: return false
	_route_checks[actor.id] = {"sequence":int(movement.get("request_sequence",0)),"floor":floor_id,"version":proof.version,"connector_id":connector_id,"connection_basis":connection_basis,"body":proof.body.duplicate()}
	space.query_counts["route_proof_handoffs"] = int(space.query_counts.get("route_proof_handoffs",0))+1
	return true

func _initial_route_cursor(actor: Dictionary, path: Array, world: WorldState = null) -> int:
	if path.size()<2 or path[0].kind!="floor" or path[1].kind!="floor" or int(path[0].floor_id)!=int(actor.location.floor_id) or int(path[1].floor_id)!=int(actor.location.floor_id):
		return 0
	var actual: Vector2 = Vector2(float(actor.location.cell[0]),float(actor.location.cell[1]))
	var first: Vector2 = Vector2(float(path[0].cell[0]),float(path[0].cell[1]))
	var next: Vector2 = Vector2(float(path[1].cell[0]),float(path[1].cell[1]))
	# A retreat can begin between these cells. Returning to the rounded start
	# would move toward the body being yielded to before moving away from it.
	# Near-collinear starts retain forward travel, but a point still on the
	# perpendicular incoming leg has zero forward projection. A triangle
	# tolerance alone must not skip that unfinished corner or either endpoint.
	var dx: float = float(next.x)-float(first.x)
	var dy: float = float(next.y)-float(first.y)
	var projection: float = (float(actual.x)-float(first.x))*dx+(float(actual.y)-float(first.y))*dy
	if actual!=first and projection>0.0 and projection<=dx*dx+dy*dy and absf(actual.distance_to(first)+actual.distance_to(next)-first.distance_to(next))<0.001:
		# An off-line shortcut is not the proved route segment. Preserve the
		# established near-collinear start only when its entire remaining segment is
		# structurally clear. Exact collinear starts need no additional query.
		var cross: float = (float(actual.x)-float(first.x))*dy-(float(actual.y)-float(first.y))*dx
		if cross!=0.0:
			if world==null: return 0
			var movement: Dictionary = world.facts.moves.get(actor.id,{})
			var proxy: Dictionary = ConvoyTrail.proxy(world,movement) if movement.has("convoy") else actor
			var shift: Vector2 = Vector2.ONE*float(movement.convoy.shift) if movement.has("convoy") else Vector2.ZERO
			var query: RouteClearance = space.navigation.structural_clearance(world,proxy,int(actor.location.floor_id))
			if not query.sweep_reason(actual+shift,next+shift).is_empty(): return 0
		return 1
	return 0

func queue_waypoint(world: WorldState, movement: Dictionary, floor_id: int, cell: Array, transit_owned: bool = false) -> void:
	var remaining: Array = movement.path.slice(int(movement.cursor))
	movement.route_waypoint = {"floor_id":floor_id,"cell":cell.duplicate(),"continuation":remaining}
	# A temporary stop belongs to the original journey, not a new request.
	_queue_route(world,movement,true)

func _local_goal_occupied(world: WorldState, actor: Dictionary, movement: Dictionary, contact: MotionResult) -> bool:
	if contact.blocker_actor_ids.is_empty(): return false
	var floor_id: int = int(actor.location.floor_id)
	var index: BodyIndex = space._actor_index
	var posture: String = actor.get("posture","standing")
	var end: int = _floor_leg_end(movement,floor_id)
	if end<0 or end>=movement.path.size(): return false
	var target: Dictionary = movement.path[end]
	if target.kind!="floor" or int(target.floor_id)!=floor_id: return false
	var origin: Vector2 = Vector2(float(target.cell[0]),float(target.cell[1]))
	if movement.has("convoy"):
		# The leader's fixed proxy is required at the destination on every
		# approach. Followers have path-derived positions, not fixed offsets.
		var rectangle: Rect2 = Rect2(origin+Vector2.ONE*float(movement.convoy.shift),Vector2.ONE*int(movement.convoy.size))
		if space._actor_index.intersects(floor_id,rectangle,actor.id,movement.members):
			space.query_counts["local_goal_occupied_waits"] = int(space.query_counts.get("local_goal_occupied_waits",0))+1
			return true
		return false
	if posture=="lying": return false
	var dimensions: Dictionary = space.body(actor)
	var width: Variant = dimensions.get("width_m")
	var depth: Variant = dimensions.get("depth_m")
	if not (width is float or width is int) or not (depth is float or depth is int): return false
	if not is_finite(float(width)) or not is_finite(float(depth)) or float(width)<=0.0 or float(depth)<=0.0: return false
	var side: float = minf(float(width),float(depth))/HospitalSpace.CELL_METERS
	var center: Vector2 = space._actor_rect(actor,origin).get_center()
	var unavoidable := Rect2(center-Vector2.ONE*side*0.5,Vector2.ONE*side)
	# Every upright facing's collision AABB contains this centered square.
	# Current-facing corners alone do not prove an alternative approach blocked.
	# An actual collision triggered this decision. A different current body
	# may occupy the destination; every detour would still meet it there.
	# The current body index excludes past sweeps and member-to-member gaps.
	var occupants: Array[String] = index.candidates(floor_id,unavoidable,[actor.id])
	if occupants.is_empty(): return false
	var proof: Variant = _route_checks.get(actor.id)
	if proof!=null and contact.blocker_actor_ids.size()==1:
		var blocker_id: String = contact.blocker_actor_ids[0]
		var blocker: BodyIndex.Record = index.record(blocker_id)
		var body: BodyIndex.Record = index.record(actor.id)
		var segment: Dictionary = movement.local_move.target if movement.has("local_move") else movement.path[int(movement.cursor)]
		if (segment.kind=="floor" and blocker!=null and blocker.regions.is_empty() and not index._sweeps.has(blocker_id)
				and body!=null and body.sweep_from==body.rect and body.sweep_to.has_area()):
			proof.goal_wait={"floor":floor_id,"path":movement.path,"cursor":movement.cursor,"segment":segment,
				"cell":ConvoyTrail.point(actor.location.cell),"facing":actor.facing,"posture":posture,
				"species":actor.species_id,"binding":actor.get("body_binding_id",""),
				"blocker":blocker_id,"blocker_rect":blocker.rect,"bounds":body.sweep_from.merge(body.sweep_to),
				"occupant":occupants[0],"area":unavoidable}
	space.query_counts["local_goal_occupied_waits"] = int(space.query_counts.get("local_goal_occupied_waits",0))+1
	return true

func _keep_goal_wait(world: WorldState, actor: Dictionary, movement: Dictionary, segment: Dictionary, wait: Dictionary) -> bool:
	if (not is_same(wait.path,movement.path) or wait.cursor!=movement.cursor or not is_same(wait.segment,segment) or wait.floor!=actor.location.floor_id
			or wait.cell!=ConvoyTrail.point(actor.location.cell) or wait.facing!=actor.facing or wait.posture!=actor.get("posture","standing")
			or wait.species!=actor.species_id or wait.binding!=actor.get("body_binding_id","")):
		return false
	var index: BodyIndex = space._actor_index
	var blocker: BodyIndex.Record = index.record(wait.blocker)
	if (blocker==null or blocker.floor_id!=wait.floor or blocker.boundary!=index._boundary or blocker.rect!=wait.blocker_rect
			or not blocker.regions.is_empty() or index._sweeps.has(wait.blocker) or not _contact_move_owner(world,wait.blocker).is_empty()):
		return false
	if wait.occupant==wait.blocker:
		if not blocker.rect.intersects(wait.area,false): return false
	elif not index.overlaps(wait.occupant,wait.floor,wait.area): return false
	# The same fixed body still blocks this sweep. Any new contact may need
	# the ordinary traffic response, even if the destination remains occupied.
	for id: String in index._query(wait.floor,wait.bounds):
		if id!=actor.id and id!=wait.blocker and index.contact_overlaps(id,wait.floor,wait.bounds): return false
	space.query_counts["local_goal_occupied_waits"] = int(space.query_counts.get("local_goal_occupied_waits",0))+1
	return true

func _floor_leg_end(movement: Dictionary, floor_id: int) -> int:
	var end: int = int(movement.cursor)
	while end>=0 and end+1<movement.path.size() and movement.path[end+1].kind=="floor" and int(movement.path[end+1].floor_id)==floor_id:
		end += 1
	return end

func _remove_sensing_cell(id: String) -> void:
	if not _sensing_directions.erase(id): return
	var index: BodyIndex = space._actor_index
	if is_same(index.sensing_directions,_sensing_directions): index.sensing_direction_changed(id)

func _refresh_sensing_cell(world: WorldState, actor: Dictionary, movement: Dictionary) -> void:
	if not is_same(_route_moves,world.facts.moves): return
	var id: String = actor.id
	if _can_start_half_pass(world,actor,movement):
		var target: Vector2 = ConvoyTrail.point(movement.path[int(movement.cursor)].cell)
		var forward: Vector2 = (target-ConvoyTrail.point(actor.location.cell)).sign()
		if absf(forward.x)+absf(forward.y)==1.0:
			if _sensing_directions.get(id,Vector2.ZERO)!=forward:
				_sensing_directions[id] = forward
				var index: BodyIndex = space._actor_index
				if is_same(index.sensing_directions,_sensing_directions): index.sensing_direction_changed(id)
			return
	_remove_sensing_cell(id)

func _plan_half_pass(world: WorldState, actor: Dictionary, movement: Dictionary, forward: Vector2, sensor: Rect2, contacts: Array) -> bool:
	if not _can_start_half_pass(world,actor,movement): return false
	var index: BodyIndex = space._actor_index
	var floor_id: int = int(actor.location.floor_id)
	var last_peer: String = movement.get("sensed_peer","")
	if not last_peer.is_empty():
		if _opposing_cell_intersects(index,last_peer,floor_id,forward,sensor): return false
		movement.erase("sensed_peer")
		var previous: Dictionary = world.facts.moves.get(last_peer,{})
		if previous.get("sensed_peer","")==actor.id: previous.erase("sensed_peer")
	var start: Vector2 = ConvoyTrail.point(actor.location.cell)
	for id: String in contacts:
		var other_move: Variant = world.facts.moves.get(id)
		if other_move==null or other_move.get("sensed_peer","")==actor.id: continue
		var other: Dictionary = world.facts.actors[id]
		if not _can_start_half_pass(world,other,other_move) or other.location.floor_id!=floor_id: continue
		var other_start: Vector2 = ConvoyTrail.point(other.location.cell)
		var other_goal: Vector2 = ConvoyTrail.point(other_move.path[int(other_move.cursor)].cell)
		var gap: float = (other_start-start).dot(forward)
		if gap<=0.0 or (other_goal-other_start).sign()!=-forward: continue
		var offset := Vector2(-forward.y,forward.x)*0.5
		_set_half_pass_target(actor,movement,offset,gap)
		_set_half_pass_target(other,other_move,-offset,gap)
		movement.sensed_peer = id
		other_move.sensed_peer = actor.id
		_remove_sensing_cell(actor.id)
		_remove_sensing_cell(id)
		return true
	return false

func _opposing_cell_intersects(index: BodyIndex, peer_id: String, floor_id: int, forward: Vector2, sensor: Rect2) -> bool:
	var body: BodyIndex.Record = index.record(peer_id)
	return (body!=null and body.floor_id==floor_id and body.boundary==index._boundary
		and sensor.intersects(BodyIndex.forward_cell(body.rect,-forward),false))

func _can_start_half_pass(world: WorldState, actor: Dictionary, movement: Dictionary) -> bool:
	return (not movement.has("local_move") and not movement.has("detour") and not movement.has("route_waypoint")
		and not movement.has("lift_boarding_call") and not space.lift_landings.queued(actor.id)
		and _local_movable(world,actor,movement))

func _set_half_pass_target(actor: Dictionary, movement: Dictionary, offset: Vector2, distance: float) -> void:
	var start: Vector2 = ConvoyTrail.point(actor.location.cell)
	var goal: Vector2 = ConvoyTrail.point(movement.path[int(movement.cursor)].cell)
	var rejoin: Vector2 = start.move_toward(goal,distance)
	movement.local_move = {"origin":actor.location.cell.duplicate(),"target":_floor_point(actor,start+offset),
		"rejoin":{"index":int(movement.cursor),"cell":[rejoin.x,rejoin.y]}}

func _ordinary_pedestrian(world: WorldState, id: String, journey: Dictionary) -> bool:
	var actor: Dictionary = world.facts.actors[id]
	return (actor.location.kind=="floor" and actor.posture=="standing" and not actor.has("support_facility_id")
		and not journey.has("convoy") and not journey.has("lift_boarding_call") and not journey.has("queue_approach")
		and not space.lift_landings.queued(id) and _member_owner(world,id).is_empty())

func _in_passing_lane(actor: Dictionary, movement: Dictionary, right: Vector2) -> bool:
	var local: Dictionary = movement.get("local_move",{})
	if not local.has("rejoin"): return false
	var offset := ConvoyTrail.point(actor.location.cell)-ConvoyTrail.point(local.origin)
	return is_equal_approx(offset.dot(right),0.5)

func _walk_contact(world: WorldState, movement: Dictionary, step: BodyIndex.Record, bounds: Rect2, stretch: Rect2, direction: Vector2, nearby: Array, sensor: Rect2, next: Vector2) -> MotionResult:
	var index: BodyIndex = space._actor_index
	var blocked: MotionResult
	var candidates: int = 0
	var prefix: Rect2 = stretch if stretch!=bounds else Rect2()
	var forward: Vector2 = direction.sign() if sensor.has_area() else Vector2.ZERO
	var contacts: Array[String] = []
	for id: String in nearby:
		if id==step.id: continue
		# One tree hit can contain two objects. Each uses its own intersection
		# and reaches its own branch even when both belong to the same actor.
		if forward!=Vector2.ZERO and index.sensing_overlaps(id,step.floor_id,sensor,-forward): contacts.append(id)
		if index.contact_overlaps(id,step.floor_id,bounds):
			candidates += 1
			if index.hits_sweep(id,step):
				var right := Vector2(-signf(direction.y),signf(direction.x))
				var other_move: Dictionary = world.facts.moves.get(id,{})
				var passing_peer: bool = movement.get("sensed_peer","")==id
				var arriving: bool = step.floor_id==movement.target_floor and next==ConvoyTrail.point(movement.target_cell)
				var brushes_shoulders := false
				if ((not arriving or not step.sweep_to.intersects(index.rectangle(id),false))
					and _ordinary_pedestrian(world,step.id,movement) and _ordinary_pedestrian(world,id,other_move)):
					var alongside: bool = right.length_squared()==1.0 and (passing_peer or other_move.is_empty())
					var both_aside: bool = (alongside and passing_peer and other_move.get("sensed_peer","")==step.id
						and _in_passing_lane(world.facts.actors[step.id],movement,right)
						and _in_passing_lane(world.facts.actors[id],other_move,-right))
					var shoulder := right.abs() if alongside and not arriving else Vector2.ZERO
					brushes_shoulders = both_aside or not index.hits_sweep(id,step,shoulder,true)
				if not brushes_shoulders:
					if blocked==null: blocked = MotionResult.new()
					blocked.blocker_actor_ids.append(id)
		if prefix.has_area(): prefix = index.clip_walk(id,step.floor_id,prefix,direction)
	if forward!=Vector2.ZERO and (not contacts.is_empty() or movement.has("sensed_peer")):
		if contacts.size()>1: contacts.sort()
		if _plan_half_pass(world,world.facts.actors[step.id],movement,forward,sensor,contacts): return null
	if blocked==null and prefix!=bounds and prefix.encloses(bounds): index.follow_clear_walk(step,prefix)
	if candidates>0: space.query_counts.movement_candidates += candidates
	if blocked!=null and blocked.blocker_actor_ids.size()>1: blocked.blocker_actor_ids.sort()
	return blocked

func _movement_contacts(world: WorldState, actor_id: String, floor_id: int, broad: Rect2, sweeps: Array[BodyIndex.Record], members: Array, result: MotionResult, queries: Dictionary = {}, parting: bool = false) -> void:
	# Installing the first region prepares the index for this frozen search.
	var hospital_space: HospitalSpace = space
	if not queries.has("last"): hospital_space._ensure_actor_index(world)
	var index: BodyIndex = hospital_space._actor_index
	var cached: Dictionary = _return_contact_region(floor_id,broad,members,queries) if queries.has("regions") else {}
	var ids: Array = []
	if cached.is_empty():
		ids = index.contact_candidates(floor_id,broad,members)
	else:
		# The enclosing box only supplies complete candidates. Reapply the
		# original strict overlap before the original exact sweep predicates.
		for id: String in cached.ids:
			if index.contact_overlaps(id,floor_id,broad): ids.append(id)
	hospital_space.query_counts.movement_candidates += ids.size()
	# The cached region is complete before narrow-phase first-hit exits.
	# Ordinary movement still retains all contacts; actor IDs confer no priority.
	for id: String in ids:
		for sweep: BodyIndex.Record in sweeps:
			if index.hits_sweep(id,sweep):
				if (parting and _ordinary_pedestrian(world,actor_id,world.facts.moves.get(actor_id,{}))
					and _ordinary_pedestrian(world,id,world.facts.moves.get(id,{})) and not index.hits_sweep(id,sweep,Vector2.ZERO,true)):
					continue
				result.blocker_actor_ids.append(id)
				if result.first_contact_only: return
				break

# The return-search owner creates this memo before any trial and discards it
# before a real move. Floor, members, bodies and accepted
# sweeps stay fixed in that synchronous search. Region size affects reuse only.
func _return_contact_region(floor_id: int, broad: Rect2, members: Array, queries: Dictionary) -> Dictionary:
	if queries.has("last") and (queries.last.bounds as Rect2).encloses(broad): return queries.last
	var low: Vector2 = (broad.position/RETURN_CONTACT_REGION_CELLS).floor()*RETURN_CONTACT_REGION_CELLS
	var high: Vector2 = (broad.end/RETURN_CONTACT_REGION_CELLS).ceil()*RETURN_CONTACT_REGION_CELLS
	var region: Rect2 = Rect2(low,high-low)
	if not region.encloses(broad): return {}
	if not queries.regions.has(region):
		# Bound memo entries only; never truncate candidates or the legal search.
		queries.regions[region] = {"bounds":region,"ids":space._actor_index.contact_candidates(floor_id,region,members)}
		space.query_counts["return_contact_regions_built"] = int(space.query_counts.get("return_contact_regions_built",0))+1
	queries.last = queries.regions[region]
	return queries.last

func _contact_move_owner(world: WorldState, id: String) -> String:
	# A queued or parked body can still own a journey without walking.
	var owner: String = id
	var journey: Variant = world.facts.moves.get(id)
	if journey==null:
		owner = _member_owner(world,id)
		if owner.is_empty(): return ""
		journey = world.facts.moves[owner]
	var actor: Dictionary = world.facts.actors[owner]
	if not _local_floor_segment(actor,journey) or _at_corridor_side(actor,journey.get("local_move",{})): return ""
	return owner

func _movement_owners(world: WorldState, blocker_actor_ids: Array[String]) -> Array:
	if blocker_actor_ids.is_empty(): return []
	var found: Dictionary = {}
	for id: String in blocker_actor_ids:
		var owner: String = _contact_move_owner(world,id)
		if not owner.is_empty(): found[owner] = true
	var result: Array = found.keys()
	result.sort()
	return result

# Traffic changes only the short local prefix. The approved route and its
# request order remain intact, and no actor gains a right of way.
func _yield(world: WorldState, actor: Dictionary, movement: Dictionary, result: MotionResult) -> void:
	if movement.has("detour"): return
	var owners: Array = _movement_owners(world,result.blocker_actor_ids)
	# A stationary occupied destination waits. Two active journeys may need
	# to pass even when each destination is the other's present position.
	if owners.is_empty() and _local_goal_occupied(world,actor,movement,result): return
	for owner: String in owners:
		# One actually obstructed actor is already making room. The other
		# still attempts its own real step every tick, without an endpoint lock.
		if owner!=actor.id and world.facts.moves[owner].has("detour"):
			var other: Dictionary = world.facts.moves[owner]
			# Do not start a second passing manoeuvre while the first is
			# actually under way. A finished local prefix which cannot return
			# is a new obstruction, not a permanent right to block everyone.
			if int(other.cursor)<other.path.size():
				var other_actor: Dictionary = world.facts.actors[owner]
				var point: Dictionary = other.path[int(other.cursor)]
				if point.kind=="floor" and other_actor.location.kind=="floor" and int(point.floor_id)==int(other_actor.location.floor_id):
					var origin: Vector2 = ConvoyTrail.point(other_actor.location.cell)
					var next: Vector2 = _step_toward(origin,ConvoyTrail.point(point.cell),space.walking_speed(other_actor)*WorldState.TICK_SECONDS)
					# An intention blocked by a third body is not a passage right.
					# Keep one-sided avoidance while its actual next step is clear.
					if _detour_path_clear(world,other_actor,other,[_floor_point(other_actor,next)]): return
	_start_detour(world,actor,movement)
	if owners.is_empty() and movement.has("detour") and movement.target_floor==actor.location.floor_id:
		movement.detour.parked = result.blocker_actor_ids.duplicate()


# This is a current local occupancy probe, not a future journey permission.
# One fixed leader envelope covers at most one body width of the new leg.
# Every actual 0.1-second step still performs the normal exact front sweep.
func _convoy_turn_contact(world: WorldState, actor: Dictionary, movement: Dictionary, segment: Dictionary) -> MotionResult:
	if not movement.has("convoy") or movement.members.size()<2 or movement.convoy.points.size()<2: return null
	var points: Array = movement.convoy.points
	var start: Vector2 = ConvoyTrail.point(actor.location.cell)
	var delta: Vector2 = ConvoyTrail.point(segment.cell)-start
	var incoming: Vector2 = start-ConvoyTrail.point(points[-2])
	if delta.length()<0.001 or absf(incoming.normalized().dot(delta.normalized()))>0.001: return null
	var end: Vector2 = start.move_toward(ConvoyTrail.point(segment.cell),float(movement.convoy.size))
	var shift: Vector2 = Vector2.ONE*float(movement.convoy.shift)
	var sweep: BodyIndex.Record = BodyIndex.Record.new()
	sweep.id = actor.id
	sweep.sweep_from = Rect2(start+shift,Vector2.ONE*int(movement.convoy.size))
	sweep.sweep_to = Rect2(end+shift,Vector2.ONE*int(movement.convoy.size))
	var sweeps: Array[BodyIndex.Record] = [sweep]
	var result: MotionResult = MotionResult.new()
	result.requested_motion = end-start
	_movement_contacts(world,actor.id,int(actor.location.floor_id),sweep.sweep_from.merge(sweep.sweep_to),sweeps,movement.members,result)
	space.query_counts["convoy_turn_probes"] = int(space.query_counts.get("convoy_turn_probes",0))+1
	return result

# Only the continuous trail since the last actual floor arrival is a local
# retreat. An earlier visit to the same floor across transit is not adjacent.
func _local_travelled(movement: Dictionary, floor_id: int) -> Array:
	var result: Array=[]
	for index: int in range(movement.travelled.size()-1,-1,-1):
		var past: Dictionary=movement.travelled[index]
		if int(past.floor_id)!=floor_id: break
		result.append(past.duplicate(true))
	result.reverse()
	return result

# Single-person movement owns one original route and one local target.
# Temporary moves never replace its route or advance its route cursor.
# A side step uses one candidate set for both swept parts of the straight leg.
# Keep the first facing change distinct from the remaining translation.
func _local_path_clear(world: WorldState, actor: Dictionary, target: Vector2, query: RouteClearance = null) -> bool:
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	if origin==target: return true
	if origin.x!=target.x and origin.y!=target.y: return false
	var floor_id: int = int(actor.location.floor_id)
	if query==null: query=_route_geometry(world,actor,floor_id)
	if not query.sweep_reason(origin,target).is_empty(): return false
	var facing: float = atan2(target.x-origin.x,target.y-origin.y)
	var first: Vector2 = _step_toward(origin,target,space.walking_speed(actor)*WorldState.TICK_SECONDS)
	var sweep: BodyIndex.Record = BodyIndex.Record.new()
	sweep.sweep_from = space._actor_rect(actor,origin)
	sweep.sweep_to = space._actor_rect(actor,first if first!=origin else target,facing)
	var sweeps: Array[BodyIndex.Record] = [sweep]
	var bounds: Rect2 = sweep.sweep_from.merge(sweep.sweep_to)
	if first!=origin and first!=target:
		var remaining: BodyIndex.Record = BodyIndex.Record.new()
		remaining.sweep_from = sweep.sweep_to
		remaining.sweep_to = space._actor_rect(actor,target,facing)
		sweeps.append(remaining)
		bounds = bounds.merge(remaining.sweep_to)
	var result: MotionResult = MotionResult.new()
	result.first_contact_only = true
	_movement_contacts(world,actor.id,floor_id,bounds,sweeps,[actor.id],result,{},true)
	return not result.blocked

# Local motion owns only a current same-floor walking segment. Transit,
# support departure, pending routes and exhausted paths retain their owner.
func _local_floor_segment(actor: Dictionary, movement: Dictionary) -> bool:
	if actor.get("location",{}).get("kind")!="floor" or movement.get("route_pending",false): return false
	var cursor: int=int(movement.get("cursor",-1))
	var path: Array=movement.get("path",[])
	if cursor<0 or cursor>=path.size(): return false
	var point: Dictionary=path[cursor]
	return point.get("kind")=="floor" and point.get("floor_id")==actor.location.floor_id

func _local_movable(world:WorldState,actor:Dictionary,journey:Dictionary)->bool:
	if actor.is_empty(): return false
	if not _local_floor_segment(actor,journey) or journey.has("convoy") or journey.get("members",[actor.id]).size()!=1 or actor.get("posture")!="standing": return false
	# The existing ground journey owns this walking body. Duties still own
	# their commitments and safe release; they do not make its walk a fixed post.
	return not _at_corridor_side(actor,journey.get("local_move",{}))

func _at_corridor_side(actor: Dictionary, local: Dictionary) -> bool:
	return local.has("corridor") and not local.get("retreat",false) and actor.location.cell==local.target.cell

func _local_choose(world: WorldState, actor: Dictionary, movement: Dictionary, motion: Vector2) -> bool:
	return _local_choose_options(world,actor,movement,motion,[])

func _respond_to_retreat(world: WorldState, actor: Dictionary, movement: Dictionary, contact: Vector2) -> void:
	if not _local_movable(world,actor,movement) or movement.get("local_move",{}).has("corridor"): return
	var segment: Dictionary = movement.local_move.target if movement.has("local_move") else movement.path[int(movement.cursor)]
	var toward: Vector2 = ConvoyTrail.point(segment.cell)-ConvoyTrail.point(actor.location.cell)
	if _local_choose(world,actor,movement,toward if toward!=Vector2.ZERO else contact):
		_refresh_sensing_cell(world,actor,movement)

func yield_walking_blockers(world: WorldState, floor_id: int, sweep: Rect2, blockers: Array[String], members: Array) -> void:
	for id: String in blockers:
		if id in members: continue
		var actor: Dictionary = world.facts.actors[id]
		var movement: Dictionary = world.facts.moves.get(id,{})
		if not _local_movable(world,actor,movement): continue
		if int(actor.location.floor_id)!=floor_id: continue
		var local: Dictionary = movement.get("local_move",{})
		if local.has("corridor"): continue
		var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
		var body: Rect2 = space._actor_rect(actor,origin)
		if not body.intersects(sweep,false): continue
		# Keep an existing step that can already clear this sweep.
		var next: Vector2 = ConvoyTrail.point(local.get("target",movement.path[int(movement.cursor)]).cell)
		var heading: Vector2 = next-origin
		if heading!=Vector2.ZERO and not space._actor_rect(actor,next,atan2(heading.x,heading.y)).intersects(sweep,false) and _local_path_clear(world,actor,next): continue
		var away: Vector2 = body.get_center()-sweep.get_center()
		var x := Vector2.LEFT if away.x<0.0 else Vector2.RIGHT
		var y := Vector2.UP if away.y<0.0 else Vector2.DOWN
		var sides: Array = [x,y,-y,-x] if absf(away.x)>=absf(away.y) else [y,x,-x,-y]
		for side: Vector2 in sides:
			var turned: Rect2 = space._actor_rect(actor,origin,atan2(side.x,side.y))
			var edge: float = maxf(sweep.position.dot(side),sweep.end.dot(side))
			var clearance: float = edge-minf(turned.position.dot(side),turned.end.dot(side))+POSITION_ROUNDING
			var width: float = float(space.clearance(actor))
			if clearance<=0.0 or clearance>width: continue
			var target: Vector2 = origin+side*clearance
			if not _local_path_clear(world,actor,target): continue
			movement.local_move = {"origin":local.get("origin",actor.location.cell).duplicate(),"target":_floor_point(actor,target)}
			_refresh_sensing_cell(world,actor,movement)
			break

func _local_choose_options(world: WorldState, actor: Dictionary, movement: Dictionary, motion: Vector2, fixed: Array, allow_retreat: bool = true) -> bool:
	if motion.length()<0.001 or not _local_floor_segment(actor,movement): return false
	var forward: Vector2 = Vector2(signf(motion.x),0) if absf(motion.x)>=absf(motion.y) else Vector2(0,signf(motion.y))
	var side: Vector2 = Vector2(-forward.y,forward.x)
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	var span: int=space.clearance(actor)
	var query: RouteClearance
	for direction: Vector2 in ([side,-side,-forward] if allow_retreat else [side,-side]):
		var retreat: bool = direction==-forward
		var target: Vector2 = origin+direction*(1.0 if retreat else float(span))
		if query==null: query=_route_geometry(world,actor,int(actor.location.floor_id))
		if retreat:
			var can_retreat: bool = query.sweep_reason(origin,target).is_empty()
			if not fixed.is_empty() and (not can_retreat or movement.get("local_move",{}).has("rejoin")) and _route_past_fixed_contact(world,actor,movement,fixed): return true
			if not can_retreat: continue
		elif not _local_path_clear(world,actor,target,query): continue
		elif not fixed.is_empty() and not _local_side_exit(world,actor,target,forward,query): continue
		var route_origin: Array = movement.get("local_move",{}).get("origin",actor.location.cell).duplicate()
		var rejoin: Dictionary = movement.get("local_move",{}).get("rejoin",{})
		movement.local_move={"target":_floor_point(actor,target),"origin":route_origin}
		if not rejoin.is_empty(): movement.local_move.rejoin=rejoin
		if retreat: movement.local_move.retreat=true
		return true
	return false

func _local_collision(world: WorldState, actor: Dictionary, movement: Dictionary, contact: MotionResult) -> void:
	if not contact.static_reason.is_empty():
		_replan_goal(world,movement,true)
		return
	# As with group courtesy, an actual fixed-body contact may reveal that
	# every local bypass still ends in an occupied destination. Moving
	# contacts retain the ordinary one-sided encounter instead of deadlocking.
	var moving: bool = false
	for id: String in contact.blocker_actor_ids:
		if not _contact_move_owner(world,id).is_empty():
			moving = true
			break
	if not moving and _local_goal_occupied(world,actor,movement,contact): return
	# Keep the real bodies met during this local manoeuvre. Its corners can
	# approach the same person from different directions without rejoining.
	if not moving and _ordinary_pedestrian(world,actor.id,movement):
		var parked: Array = contact.blocker_actor_ids.filter(func(id: String) -> bool: return not world.facts.moves.has(id) and _ordinary_pedestrian(world,id,{}))
		if not parked.is_empty():
			var known: Dictionary = movement.get_or_add("parked_contacts",{})
			for id: String in known.keys():
				var other: Dictionary = world.facts.actors.get(id,{})
				if other.get("location",{}).get("floor_id",-1)!=actor.location.floor_id or world.facts.moves.has(id) or other.location.cell!=known[id].cell: known.erase(id)
			var repeated := false
			for id: String in parked:
				if not known.has(id): known[id] = {"cell":world.facts.actors[id].location.cell.duplicate(),"approaches":[]}
				var approaches: Array = known[id].approaches
				if actor.location.cell in approaches: repeated = true
				else: approaches.append(actor.location.cell.duplicate())
			if repeated and _route_past_fixed_contact(world,actor,movement,known.keys()): return
	# An existing side step has an owner. Let it take its own turn before
	# starting a second manoeuvre. A retreating body may need us to make room.
	var local: Dictionary = movement.get("local_move",{})
	if moving:
		for id: String in contact.blocker_actor_ids:
			var other_local: Dictionary = world.facts.moves.get(id,{}).get("local_move",{})
			if other_local.has("corridor"):
				if local.is_empty() and not _at_corridor_side(world.facts.actors[id],other_local): return
				continue
			# A rejoining walker is moving back into the lane. Someone already
			# there can yield to their real contact instead of waiting in place.
			if other_local.is_empty() or other_local.get("retreat",false) or other_local.has("rejoin"): continue
			if local.is_empty() or (local.has("rejoin") and not local.get("retreat",false)): return
	if local.has("corridor") and not local.get("retreat",false):
		_replan_goal(world,movement,true)
		return
	if moving and not local.get("retreat",false) and _leave_corridor(world,actor,movement,contact): return
	if local.has("rejoin") and not local.get("retreat",false):
		# An invited head can meet the same parked line when rejoining.
		# Take the existing floor path around the real contact before retreating again.
		if movement.has("lift_boarding_call"):
			var parked: Array = contact.blocker_actor_ids.filter(func(id: String) -> bool:
				return space.lift_landings.queued(id) and HospitalTransit.waiting(world,world.facts.moves.get(id,{})))
			if not parked.is_empty() and _route_past_fixed_contact(world,actor,movement,parked): return
		if _local_try_return(world,actor,movement,true,contact.requested_motion): return
	if local.get("retreat",false):
		var start: Vector2 = ConvoyTrail.point(actor.location.cell)
		var before: Rect2 = space._actor_rect(actor,start)
		var heading: float = atan2(contact.requested_motion.x,contact.requested_motion.y)
		var after: Rect2 = space._actor_rect(actor,start+contact.requested_motion,heading)
		var hit_fixed: bool = false
		for id: String in contact.blocker_actor_ids:
			var other: Dictionary = world.facts.actors.get(id,{})
			var journey: Dictionary = world.facts.moves.get(id,{})
			if other.is_empty() or other.location.kind!="floor" or int(other.location.floor_id)!=int(actor.location.floor_id): continue
			var body: Rect2 = space._actor_rect(other,ConvoyTrail.point(other.location.cell))
			if not BodySweep.intersects(before,after,body,body): continue
			if journey.get("route_pending",false): continue
			if not _local_movable(world,other,journey):
				hit_fixed = true
				continue
			# Two retreats may meet. This walker can yield on its own turn.
			if journey.get("local_move",{}).get("retreat",false):
				if not local.has("corridor"): _local_choose(world,actor,movement,contact.requested_motion)
			else:
				_retreat_contacts.get_or_add(id,-contact.requested_motion)
			return
		# A blocked retreat ends at the last real position.
		if hit_fixed: _replan_goal(world,movement,true)
		return
	var fixed: Array = contact.blocker_actor_ids
	if moving:
		fixed = []
		for id: String in contact.blocker_actor_ids:
			var other: Dictionary = world.facts.actors.get(id,{})
			var journey: Dictionary = world.facts.moves.get(id,{})
			if not _local_movable(world,other,journey): fixed.append(id)
	_local_choose_options(world,actor,movement,contact.requested_motion,fixed)

# Two walkers who meet in a single lane can keep their own requests. The
# first to find a shoulder behind it backs out and leaves the shared path.
func _leave_corridor(world: WorldState, actor: Dictionary, movement: Dictionary, contact: MotionResult) -> bool:
	var motion: Vector2 = contact.requested_motion
	if motion.is_zero_approx() or not _local_floor_segment(actor,movement): return false
	var forward := Vector2(signf(motion.x),0) if absf(motion.x)>=absf(motion.y) else Vector2(0,signf(motion.y))
	var side := Vector2(-forward.y,forward.x)*space.clearance(actor)
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	for id: String in contact.blocker_actor_ids:
		var other: Dictionary = world.facts.actors.get(id,{})
		var journey: Dictionary = world.facts.moves.get(id,{})
		if not _local_movable(world,other,journey) or other.location.floor_id!=actor.location.floor_id: continue
		var facing := Vector2(sin(float(other.facing)),cos(float(other.facing)))
		if facing.dot(forward)>-0.5 or (ConvoyTrail.point(other.location.cell)-origin).dot(forward)<=0.0: continue
		var query: RouteClearance = _route_geometry(world,actor,int(actor.location.floor_id))
		if query.sweep_reason(origin,origin+side).is_empty() or query.sweep_reason(origin,origin-side).is_empty(): return false
		var back: Vector2 = origin-forward
		if not query.sweep_reason(origin,back).is_empty(): return false
		movement.local_move = {
			"origin":actor.location.cell.duplicate(), "target":_floor_point(actor,back), "retreat":true,
			"corridor":{"forward":[forward.x,forward.y]},
		}
		return true
	return false

# After an actual fixed-body contact, check only the space immediately
# ahead of the side position. The path back is chosen after arrival.
func _local_side_exit(world: WorldState, actor: Dictionary, side: Vector2, forward: Vector2, query: RouteClearance) -> bool:
	var target: Vector2 = side+forward*space.clearance(actor)
	var sample: Dictionary = actor.duplicate()
	sample.location = actor.location.duplicate()
	sample.location.cell = [side.x,side.y]
	var start: Vector2 = ConvoyTrail.point(actor.location.cell)
	sample.facing = atan2(side.x-start.x,side.y-start.y)
	return _local_path_clear(world,sample,target,query)

func _fixed_contact_regions(world: WorldState, actor: Dictionary, fixed: Array) -> Array[Rect2]:
	var bodies: Array[Rect2] = []
	for id: String in fixed:
		var other: Dictionary = world.facts.actors[id]
		var record: BodyIndex.Record = space._actor_index._records.get(id)
		# Convoys and active lift portals expose their separate actual bodies.
		if record!=null and record.floor_id==int(actor.location.floor_id) and not record.regions.is_empty():
			bodies.append_array(record.regions)
			continue
		if other.location.kind=="floor":
			bodies.append(space._actor_rect(other,ConvoyTrail.point(other.location.cell)))
			continue
		if record==null or record.floor_id!=int(actor.location.floor_id): return []
		bodies.append(record.rect)
	return bodies

# With both side exits blocked, use the normal floor graph around the current
# fixed contact. The same request, landing and remaining floors keep ownership.
func _route_past_fixed_contact(world: WorldState, actor: Dictionary, movement: Dictionary, fixed: Array) -> bool:
	var retry_ticks: int = int(space.content.balance.movement_courtesy.retry_hard_block_seconds)*10
	if int(movement.blocked_since)>=0 and world.sim_tick-int(movement.blocked_since)<retry_ticks: return false
	movement.blocked_since = world.sim_tick
	var floor_id: int = int(actor.location.floor_id)
	var end: int = _floor_leg_end(movement,floor_id)
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	var target: Vector2 = ConvoyTrail.point(movement.path[end].cell)
	var start := Vector2i(origin.round())
	var goal := Vector2i(target.round())
	var query: RouteClearance = _route_geometry(world,actor,floor_id)
	var bodies: Array[Rect2] = _fixed_contact_regions(world,actor,fixed)
	if bodies.is_empty(): return false
	var ordinary_bodies: Dictionary = {}
	if _ordinary_pedestrian(world,actor.id,movement):
		for id: String in fixed:
			if _ordinary_pedestrian(world,id,world.facts.moves.get(id,{})):
				ordinary_bodies[space._actor_index.rectangle(id)] = true
	# The synchronous search keeps the same body for each heading.
	var shapes: Dictionary = {}
	var clear := func(from: Vector2,to: Vector2)->bool:
		var motion: Vector2 = to-from
		var facing: float = atan2(motion.x,motion.y)
		var shape: HospitalSpace.ActorShape = shapes.get(facing)
		if shape==null:
			shape = space._actor_shape(actor,facing)
			shapes[facing] = shape
		var swept: Rect2 = shape.rectangle(from).merge(shape.rectangle(to))
		for body: Rect2 in bodies:
			if not swept.intersects(body,false): continue
			if not ordinary_bodies.has(body) or (to==target and shape.rectangle(to).intersects(body,false)): return false
			var axis := Vector2(absf(signf(motion.y)),absf(signf(motion.x)))
			if axis.length_squared()!=1.0: return false
			var inset := axis*BodySweep.EDGE_BRUSH
			if swept.grow_individual(-inset.x,-inset.y,-inset.x,-inset.y).intersects(body,false): return false
		return true
	if not query.sweep_reason(Vector2(goal),target).is_empty() or not clear.call(Vector2(goal),target): return false
	if not query.sweep_reason(origin,Vector2(start)).is_empty() or not clear.call(origin,Vector2(start)):
		# A contact can stop a walker just short of its rounded cell. The other
		# end of that same grid edge remains a legal start for the detour.
		var cell: Vector2 = Vector2(start)
		if cell.x==origin.x: cell.y = floorf(origin.y) if cell.y>origin.y else ceilf(origin.y)
		elif cell.y==origin.y: cell.x = floorf(origin.x) if cell.x>origin.x else ceilf(origin.x)
		else: return false
		if cell==Vector2(start) or not query.sweep_reason(origin,cell).is_empty() or not clear.call(origin,cell): return false
		start = Vector2i(cell)
	var graph: FloorNavigation = space._navigation.query_graphs(space,world,floor_id,actor,[],{}).graph
	# Only grid edges near these fixed bodies can touch them. Include the
	# full four headed footprints, a unit edge and a margin for rounding.
	var contact_bounds: Rect2 = bodies[0]
	for body: Rect2 in bodies: contact_bounds = contact_bounds.merge(body)
	var padding: float = 0.0
	for direction: Vector2i in FloorNavigation.NEIGHBOURS:
		var facing: float = atan2(direction.x,direction.y)
		var shape: HospitalSpace.ActorShape = space._actor_shape(actor,facing)
		shapes[facing] = shape
		var footprint: Rect2 = shape.rectangle(Vector2.ZERO)
		var extent: Vector2 = footprint.position.abs().max(footprint.end.abs())
		padding = maxf(padding,maxf(extent.x,extent.y))
	var quote: Dictionary = graph.find_path(start,goal,query,clear,[],[],false,false,contact_bounds.grow(ceilf(padding)+2.0))
	if not quote.ok:
		if not graph.find_path(start,goal,query,Callable(),[],[],false,true).ok: return false
		return _clear_blocked_passage(world,actor,movement,fixed,target)
	var path: Array = []
	if origin!=Vector2(start): path.append(_floor_point(actor,Vector2(start)))
	for cell: Array in quote.cells: path.append(_floor_point(actor,ConvoyTrail.point(cell)))
	if target!=Vector2(goal): path.append(movement.path[end])
	if path.is_empty(): return false
	movement.path = path + movement.path.slice(end+1)
	movement.cursor = 0
	movement.erase("local_move")
	_route_checks.erase(actor.id)
	return true

func _clear_blocked_passage(world: WorldState, actor: Dictionary, movement: Dictionary, fixed: Array, destination: Vector2) -> bool:
	if not movement.has("convoy") and not _ordinary_pedestrian(world,actor.id,movement): return false
	var origin := ConvoyTrail.point(actor.location.cell)
	for id: String in fixed:
		if world.facts.moves.has(id) or not _ordinary_pedestrian(world,id,{}): continue
		var other: Dictionary = world.facts.actors[id]
		if not world.facts.staff.get(id,{}).get("active_job_id","").is_empty() or world.clinical_busy_view().staff.has(id): continue
		var visit := world.active_visit_for_actor(id)
		if not visit.is_empty():
			if world.facts.preparations.has(visit.id) or world.facts.tickets.get(visit.get("ticket_id",""),{}).get("service_assigned",false): continue
			if world.facts.sessions.values().any(func(session: Dictionary) -> bool: return session.visit_id==visit.id): continue
		var at := ConvoyTrail.point(other.location.cell)
		var motion := at-origin
		var forward := Vector2(signf(motion.x),0) if absf(motion.x)>=absf(motion.y) else Vector2(0,signf(motion.y))
		if forward==Vector2.ZERO: continue
		var facing := atan2(forward.x,forward.y)
		var goal := space._actor_rect(actor,destination,facing)
		if goal.intersects(space.body_rectangle(other),false): continue
		var path := _passage_exit(world,other,actor,forward,goal)
		if not path.is_empty() and request_floor_path(world,id,path).is_empty():
			world.facts.moves[id].passage_clearance = true
			return true
	return false

# A person in the narrow stretch may need to walk to the next alcove first.
func _passage_exit(world: WorldState, other: Dictionary, walker: Dictionary, forward: Vector2, goal: Rect2) -> Array:
	var sample := other.duplicate()
	sample.location = other.location.duplicate()
	var at := ConvoyTrail.point(other.location.cell)
	var origin := at
	var side := Vector2(-forward.y,forward.x)
	var facing := atan2(forward.x,forward.y)
	var query := _route_geometry(world,other,int(other.location.floor_id))
	while true:
		var lane := space._actor_rect(walker,at,facing)
		for heading: Vector2 in [side,-side]:
			var footprint := space._actor_rect(other,at,atan2(heading.x,heading.y))
			var distance := maxf(lane.position.dot(heading),lane.end.dot(heading))-minf(footprint.position.dot(heading),footprint.end.dot(heading))
			var point := at+heading*maxf(1.0,ceilf(distance))
			var standing := Rect2(footprint.position+point-at,footprint.size)
			if standing.intersects(goal,false) or not _local_path_clear(world,sample,point,query): continue
			var path: Array = [] if at==origin else [_floor_point(other,at)]
			path.append(_floor_point(other,point))
			return path
		if not _local_path_clear(world,sample,at+forward,query): break
		at += forward
		sample.location.cell = [at.x,at.y]
		sample.facing = facing
	return []

func _local_resume(world: WorldState, actor: Dictionary, movement: Dictionary) -> bool:
	var local: Dictionary = movement.local_move
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	if local.has("corridor"):
		if origin!=ConvoyTrail.point(local.target.cell): return true
		if local.get("retreat",false):
			var forward: Vector2 = ConvoyTrail.point(local.corridor.forward)
			var side := Vector2(-forward.y,forward.x)*space.clearance(actor)
			var floor_id: int = int(actor.location.floor_id)
			var query: RouteClearance = _route_geometry(world,actor,floor_id)
			for offset: Vector2 in [side,-side]:
				var shoulder: Vector2 = origin+offset
				if not query.sweep_reason(origin,shoulder).is_empty(): continue
				var body: Rect2 = space._actor_rect(actor,shoulder,atan2(offset.x,offset.y))
				if not space._dynamic_clear(world,actor.id,floor_id,body,[],false,true): continue
				local.corridor.exit = [origin.x,origin.y]
				local.erase("retreat")
				local.target = _floor_point(actor,shoulder)
				return true
			var back: Vector2 = origin-forward
			if query.sweep_reason(origin,back).is_empty():
				local.target = _floor_point(actor,back)
				return true
			_replan_goal(world,movement,true)
			return false
		var exit: Vector2 = ConvoyTrail.point(local.corridor.exit)
		var from: Vector2 = ConvoyTrail.point(local.origin)
		var facing: float = atan2(from.x-exit.x,from.y-exit.y)
		var lane: Rect2 = space._actor_rect(actor,exit,facing).merge(space._actor_rect(actor,from,facing))
		if not space._dynamic_clear(world,actor.id,int(actor.location.floor_id),lane,[],false,true):
			movement.waiting_reason="等待实际走廊通路空出"
			return false
		_replan_goal(world,movement,true)
		return false
	if local.has("rejoin") and origin==ConvoyTrail.point(local.rejoin.cell):
		var cell: Vector2 = ConvoyTrail.point(local.rejoin.cell)
		var index: int = int(local.rejoin.index)
		movement.cursor=index+1 if cell==ConvoyTrail.point(movement.path[index].cell) else index
		movement.erase("local_move")
		_route_checks.erase(actor.id)
		return true
	if origin!=ConvoyTrail.point(local.target.cell): return true
	# A completed local leg may itself reach the current original waypoint.
	if not local.has("rejoin") and _local_floor_segment(actor,movement) and origin==ConvoyTrail.point(movement.path[int(movement.cursor)].cell):
		movement.cursor=int(movement.cursor)+1
		movement.erase("local_move")
		_route_checks.erase(actor.id)
		return true
	if local.get("retreat",false):
		var away := Vector2(sin(float(actor.facing)),cos(float(actor.facing)))
		if _local_choose_options(world,actor,movement,-away,[],false): return true
		local.erase("retreat")
	if _local_try_return(world,actor,movement): return true
	_replan_goal(world,movement,true)
	return false

# One current original-route target. Static geometry selects its connector;
# only an actual blocked move advances the attempted target, never the route.
func _local_try_return(world: WorldState, actor: Dictionary, movement: Dictionary, advance: bool = false, blocked_motion: Vector2 = Vector2.ZERO) -> bool:
	var local:Dictionary=movement.local_move
	var query:RouteClearance=_route_geometry(world,actor,int(actor.location.floor_id))
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	var reach: float = 2.0*space.clearance(actor)
	var previous: Array=local.origin
	var index: int=int(movement.cursor)
	if local.has("rejoin"):
		var point: Vector2=ConvoyTrail.point(local.rejoin.cell)
		index=int(local.rejoin.index)
		if not advance:
			var offset: Vector2 = (point-origin).abs()
			if maxf(offset.x,offset.y)<=reach and _local_return(world,actor,movement,query,index,point,blocked_motion): return true
			# The attempted point earned no route progress. After an actual
			# side/retreat, earlier unearned points can be connectable again.
			index=int(movement.cursor)
		else:
			previous=local.rejoin.cell
			if point==ConvoyTrail.point(movement.path[index].cell): index+=1
	var scan:Dictionary={"path":movement.path,"search":{"previous":previous,"index":index}}
	while true:
		index=int(scan.search.index)
		var candidate:Dictionary=_next_rejoin_candidate(actor,scan)
		if candidate.is_empty():break
		var target:Vector2=ConvoyTrail.point(candidate.cell)
		var offset: Vector2 = (target-origin).abs()
		if maxf(offset.x,offset.y)>reach: break
		if _local_return(world,actor,movement,query,index,target,blocked_motion):return true
	return false

func _local_return(world: WorldState, actor: Dictionary, movement: Dictionary, query: RouteClearance, index: int, target: Vector2, blocked_motion: Vector2 = Vector2.ZERO) -> bool:
	if not query.position_reason(target).is_empty(): return false
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	if target==origin:return false
	var corners: Array[Vector2]=[Vector2(target.x,origin.y),Vector2(origin.x,target.y)]
	# Continue around the obstruction after a real side step, rather than
	# immediately undoing that step. A contact supplies the blocked heading;
	# otherwise the last actually walked heading supplies the local bend.
	var heading: Vector2=blocked_motion
	if heading==Vector2.ZERO: heading=Vector2(sin(float(actor.facing)),cos(float(actor.facing)))
	if absf(heading.x)>absf(heading.y): corners.reverse()
	var reverse: Dictionary={}
	for corner: Vector2 in corners:
		var next: Vector2 = target if corner==origin or corner==target else corner
		var motion: Vector2 = next-origin
		# The actual contact already ruled out this first direction.
		if motion.cross(blocked_motion)==0.0 and motion.dot(blocked_motion)>0.0: continue
		if not query.sweep_reason(origin,corner).is_empty() or not query.sweep_reason(corner,target).is_empty(): continue
		var choice: Dictionary={"origin":movement.local_move.origin,"target":_floor_point(actor,next),"rejoin":{"index":index,"cell":[target.x,target.y]}}
		if origin!=ConvoyTrail.point(movement.local_move.origin) and (next-origin).dot(heading)<-0.00001:
			if reverse.is_empty(): reverse=choice
			continue
		movement.local_move=choice
		return true
	if not reverse.is_empty():
		movement.local_move=reverse
		return true
	return false

func _start_detour(world: WorldState, actor: Dictionary, movement: Dictionary) -> void:
	if movement.has("detour") or int(movement.cursor)>=movement.path.size(): return
	var first: Dictionary = movement.path[int(movement.cursor)]
	if first.kind!="floor" or int(first.floor_id)!=int(actor.location.floor_id): return
	var delta: Vector2 = ConvoyTrail.point(first.cell)-ConvoyTrail.point(actor.location.cell)
	if delta.length()<0.001: return
	var direction: Vector2 = Vector2(signf(delta.x),0) if absf(delta.x)>=absf(delta.y) else Vector2(0,signf(delta.y))
	var history: Array = _local_travelled(movement,int(actor.location.floor_id))
	movement.detour = {"phase":"back","ride":HospitalTransit.journey(movement),"direction":[direction.x,direction.y],"backtrack":history,"back_cursor":history.size()-1}
	space.query_counts.yield_attempts += 1
	if _detour_side(world,actor,movement): return
	if not _detour_back(world,actor,movement): movement.erase("detour")

func _set_detour_prefix(movement: Dictionary, path: Array, phase: String) -> void:
	movement.detour.phase = phase
	movement.path = path
	movement.cursor = 0
	movement.blocked_since = -1
	movement.erase("waiting_reason")
	_route_checks.erase(movement.actor_id)

# Group/convoy traffic retains its existing leader-owned controller.
func _detour_obstruction(_world: WorldState, _actor: Dictionary, movement: Dictionary, _contact: MotionResult) -> bool:
	if movement.detour.phase!="back": _set_detour_prefix(movement,[],"aside")
	return false

func _detour_side(world: WorldState, actor: Dictionary, movement: Dictionary) -> bool:
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	var forward: Vector2 = ConvoyTrail.point(movement.detour.direction)
	# After retracing a bend, left/right follow that local corridor rather
	# than the heading at the original collision several cells away.
	if movement.detour.phase=="back" and not movement.path.is_empty() and int(movement.cursor)==movement.path.size():
		for index: int in range(int(movement.detour.back_cursor),-1,-1):
			var reverse: Vector2 = ConvoyTrail.point(movement.detour.backtrack[index].cell)-origin
			if reverse.length()>0.001:
				forward = -reverse.normalized()
				break
	var side: Vector2 = Vector2(-forward.y,forward.x)
	var width: float = float(movement.convoy.size)
	for sign_value: float in [1.0,-1.0]:
		var target: Vector2 = origin+side*sign_value*width
		var path: Array = [_floor_point(actor,target)]
		if not _detour_path_clear(world,actor,movement,path): continue
		_set_detour_prefix(movement,path,"aside")
		return true
	return false

func _detour_back(world: WorldState, actor: Dictionary, movement: Dictionary) -> bool:
	var state: Dictionary = movement.detour
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	while int(state.back_cursor)>=0:
		var index: int = int(state.back_cursor)
		var past: Dictionary = state.backtrack[index]
		if ConvoyTrail.point(past.cell).distance_to(origin)<0.001:
			state.back_cursor = index-1
			continue
		var path: Array = [past.duplicate(true)]
		if not _retreat_intention_clear(world,actor,movement,path): break
		state.back_cursor = index-1
		_set_detour_prefix(movement,path,"back")
		return true
	# At a blocked turn, reversing the old trail can hit the live tail.
	# Try backing away from the actual contact with the same body checks.
	var width: float = float(movement.convoy.size)
	var path: Array = [_floor_point(actor,origin-ConvoyTrail.point(state.direction)*width)]
	if _retreat_intention_clear(world,actor,movement,path):
		_set_detour_prefix(movement,path,"back")
		return true
	return false

# Retreat is an intention: fixed geometry must permit it, but a present
# body is handled by the actual movement contact without reversing again.
func _retreat_intention_clear(world: WorldState, actor: Dictionary, movement: Dictionary, path: Array) -> bool:
	if movement.has("convoy"):
		return _detour_path_clear(world,actor,movement,path)
	var query: RouteClearance = _route_geometry(world,actor,int(actor.location.floor_id))
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	for segment: Dictionary in path:
		var target: Vector2 = ConvoyTrail.point(segment.cell)
		if not query.sweep_reason(origin,target).is_empty(): return false
		origin=target
	return true

# React only to a current body still crossing this actual retreat step.
# Set a local intention, never move another body or recurse through traffic.
func _continue_detour(world: WorldState, actor: Dictionary, movement: Dictionary) -> void:
	if int(movement.cursor)<movement.path.size(): return
	if movement.detour.phase=="back" and _detour_side(world,actor,movement): return
	var ride: Dictionary = movement.detour.ride
	if ride.is_empty() and movement.detour.has("parked"):
		var parked: Array = []
		for id: String in movement.detour.parked:
			if world.facts.actors.has(id) and not world.facts.moves.has(id) and world.facts.actors[id].location.get("floor_id",-1)==actor.location.floor_id and _ordinary_pedestrian(world,id,{}):
				parked.append(id)
		if not parked.is_empty():
			var bodies := _fixed_contact_regions(world,actor,parked)
			var route := space.navigation.convoy_local_route(world,movement,int(actor.location.floor_id),movement.target_cell,bodies)
			if route.ok and not route.path.is_empty():
				movement.path = route.path
				movement.cursor = 0
				movement.erase("detour")
				_route_checks.erase(actor.id)
				return
			if not route.ok:
				var proxy := ConvoyTrail.proxy(world,movement)
				var goal := ConvoyTrail.point(movement.target_cell)+Vector2.ONE*float(movement.convoy.shift)
				_clear_blocked_passage(world,proxy,movement,parked,goal)
	movement.path = []
	movement.cursor = 0
	if not ride.is_empty():
		# Transport keeps the selected car and stop while the floor leg is planned.
		movement.path.append(ride)
		movement.get_or_add("route_filter",{})["ride"] = ride
	_replan_goal(world,movement,true)

func _floor_point(actor: Dictionary, point: Vector2) -> Dictionary:
	return {"kind":"floor","floor_id":int(actor.location.floor_id),"cell":[point.x,point.y]}

# Read-only local proof. A convoy has one fixed leader proxy; its members only
# inherit the proven trail. No follower gets an independent passage query.
func _detour_path_clear(world: WorldState, actor: Dictionary, movement: Dictionary, path: Array, query: RouteClearance = null, proof: Dictionary = {}) -> bool:
	space._ensure_actor_index(world)
	var floor_id: int = int(actor.location.floor_id)
	var proxy: Dictionary = ConvoyTrail.proxy(world,movement) if movement.has("convoy") else actor
	if query==null: query = _route_geometry(world,proxy,floor_id)
	var trial: Dictionary = movement.convoy.duplicate() if movement.has("convoy") else {}
	var shift: Vector2 = Vector2.ONE*float(trial.shift) if not trial.is_empty() else Vector2.ZERO
	var origin: Vector2 = ConvoyTrail.point(actor.location.cell)
	var sample: Dictionary = actor.duplicate()
	var previous: Rect2 = space._actor_rect(sample,origin) if trial.is_empty() else Rect2(origin+shift,Vector2.ONE*int(trial.size))
	var members: Array = movement.get("members",[actor.id])
	var memo_sweeps: bool=proof.has("sweeps")
	var contact_scratch: ReturnContactScratch=proof.get("contacts")
	for segment: Dictionary in path:
		var target: Vector2 = ConvoyTrail.point(segment.cell)
		if absf(target.x-origin.x)>0.001 and absf(target.y-origin.y)>0.001: return false
		var segment_key: Array = []
		var remember_segment: bool = false
		if proof.has("segments") and origin.distance_to(target)>0.001:
			segment_key = [origin,target,previous]
			if not trial.is_empty(): segment_key.append(trial.points)
			if proof.segments.has(segment_key):
				var proven: Array = proof.segments[segment_key]
				if proven.is_empty(): return false
				# A complete safe prefix restores its real ending state, including
				# the convoy tail needed by the next turn's separation proof.
				origin = proven[0]
				previous = proven[1]
				if not trial.is_empty(): trial.points=proven[2]
				continue
			# This map has the same single-call lifetime as the sweep proofs.
			# Exact keys share each segment within this call.
			remember_segment = true
			proof.segments[segment_key] = []
		while origin.distance_to(target)>0.001:
			# Each step ends before the next bend. Static/body sweeps and the
			# convoy's arc-separation test cover this entire one-cell interval.
			var next: Vector2 = origin.move_toward(target,1.0)
			var proof_key: Array = []
			var next_rect: Rect2
			if not trial.is_empty():
				var proposal: Dictionary=ConvoyTrail.propose(trial,next,false)
				if not proposal.ok: return false
				trial.points=proposal.points
				next_rect=Rect2(next+shift,Vector2.ONE*int(trial.size))
			else:
				sample.facing = atan2(target.x-origin.x,target.y-origin.y)
				# Turning changes the real body during its first fixed movement
				# step. Preserve that sweep before the remaining one-cell spans.
				if previous!=space._actor_rect(sample,origin):
					next=_step_toward(origin,target,space.walking_speed(actor)*WorldState.TICK_SECONDS)
				next_rect = space._actor_rect(sample,next)
			if memo_sweeps:
				# Keep exact points and both real rectangles: near-axis floats can
				# round to the same next point while retaining a different facing.
				proof_key = [origin,next,previous,next_rect]
				if proof.sweeps.has(proof_key):
					if not proof.sweeps[proof_key]: return false
					previous = next_rect
					origin = next
					continue
				# This memo contains only external static/body/permission checks.
				# A convoy still proves its current tail before every cache lookup.
				proof.sweeps[proof_key] = false
			if not query.sweep_reason(origin+shift,next+shift).is_empty(): return false
			# Allocate lazily: memo hits and static failures create no scratch.
			if contact_scratch==null:
				contact_scratch = ReturnContactScratch.new()
				contact_scratch.queries = {"regions":{}}
				if not proof.is_empty(): proof.contacts = contact_scratch
			var sweep: BodyIndex.Record = contact_scratch.sweep
			sweep.id = actor.id
			sweep.sweep_from = previous
			sweep.sweep_to = next_rect
			var contact: MotionResult = contact_scratch.result
			contact.reset()
			_movement_contacts(world,actor.id,floor_id,sweep.sweep_from.merge(sweep.sweep_to),contact_scratch.sweeps,members,contact,contact_scratch.queries)
			if contact.blocked: return false
			if memo_sweeps: proof.sweeps[proof_key] = true
			previous = sweep.sweep_to
			origin = next
		if remember_segment:
			var ending: Array=[origin,previous]
			if not trial.is_empty(): ending.append(trial.points)
			proof.segments[segment_key] = ending
	return true

func _courtesy_clearance(world: WorldState, actor: Dictionary, members: Array = [], offsets: Dictionary = {}) -> RouteClearance:
	var floor_id: int = int(actor.location.floor_id)
	# Borrow only resident, source-validated static geometry. Current members
	# and reservation permissions remain query-local; a miss builds no graph.
	var geometry: RouteClearance = space._navigation.cached_static_geometry(space,world,floor_id,actor)
	var counter: String = "courtesy_static_geometry_hits" if geometry!=null else "courtesy_static_geometry_misses"
	space.query_counts[counter] = int(space.query_counts.get(counter,0))+1
	return RouteClearance.new(space,world,actor,floor_id,members,offsets,true,space._navigation.floor_source(space,world,floor_id),geometry)

func _narrow(world: WorldState, actor: Dictionary, origin: Vector2i, checker: RouteClearance = null) -> bool:
	var available: int = 0
	if checker==null: checker = _courtesy_clearance(world,actor)
	for offset: Vector2i in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN]:
		if checker.reason(origin+offset).is_empty():
			available += 1
	return available<=2

func _move_convoy(world: WorldState, actor: Dictionary, movement: Dictionary, segment: Dictionary) -> MotionResult:
	var result: MotionResult=MotionResult.new()
	var target: Vector2=ConvoyTrail.point(segment.cell)
	var start: Vector2=ConvoyTrail.point(actor.location.cell)
	var speed: float=space.walking_speed(world.facts.actors[movement.actor_id])
	var next: Vector2=_step_toward(start,target,speed*WorldState.TICK_SECONDS)
	result.requested_motion=next-start
	space.query_counts["convoy_leader_checks"]=int(space.query_counts.get("convoy_leader_checks",0))+1
	var proposal: Dictionary=ConvoyTrail.propose(movement.convoy,next)
	if not proposal.ok:
		movement.waiting_reason=proposal.reason
		# An accepted floor leg that doubles back into the live tail must be
		# planned from that tail. A temporary yielding leg keeps its own owner.
		if not movement.has("detour") and not movement.has("lift_boarding_call"): _replan_goal(world,movement,true)
		return result
	var proxy: Dictionary=ConvoyTrail.proxy(world,movement)
	var shift: Vector2=Vector2.ONE*float(movement.convoy.shift)
	var query: RouteClearance=_route_geometry(world,proxy,int(actor.location.floor_id))
	var reason: String=query.sweep_reason(start+shift,next+shift)
	if not reason.is_empty(): movement.waiting_reason=reason;return result
	var sweep: BodyIndex.Record=BodyIndex.Record.new()
	sweep.id=actor.id;sweep.sweep_from=Rect2(start+shift,Vector2.ONE*int(movement.convoy.size));sweep.sweep_to=Rect2(next+shift,Vector2.ONE*int(movement.convoy.size))
	var sweeps: Array[BodyIndex.Record]=[sweep]
	_movement_contacts(world,actor.id,int(actor.location.floor_id),proposal.front,sweeps,movement.members,result)
	if result.blocked: return result
	movement.convoy.points=proposal.points
	if movement.has("lift_boarding_call") and next!=start: space.lift_landings.started_boarding_walk(actor.id)
	var facing: float=atan2(next.x-start.x,next.y-start.y) if next!=start else float(actor.facing)
	var poses: Dictionary=ConvoyTrail.positions(movement.convoy,movement.members,facing)
	# O(member count) publication only; no member route/collision permissions.
	for id: String in movement.members:
		world.facts.actors[id].location.cell=poses[id].cell
		world.facts.actors[id].facing=poses[id].facing
		space._sync_actor(world,id)
	space._sync_convoy(world,movement)
	sweep.regions=proposal.history
	space._actor_index.commit_sweep(sweep,int(actor.location.floor_id))
	space.record_door_crossing(world,int(actor.location.floor_id),sweep.sweep_from,sweep.sweep_to)
	result.actual_motion=next-start
	movement.blocked_since=-1
	movement.erase("waiting_reason")
	if next==target:
		movement.travelled.append({"kind":"floor","floor_id":actor.location.floor_id,"cell":segment.cell.duplicate()})
		movement.cursor+=1
	return result

func _active_convoy_route_clear(world: WorldState, actor: Dictionary, movement: Dictionary) -> bool:
	var sequence: int = int(movement.get("request_sequence",0))
	var record: Dictionary = _route_checks.get(actor.id,{})
	var floor_versions: Dictionary = {}
	var connection_basis: Array = space.navigation.connection_basis(world)
	if int(record.get("sequence",-1))==sequence:
		var unchanged: bool = record.get("connections",[])==connection_basis
		for floor_key: int in record.get("floors",{}):
			floor_versions[floor_key] = space._navigation.floor_static_version(space,world,floor_key)
			if floor_versions[floor_key]!=record.floors[floor_key]: unchanged = false
		if unchanged: return true
	var proxy: Dictionary = ConvoyTrail.proxy(world,movement)
	var shift: Vector2 = Vector2.ONE*float(movement.convoy.shift)
	var floor_id: int = int(actor.location.floor_id)
	var current: Vector2 = ConvoyTrail.point(actor.location.cell)+shift
	var query: RouteClearance = space.navigation.structural_clearance(world,proxy,floor_id)
	for segment: Dictionary in movement.path.slice(int(movement.cursor)):
		if segment.kind=="connector":
			var connection: Dictionary = world.facts.connectors.get(segment.connector_id,{})
			if connection.is_empty() or int(segment.from)!=floor_id or not space.navigation._can_ride(connection,floor_id,int(segment.to)) or not HospitalTransit.fits(space,world,connection,actor.id,movement.members).ok: return false
			break
		else:
			var target: Vector2 = ConvoyTrail.point(segment.cell)+shift
			if int(segment.floor_id)!=floor_id or not query.sweep_reason(current,target).is_empty(): return false
			current = target
	for segment: Dictionary in movement.path.slice(int(movement.cursor)):
		if segment.kind=="floor": floor_versions[int(segment.floor_id)] = space._navigation.floor_static_version(space,world,int(segment.floor_id))
	_route_checks[actor.id] = {"floors":floor_versions,"connections":connection_basis,"sequence":sequence}
	return true

# A rejected destination cannot change a journey, ticket, or ownership.
# Only static geometry defines admission; temporary people and the queue's
# present tail may occupy a valid future destination.
func _convoy_goal_reason(world: WorldState, movement: Dictionary, floor_id: int, target: Array) -> String:
	if floor_id<1 or not ConvoyTrail._finite_point(target): return "队列目标楼层或坐标无效"
	var goal: Vector2 = ConvoyTrail.point(target)
	if goal.x<0.0 or goal.y<0.0 or goal.x>=FloorNavigation.SIDE or goal.y>=FloorNavigation.SIDE: return "队列目标超出楼层范围"
	var proxy: Dictionary = ConvoyTrail.proxy(world,movement)
	var origin: Vector2 = goal+Vector2.ONE*float(movement.convoy.shift)
	return space.navigation.structural_clearance(world,proxy,floor_id).sweep_reason(origin,origin)

# Current open-door handoff only. Independent body poses explicitly permit
# controlled side/back steps; facing is not silently replaced by velocity.
