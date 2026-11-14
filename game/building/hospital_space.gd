class_name HospitalSpace
extends RefCounted

signal reservation_updated(world: WorldState, id: String)
signal facility_vacated(world: WorldState, facility_id: String)

const CELL_METERS: float = 1.5
const PhysicalQueue = preload("res://game/building/physical_queue.gd")
var content: HospitalContent
var _convoy_owner: Dictionary = {}
var _convoy_members: Dictionary = {}

var _bodies: Dictionary = {}
# A cached physical rectangle has fixed fields. No dictionary or default
# container is allocated on a hit; pose/source changes still rebuild it.
class ActorShape:
	extends RefCounted
	var species_id: String
	var binding: String
	var posture: String
	var facing: float
	var cells: int
	var content_dimensions: bool
	var walking_speed: float
	var center: Vector2
	var offset: Vector2
	var size: Vector2
	var cardinal_square: bool = false
	func rectangle(origin: Vector2) -> Rect2:
		if posture=="lying":
			return Rect2(origin+center-offset,size)
		return Rect2(origin+offset,size)

const CARDINAL_FACINGS: Array[float] = [0.0,PI*0.5,-PI*0.5,PI,-PI]
var _actor_shapes: Dictionary = {}
var _actor_index: BodyIndex = BodyIndex.new()
var _queue_obstructions: Dictionary = {}
var _queue_bodies: Dictionary = {}
var _indexed_world: WorldState
var _indexed_facts: Dictionary = {}
var _indexed_revision: int = -1
var _indexed_actor_scope: Dictionary = {}
var _navigation: NavigationCache = NavigationCache.new()
var _route_queries: Array[Dictionary] = []
var _reservation_views: Dictionary = {}
var _candidate_reservation_index: BodyIndex
var _candidate_reservation_revision: int = -1
var _candidate_reservations: Dictionary = {}
var reservation_revision: int = 0
var _facility_geometry: Dictionary = {}
var guidance_queue_provider: WeakRef
var movement: HospitalMovement
var lift_landings: LiftLandingQueue = LiftLandingQueue.new()
var navigation: HospitalNavigation
var public_areas: HospitalPublicAreas
var room_use: HospitalRoomUse
var query_counts: Dictionary = {"routes":0,"journey_hits":0,"journey_invalidations":0,"transport_builds":0,"transport_searches":0,"candidate_connections":0,"floor_route_hits":0,"floor_route_builds":0,"static_path_hits":0,"static_path_builds":0,"materialized_floor_cells":0,"actor_index_builds":0,"actor_index_actor_visits":0,"reservation_index_builds":0,"reservation_index_updates":0,"door_candidates":0,"movement_candidates":0,"reservation_candidate_queries":0,"route_checks":0,"route_revalidations":0,"route_dispatch_scans":0,"route_dispatch_restores":0,"yield_attempts":0,"yield_candidates":0,"connector_topology_builds":0}

# These scopes contain synchronous, read-only enumeration only. Results never
# survive an actual reservation, movement or any other world fact change.
func begin_route_query(world: WorldState, reference: Dictionary = {}, inherit_reference: bool = true) -> void:
	var parent: Dictionary = _route_queries.back() if not _route_queries.is_empty() and _route_queries.back().world==world else {}
	var views: Dictionary = {}
	var exits: Dictionary = parent.get("exits",{})
	if inherit_reference and reference.is_empty() and not _route_queries.is_empty():
		reference = _route_queries.back().reference
	# Some views include fit/trip results: actual occupancy and nominal geometry
	# are different queries even on the same world. Independent reference batches
	# can also own distinct transport bases. Ordinary read-only children still share.
	if not parent.is_empty() and (parent.reference.is_empty() and reference.is_empty() or is_same(parent.reference,reference)):
		views = parent.views
	if not reference.is_empty() and not reference.has("routes"):
		reference.routes = {}
		reference.fits = {}
	if not parent.is_empty() and parent.get("dynamic",false) and reference.is_empty():
		# Child helpers are part of this same sealed enumeration. A projected
		# world has no parent here and must build its own access/occupancy views.
		_route_queries.append({"world":world,"routes":parent.routes,"exits":exits,"views":views,"reference":reference,"dynamic":true,"transport":parent.transport})
		return
	_route_queries.append({"world":world,"routes":reference.get("routes",parent.get("routes",{})),"exits":exits,"views":views,"reference":reference})

func end_route_query() -> void:
	var finished: Dictionary = _route_queries.pop_back()
	if is_same(_indexed_actor_scope,finished): _indexed_actor_scope = {}

func begin_dynamic_route_query(world: WorldState) -> void:
	# A single real actor's sealed candidate enumeration. This never enables
	# nominal transport, and ends before any task/reservation/move is committed.
	_route_queries.append({"world":world,"routes":{},"exits":{},"views":{},"reference":{},"dynamic":true,"transport":{}})
	_ensure_actor_index(world)

func in_dynamic_route_query(world: WorldState) -> bool:
	return not _route_queries.is_empty() and _route_queries.back().world==world and _route_queries.back().get("dynamic",false)

func begin_actor_exclusion_query(source: WorldState, projected: WorldState, excluded_ids: Array) -> void:
	# This projection owns only departures: the listed private actor records
	# are outside, and every other actor record is shared with the source.
	# The original owner has already published actual pose and membership changes.
	_ensure_actor_index(source)
	begin_route_query(projected,{},false)
	var query: Dictionary = _route_queries.back()
	query.actor_source = source
	query.actor_source_facts = source.facts
	query.actor_projection_facts = projected.facts
	query.actor_source_revision = source.revision
	query.actor_projection_revision = projected.revision
	query.actor_exclusions = excluded_ids.duplicate()

func _actor_exclusion_scope(world: WorldState) -> Dictionary:
	if _indexed_world==world: return {}
	for number: int in range(_route_queries.size()-1,-1,-1):
		var query: Dictionary = _route_queries[number]
		if query.world!=world or not query.has("actor_source"): continue
		var source: WorldState = query.actor_source
		if _indexed_world==source and is_same(_indexed_facts,source.facts) and is_same(query.actor_source_facts,source.facts) and is_same(query.actor_projection_facts,world.facts) and _indexed_revision==int(query.actor_source_revision) and source.revision==int(query.actor_source_revision) and world.revision==int(query.actor_projection_revision): return query
	return {}

func dynamic_transport_view(world: WorldState, actor_id: String, members: Array, offsets: Dictionary) -> Dictionary:
	if _route_queries.is_empty() or _route_queries.back().world!=world or not _route_queries.back().get("dynamic",false): return {}
	var views: Dictionary = _route_queries.back().transport
	var key: String = JSON.stringify([actor_id,members,offsets])
	if not views.has(key): views[key] = {}
	return views[key]

func read_view(world: WorldState, name: String, build: Callable) -> Dictionary:
	if _route_queries.is_empty() or _route_queries.back().world!=world: return build.call()
	var views: Dictionary = _route_queries.back().views
	if not views.has(name): views[name] = build.call()
	return views[name]

func prepare_projection(world: WorldState, projected: WorldState, facility_ids: Array = [], route_floors: Array = []) -> void:
	if not route_floors.is_empty():
		# Prepare the original owner once for the same sparse floor candidates
		# a complete transit query can visit, then inherit its exact delta.
		var floors: Dictionary = HospitalTransit._routing_candidates(world,int(route_floors[0]),int(route_floors.back()))
		for floor_id: int in route_floors: floors[floor_id] = true
		for floor_id: int in floors: _navigation.floor_source(self,world,floor_id)
	_navigation.inherit_projection(world,projected,facility_ids)
	navigation.inherit_projection(world,projected)

func nominal_query(world: WorldState) -> bool:
	return not _route_queries.is_empty() and _route_queries.back().world==world and not _route_queries.back().reference.is_empty()

# Optional geometry is borrowed only within one synchronous call for the same
# world and floor; never retain it across world mutations or query boundaries.
func _blocking_facility(world: WorldState, floor_id: int, rect: Rect2, except_id: String = "", geometry: FloorStaticGeometry = null) -> String:
	var index: BodyIndex = _navigation.facility_index(self,world,floor_id) if geometry==null else geometry.facility_index
	var hits: Array[String] = index.candidates(floor_id,rect,[except_id])
	if hits.is_empty(): return ""
	if hits.size()==1 or not _route_queries.is_empty() and _route_queries.back().world==world: return hits[0]
	# The unscoped diagnostic keeps the original facts order when several
	# facilities block. Clear paths never scan the full collection or layouts.
	for id: String in world.facts.facilities:
		if id in hits: return id
	return ""

func _blocking_actor(world: WorldState, floor_id: int, rect: Rect2, allowed: Array, raw_bodies: Variant = null) -> String:
	if not _route_queries.is_empty() and _route_queries.back().world==world:
		_ensure_actor_index(world)
		var projection: Dictionary = _actor_exclusion_scope(world)
		var ignored: Array = allowed if projection.is_empty() else allowed+projection.actor_exclusions
		var hits: Array[String] = _actor_index.candidates(floor_id,rect,ignored)
		return "" if hits.is_empty() else hits[0]
	# A following region is reached only when the previous one visited every
	# eligible body. Dictionary order is the original raw fact order.
	if raw_bodies!=null and not raw_bodies.is_empty():
		for id: String in raw_bodies:
			if rect.intersects(raw_bodies[id],false): return id
		return ""
	for actor: Dictionary in world.facts.actors.values():
		if actor.id in allowed or actor.location.kind!="floor" or int(actor.location.floor_id)!=floor_id: continue
		var rectangle: Rect2 = body_rectangle(actor)
		if raw_bodies!=null: raw_bodies[actor.id]=rectangle
		if rect.intersects(rectangle,false): return actor.id
	return ""

func _init(database: HospitalContent) -> void:
	content = database
	room_use = HospitalRoomUse.new(database)
	movement = HospitalMovement.new(self)
	navigation = HospitalNavigation.new(self)
	public_areas = HospitalPublicAreas.new(self)
	var cells: Array = content.balance.pathfinding.local_updates.chunk_cells
	_actor_index = BodyIndex.new(Vector2(float(cells[0]),float(cells[1])))

func body(actor: Dictionary) -> Dictionary:
	if actor.has("_convoy_body"): return actor._convoy_body
	var species: String = actor.species_id
	var binding: String = actor.get("body_binding_id","")
	var variants: Variant = _bodies.get(species)
	if variants==null:
		variants = {}
		_bodies[species] = variants
	var dimensions: Variant = variants.get(binding)
	if dimensions==null:
		dimensions = content.actor_body(actor)
		variants[binding] = dimensions
	return dimensions

func _ensure_actor_index(world: WorldState) -> void:
	# A facts replacement may preserve the numeric revision (restore/projection).
	# Cached bodies belong to the exact facts owner, not just world/revision.
	var same_facts: bool = is_same(_indexed_facts,world.facts)
	# An existing binding belongs to an active read-only scope; popping that
	# scope clears it. Equal source/revision needs no repeated owner lookup.
	if world==_indexed_world and same_facts and world.revision==_indexed_revision and (not _indexed_actor_scope.is_empty() or _route_queries.is_empty()): return
	if _route_queries.is_empty() and world==_indexed_world and same_facts and _indexed_revision>=world.body_refresh_revision and _indexed_revision<world.revision:
		_indexed_revision = world.revision
		return
	if not _actor_exclusion_scope(world).is_empty(): return
	var scope: Dictionary = _actor_index_scope(world)
	if world==_indexed_world and same_facts and world.revision==_indexed_revision:
		_indexed_actor_scope = scope
		return
	# A sealed read-only enumeration may alternate reservation projections
	# with the exact same actors collection. Its active scope owns this reuse;
	# crossing scope/world boundaries retains the original rebuild behavior.
	var shared: bool = world!=_indexed_world and _indexed_world!=null and is_same(_indexed_facts,_indexed_world.facts) and _indexed_revision>=0 and not scope.is_empty() and is_same(scope,_indexed_actor_scope) and is_same(world.facts.actors,_indexed_world.facts.actors)
	if world!=_indexed_world or not same_facts:
		if not shared: _actor_shapes.clear()
	if not shared:
		_actor_index.sensing_directions = movement._sensing_directions if is_same(movement._route_actors,world.facts.actors) else {}
		# A refresh still visits every current actor. Reuse unchanged native
		# entries only while the world and facts owner are unchanged.
		if world==_indexed_world and same_facts:
			_actor_index.begin_boundary(world.facts.actors)
		else:
			_actor_index.clear(true)
		_convoy_owner.clear()
		_convoy_members.clear()
	_indexed_world = world
	_indexed_facts = world.facts
	_indexed_revision = world.revision
	_indexed_actor_scope = scope
	if not shared:
		query_counts.actor_index_builds += 1
		var actors: Dictionary = world.facts.actors
		var ordered: Array = world.ids("actors")
		query_counts.actor_index_actor_visits += ordered.size()
		for id: String in ordered:
			var actor: Dictionary = actors[id]
			# Every floor body is published before convoy footprints replace
			# their individual entries. No movement notifications run here.
			if actor.location.kind=="floor":
				world.actor_location_changed(id,actor)
				_actor_index.update(id,int(actor.location.floor_id),body_rectangle(actor))
			else: _sync_actor(world,id,false)
		_sync_convoys(world)

func _actor_index_scope(world: WorldState) -> Dictionary:
	for active: Dictionary in _route_queries:
		if is_same(active.world.facts.actors,world.facts.actors): return active
	return {}

func sync_actor(world: WorldState, id: String) -> void:
	_ensure_actor_index(world)
	_sync_actor(world,id)
	movement.actor_body_changed(world,world.facts.actors[id])

# The fact owner calls this only after real departure, while the outside actor
# still exists. Remove its derived spatial identity before deleting that fact.
func forget_actor(world: WorldState, id: String) -> bool:
	_ensure_actor_index(world)
	var actor: Dictionary=world.facts.actors[id]
	if actor.location.kind!="outside" or world.facts.moves.has(id) or _convoy_owner.has(id) or not movement._member_owner(world,id).is_empty(): return false
	_sync_actor(world,id)
	_actor_shapes.erase(id)
	_queue_obstructions.erase(id)
	return true

func _sync_actor(world: WorldState, id: String, notify: bool = true) -> void:
	var actor: Dictionary = world.facts.actors[id]
	world.actor_location_changed(id,actor)
	if actor.location.kind=="outside": _navigation.actor_departed(id)
	var previous: BodyIndex.Record = _actor_index._records.get(id)
	var old_floor: int = previous.floor_id if previous!=null else 0
	var old_rect: Rect2 = previous.rect if previous!=null else Rect2()
	var floor_id: int = 0
	var rectangle: Rect2 = Rect2()
	if actor.location.kind=="floor":
		rectangle = body_rectangle(actor)
		floor_id = int(actor.location.floor_id)
		if not _convoy_owner.has(id): _actor_index.update(id,floor_id,rectangle)
	elif not _convoy_owner.has(id):
		# A rider crossing the open door remains a physical body before the
		# handoff between floor movement and the cabin is complete.
		var connection: Dictionary=world.facts.connectors.get(actor.location.get("connector_id",""),{})
		if actor.location.has("crossing_cell") and connection.get("phase","") in ["boarding","alighting"]:
			rectangle=LiftLandingQueue.outside(connection,_actor_rect(actor,ConvoyTrail.point(actor.location.crossing_cell)))
			if rectangle.has_area():
				floor_id=int(connection.floor_id)
				_actor_index.update(id,floor_id,rectangle)
			else: _actor_index.remove(id)
		else: _actor_index.remove(id)
	if notify and public_areas!=null: public_areas.actor_changed(world,id,old_floor,old_rect,floor_id,rectangle)

func finish_boundary(world: WorldState) -> void:
	_indexed_revision = world.revision

func clearance(actor: Dictionary) -> int:
	if actor.has("_convoy_size"): return int(actor._convoy_size)
	if not actor.has("_convoy_body"):
		var shape: ActorShape = _actor_shapes.get(actor.get("id",""))
		if shape!=null and shape.content_dimensions and shape.species_id==actor.species_id and shape.binding==actor.get("body_binding_id",""):
			return shape.cells
	var dimensions: Dictionary = body(actor)
	return ceili(maxf(float(dimensions.width_m), float(dimensions.depth_m)) / CELL_METERS)

func passage_width(actor: Dictionary) -> float:
	var dimensions: Dictionary = body(actor)
	var depth: float = float(dimensions.height_m if actor.get("posture","standing")=="lying" else dimensions.depth_m)
	return maxf(float(dimensions.width_m),depth)

func owned(world: WorldState, floor_id: int, cell: Vector2i) -> bool:
	if floor_id<1 or cell.x<0 or cell.y<0 or cell.x>=96 or cell.y>=96:
		return false
	var floors: Dictionary = world.facts.floors
	var completed: Variant = floors.get("completed_top_floor")
	var layout_floor: String = str(floor_id) if completed==null else "1"
	var plot_cell: Vector2i = Vector2i(cell.x/32,cell.y/32)
	for plot: Array in floors.overrides.get(layout_floor,{}).get("plots",[]):
		if int(plot[0])==plot_cell.x and int(plot[1])==plot_cell.y:
			return completed==null or floor_id<=int(completed.get(plot_key(plot),1))
	return false

static func plot_key(plot: Array) -> String:
	return "%d:%d" % [int(plot[0]),int(plot[1])]

static func floor_plots(world: WorldState, floor_id: int) -> Array:
	if not world.facts.floors.has("completed_top_floor"):
		return world.facts.floors.overrides.get(str(floor_id),{}).get("plots",[])
	var result: Array = []
	for plot: Array in world.facts.floors.overrides["1"].plots:
		if floor_id>=1 and floor_id<=int(world.facts.floors.completed_top_floor.get(plot_key(plot),1)):
			result.append(plot)
	return result

static func floor_layout(world: WorldState, floor_id: int) -> Dictionary:
	var result: Dictionary = world.facts.floors.overrides.get(str(floor_id),{}).duplicate()
	result.plots = floor_plots(world,floor_id)
	return result

static func materialize_layout(world: WorldState, floor_id: int) -> void:
	if not world.facts.floors.overrides.has(str(floor_id)):
		world.facts.floors.overrides[str(floor_id)] = {"doors":[],"blocked":[],"paths":[]}

func static_reason(world: WorldState, actor: Dictionary, floor_id: int, origin: Vector2i, members: Array = [], offsets: Dictionary = {}) -> String:
	if members.is_empty() and _route_queries.is_empty():
		var geometry: RouteClearance = _navigation.cached_static_geometry(self,world,floor_id,actor,true)
		# A reservation can affect this integer point check only inside the
		# complete clearance square. Preserve the original reason ordering on a hit.
		var bounds := Rect2(Vector2(origin),Vector2.ONE*geometry._size)
		if _reservation_regions(world,floor_id,bounds).is_empty(): return geometry.reason(origin)
	return static_clearance(world,actor,floor_id,members,offsets).reason(origin)

func static_clearance(world: WorldState, actor: Dictionary, floor_id: int, members: Array = [], offsets: Dictionary = {}) -> RouteClearance:
	# A transport unit containing only its primary has no additional body.
	# Keep the primary's current reservation permissions in the single-body query.
	if members.size()==1 and members[0]==actor.id: members = []
	if members.is_empty() and not _route_queries.is_empty() and _route_queries.back().world==world:
		return _navigation.clearance(self,world,floor_id,actor)
	if members.is_empty():
		var geometry: RouteClearance = _navigation.cached_static_geometry(self,world,floor_id,actor,true)
		if geometry!=null:
			return RouteClearance.new(self,world,actor,floor_id,[],{},true,_navigation.floor_source(self,world,floor_id),geometry)
	return RouteClearance.new(self,world,actor,floor_id,members,offsets,true,_navigation.floor_source(self,world,floor_id))

func route(world: WorldState, actor_id: String, floor_id: int, target: Array, members: Array = [], offsets: Dictionary = {}, ignore_people: bool = false, route_filter: Dictionary = {}) -> Dictionary:
	return _route_result(world,actor_id,floor_id,target,members,offsets,ignore_people,false,route_filter)

func route_cost(world: WorldState, actor_id: String, floor_id: int, target: Array, members: Array = [], offsets: Dictionary = {}, ignore_people: bool = false, route_filter: Dictionary = {}) -> Dictionary:
	return _route_result(world,actor_id,floor_id,target,members,offsets,ignore_people,true,route_filter)

func can_reach(world: WorldState, actor_id: String, floor_id: int, target: Array, members: Array = [], offsets: Dictionary = {}, ignore_people: bool = false, route_filter: Dictionary = {}) -> bool:
	return bool(_route_result(world,actor_id,floor_id,target,members,offsets,ignore_people,true,route_filter).ok)

func _route_result(world: WorldState, actor_id: String, floor_id: int, target: Array, members: Array, offsets: Dictionary, ignore_people: bool, distance_only: bool, route_filter: Dictionary = {}) -> Dictionary:
	return self.navigation._route_result(world,actor_id,floor_id,target,members,offsets,ignore_people,distance_only,route_filter)

func travel_quote(world: WorldState, actor_id: String, floor_id: int, target: Array) -> Dictionary:
	return self.navigation.travel_quote(world,actor_id,floor_id,target)

func request_move(world: WorldState, actor_id: String, floor_id: int, target: Array) -> String:
	return self.movement.request_move(world,actor_id,floor_id,target)

func movement_failure(world: WorldState, actor_id: String) -> Dictionary:
	return movement.failure(world,actor_id)

# Waiting and same-floor guidance must not use another floor as a shortcut.
func request_floor_move(world: WorldState, actor_id: String, floor_id: int, target: Array) -> String:
	var actor: Dictionary = world.facts.actors.get(actor_id,{})
	if actor.get("location",{}).get("kind","")!="floor" or int(actor.location.floor_id)!=floor_id: return "本层移动不能跨楼层"
	var reason: String = movement.request_move(world,actor_id,floor_id,target)
	# An identical queued request can still report its last waiting error.
	# It retains this caller's floor constraint without becoming a new request.
	var retained: Variant=world.facts.moves.get(actor_id)
	if retained!=null and ConvoyTrail._finite_point(target) and retained.target_floor==floor_id and retained.target_cell[0]==target[0] and retained.target_cell[1]==target[1]:retained.floor_only=true
	return reason

func cancel_ground_move(world: WorldState, actor_id: String) -> bool:
	return movement.cancel_ground(world,actor_id)

# Local personality conditions ask only whether a point is reachable within a
# few grid steps. Share one bounded native BFS with the same reservation rights.
func nearby_reachable(world: WorldState, actor_id: String, floor_id: int, start: Vector2i, goal: Vector2i, radius: int = 3) -> bool:
	if radius<0 or absi(goal.x-start.x)+absi(goal.y-start.y)>radius: return false
	var actor: Dictionary = world.facts.actors[actor_id]
	var graph: FloorNavigation = _navigation.graph(self,world,floor_id,actor,[],{})
	var query: RouteClearance = _navigation.clearance(self,world,floor_id,actor)
	if not query.reason(goal).is_empty(): return false
	var fields: Dictionary = read_view(world,"nearby_distance_fields",func()->Dictionary: return {})
	var key: String = JSON.stringify([graph.geometry.get_instance_id(),RouteClearance.reservation_exemptions(world,actor_id,floor_id),start.x,start.y,radius])
	if not fields.has(key):
		fields[key] = graph.distance_field(query,start,false,radius)
		query_counts["nearby_field_builds"] = int(query_counts.get("nearby_field_builds",0))+1
	var field: Dictionary = fields[key]
	if not field.get("ready",false):
		var fallback: Dictionary = _floor_route(world,actor,floor_id,start,goal,[],{},true,{},true)
		return fallback.get("ok",false) and float(fallback.walking_distance)<=radius
	if not FloorNavigation._inside(goal): return false
	var distance: int = field.distances[FloorNavigation._id(goal)]
	return distance>=0 and distance<=radius

func at(world: WorldState, actor_id: String, floor_id: int, target: Array) -> bool:
	var location: Dictionary = world.facts.actors[actor_id].location
	return location.kind == "floor" and int(location.floor_id) == floor_id and Vector2(float(location.cell[0]),float(location.cell[1])).distance_to(Vector2(float(target[0]),float(target[1]))) < 0.001

func request_group_move(world: WorldState, primary_id: String, members: Array, floor_id: int, target: Array) -> String:
	return self.movement.request_group_move(world,primary_id,members,floor_id,target)

func advance(world: WorldState, present_at_start: int = -1) -> void:
	self.movement.advance(world,present_at_start)

func _floor_route(world: WorldState, actor: Dictionary, floor_id: int, start: Vector2i, goal: Vector2i, members: Array = [], offsets: Dictionary = {}, ignore_people: bool = false, navigation: Dictionary = {}, cost_only: bool = false) -> Dictionary:
	return self.navigation._floor_route(world,actor,floor_id,start,goal,members,offsets,ignore_people,navigation,false,cost_only)

func _route_envelope(world: WorldState, actor: Dictionary, members: Array, offsets: Dictionary) -> Array:
	return self.navigation._route_envelope(world,actor,members,offsets)

func _unit_step_dynamic_clear(world: WorldState, actor: Dictionary, floor_id: int, from: Vector2i, to: Vector2i, members: Array, offsets: Dictionary) -> bool:
	var unit_ids: Array = [actor.id]
	for member_id: String in members:
		if member_id!=actor.id:
			unit_ids.append(member_id)
	var actual_floor_start: bool = actor.location.kind=="floor" and int(actor.location.floor_id)==floor_id
	var start_origin: Vector2 = Vector2(float(actor.location.cell[0]),float(actor.location.cell[1])) if actual_floor_start else Vector2.ZERO
	var start_cell: Vector2i = Vector2i(roundi(start_origin.x),roundi(start_origin.y))
	for id: String in unit_ids:
		var offset: Vector2 = Vector2.ZERO
		if id!=actor.id:
			var raw_offset: Array = offsets.get(id,[0,0])
			offset = Vector2(float(raw_offset[0]),float(raw_offset[1]))
		var member: Dictionary = actor if id==actor.id else world.facts.actors[id]
		var from_origin: Vector2 = start_origin if actual_floor_start and from==start_cell else Vector2(from)
		var from_rect: Rect2 = _actor_rect(member,from_origin+offset)
		var to_rect: Rect2 = _actor_rect(member,Vector2(to)+offset)
		var swept: Rect2 = from_rect.merge(to_rect)
		if not _dynamic_clear(world,actor.id,floor_id,swept,members,false,true): return false
	return true


func queue_waypoint(world: WorldState, movement: Dictionary, floor_id: int, cell: Array) -> void:
	self.movement.queue_waypoint(world,movement,floor_id,cell)

func _actor_rect(actor: Dictionary, origin: Vector2, proposed_facing: float = NAN) -> Rect2:
	if actor.has("_convoy_size"): return Rect2(origin,Vector2.ONE*int(actor._convoy_size))
	return _actor_shape(actor,proposed_facing).rectangle(origin)

func _actor_shape(actor: Dictionary, proposed_facing: float) -> ActorShape:
	var posture: String = actor.get("posture","standing")
	var binding: String = actor.get("body_binding_id","")
	var facing: float = float(actor.facing) if is_nan(proposed_facing) else proposed_facing
	var shape: ActorShape = _actor_shapes.get(actor.id)
	var same_body: bool = shape!=null and shape.species_id==actor.species_id and shape.binding==binding and shape.posture==posture
	if same_body and shape.facing==facing: return shape
	# A square at an exact cardinal heading has the same AABB after a quarter
	# turn. Other angles and all lying bodies keep the original trig calculation.
	if same_body and shape.cardinal_square and facing in CARDINAL_FACINGS:
		shape.facing=facing
		return shape
	var dimensions: Dictionary = body(actor)
	var cells: int = ceili(maxf(float(dimensions.width_m),float(dimensions.depth_m))/CELL_METERS)
	shape = ActorShape.new()
	shape.species_id=actor.species_id;shape.binding=binding;shape.posture=posture;shape.facing=facing
	shape.cells = cells
	shape.content_dimensions = not actor.has("_convoy_body")
	shape.walking_speed = float(content.balance.movement_speeds.get(str(cells),0.0))
	shape.cardinal_square=posture!="lying" and float(dimensions.width_m)==float(dimensions.depth_m) and facing in CARDINAL_FACINGS
	if posture=="lying":
		shape.center = Vector2.ONE*cells*0.5
		var low: Vector2 = Vector2(INF,INF)
		var high: Vector2 = Vector2(-INF,-INF)
		for x: float in [-float(dimensions.width_m)*0.5,float(dimensions.width_m)*0.5]:
			for z: float in [-float(dimensions.height_m),0.0]:
				var point: Vector2 = Vector2(x*cos(facing)+z*sin(facing),-x*sin(facing)+z*cos(facing))/CELL_METERS
				low = low.min(point)
				high = high.max(point)
		shape.offset = -low
		shape.size = high-low
	else:
		var size: Vector2 = Vector2(float(dimensions.width_m),float(dimensions.depth_m))/CELL_METERS
		var cosine: float = absf(cos(facing))
		var sine: float = absf(sin(facing))
		shape.size = Vector2(size.x*cosine+size.y*sine,size.x*sine+size.y*cosine)
		shape.offset = (Vector2.ONE*cells-shape.size)*0.5
	_actor_shapes[actor.id] = shape
	return shape

func overlaps_facility(world: WorldState, actor_id: String, facility_id: String) -> bool:
	var actor: Dictionary = world.facts.actors[actor_id]
	var facility: Dictionary = facility_layout(world,facility_id)
	if actor.location.kind != "floor" or int(actor.location.floor_id)!=int(facility.floor_id):
		return false
	return _actor_rect(actor,Vector2(float(actor.location.cell[0]),float(actor.location.cell[1]))).intersects(Rect2(float(facility.cell[0]),float(facility.cell[1]),float(facility.footprint[0]),float(facility.footprint[1])),false)

func body_rectangle(actor: Dictionary) -> Rect2:
	return _actor_rect(actor,ConvoyTrail.point(actor.location.cell))

func intersects_actor_body(world: WorldState, floor_id: int, rect: Rect2, ignored_id: String = "") -> bool:
	_ensure_actor_index(world)
	# The movement index may contain a whole convoy corridor, not individual
	# bodies. Legal ground convoys contain standing members covered by that
	# envelope; support/lying begins only after the convoy ends. Expand local
	# owners and test their current floor bodies. Corridor gaps, transit
	# riders, reservations and sweeps are not occupancy.
	for owner: String in _actor_index.candidates(floor_id,rect):
		for id: String in _convoy_members.get(owner,[owner]):
			if id==ignored_id: continue
			var actor: Dictionary = world.facts.actors[id]
			if actor.location.kind=="floor" and int(actor.location.floor_id)==floor_id and rect.intersects(body_rectangle(actor),false): return true
	return false

func _build_reservation_view(world: WorldState) -> Dictionary:
	query_counts.reservation_index_builds += 1
	var view: Dictionary = {"index":BodyIndex.new(),"regions":{},"reservation_keys":{},"facility_floors":{},"facility_ids":{},"facility_order":{},"next_order":0,"ordered_facility_ids":{}}
	for id: String in world.facts.adaptations: _index_reservation(world,view,id,world.facts.adaptations[id])
	return view

func reservation_view(world: WorldState) -> Dictionary:
	var key: int = world.get_instance_id()
	var cached: Dictionary = _reservation_views.get(key,{})
	if cached.is_empty() or not is_same(cached.source,world.facts.adaptations) or int(cached.revision)!=world.geometry_revision:
		for id: int in _reservation_views.keys():
			if _reservation_views[id].world.get_ref()==null: _reservation_views.erase(id)
		cached = {"world":weakref(world),"source":world.facts.adaptations,"revision":world.geometry_revision,"view":_build_reservation_view(world)}
		_reservation_views[key] = cached
	return cached.view

func reservation_changed(world: WorldState, id: String) -> void:
	reservation_revision += 1
	world.fact_record_changed("adaptations",id)
	var cached: Dictionary = _reservation_views.get(world.get_instance_id(),{})
	var previous: Array = []
	if not cached.is_empty():
		for key: String in cached.view.reservation_keys.get(id,[]):
			var region: Dictionary = cached.view.regions[key]
			previous.append({"floor_id":int(cached.view.index.record(key).floor_id),"rect":region.rect,"kind":str(region.reservation.kind)})
	if not cached.is_empty(): _index_reservation(world,cached.view,id,world.facts.adaptations.get(id,{}))
	var facility: Variant = world.facts.facilities.get(id)
	if facility!=null: _navigation.facility_reservation_changed(self,world,facility)
	reservation_updated.emit(world,id)
	if public_areas!=null: public_areas.reservation_changed(world,id,previous)

# Geometry and optional reservation candidates belong to one synchronous
# spatial read. A reservation write ends that borrowing before body contacts.
func doorways_near(world: WorldState, actor: Dictionary, bounds: Rect2) -> Array[Dictionary]:
	var floor_id: int = int(actor.location.floor_id)
	var geometry: FloorStaticGeometry = _navigation.floor_geometry(self,world,floor_id)
	var door_index: BodyIndex = geometry.door_index
	var door_order: Dictionary = geometry.door_order
	var ordered: Array[String] = door_index.candidates(floor_id,bounds.grow(float(clearance(actor))+1.0))
	if ordered.is_empty(): return []
	ordered.sort_custom(func(a: String,b: String) -> bool: return int(door_order[a])<int(door_order[b]))
	var result: Array[Dictionary] = []
	var actual: Array = world.facts.floors.overrides.get(str(floor_id),{}).get("doors",[])
	for id: String in ordered: result.append(actual[int(door_order[id])])
	query_counts.door_candidates += result.size()
	return result

func _index_reservation(world: WorldState, view: Dictionary, id: String, reservation: Dictionary) -> void:
	query_counts.reservation_index_updates += 1
	var old_floor: int = int(view.facility_floors.get(id,0))
	var new_floor: int = int(reservation.floor_id) if reservation.get("kind","")=="facility" else 0
	if old_floor!=new_floor:
		if old_floor>0:
			view.facility_ids[old_floor].erase(id)
			view.ordered_facility_ids.erase(old_floor)
		view.facility_floors.erase(id)
		if new_floor>0:
			view.facility_floors[id] = new_floor
			if not view.facility_order.has(id):
				view.facility_order[id] = int(view.next_order)
				view.next_order += 1
			view.facility_ids.get_or_add(new_floor,{})[id] = true
			view.ordered_facility_ids.erase(new_floor)
	if reservation.is_empty(): view.facility_order.erase(id)
	for key: String in view.reservation_keys.get(id,[]):
		view.index.remove(key)
		view.regions.erase(key)
	if reservation.is_empty():
		view.reservation_keys.erase(id)
		return
	var keys: Array = []
	for ordinal: int in reservation.get("regions",[]).size():
		var area: Array = reservation.regions[ordinal]
		var rect: Rect2 = Rect2(float(area[0]),float(area[1]),float(area[2]),float(area[3]))
		var key: String = id+":"+str(ordinal)
		view.index.update(key,int(reservation.floor_id),rect)
		var blocks_passage: bool=ordinal==0 or not RouteClearance.is_soft_bed(world,reservation)
		view.regions[key] = {"reservation":reservation,"reservation_id":id,"rect":rect,"blocks_passage":blocks_passage}
		keys.append(key)
	view.reservation_keys[id] = keys

func _reservation_regions(world: WorldState, floor_id: int, rect: Rect2) -> Array:
	if world.facts.adaptations.is_empty(): return []
	query_counts.reservation_candidate_queries += 1
	var view: Dictionary = reservation_view(world)
	if _candidate_reservation_index!=view.index or _candidate_reservation_revision!=view.index.revision:
		_candidate_reservation_index = view.index
		_candidate_reservation_revision = view.index.revision
		_candidate_reservations.clear()
	var floor_candidates: Dictionary = _candidate_reservations.get_or_add(floor_id,{})
	var cached: Variant = floor_candidates.get(rect)
	if cached!=null: return cached
	# The same index revision guards the ordered IDs and their region records.
	var regions: Array = []
	for key: String in view.index.candidates(floor_id,rect): regions.append(view.regions[key])
	regions.make_read_only()
	floor_candidates[rect] = regions
	return regions

# Ordered identities borrow the original reservations; permission is read live.
func facility_reservation_ids(world: WorldState, floor_id: int) -> Array:
	var view: Dictionary = reservation_view(world)
	if not view.ordered_facility_ids.has(floor_id):
		var ids: Array = view.facility_ids.get(floor_id,{}).keys()
		ids.sort_custom(func(a: String,b: String)->bool: return int(view.facility_order[a])<int(view.facility_order[b]))
		view.ordered_facility_ids[floor_id] = ids
	return view.ordered_facility_ids[floor_id]

func _reservation_regions_many(world: WorldState, floor_id: int, bounds: Array[Rect2]) -> Array:
	if bounds.is_empty() or world.facts.adaptations.is_empty(): return []
	query_counts.reservation_candidate_queries += 1
	var view: Dictionary = reservation_view(world)
	var regions: Array = []
	for key: String in view.index.candidates_in_regions(floor_id,bounds): regions.append(view.regions[key])
	return regions

func _dynamic_clear(world: WorldState, actor_id: String, floor_id: int, rect: Rect2, members: Array = [], actors_checked: bool = false, passing: bool = false, standing: Variant = null) -> bool:
	if not actors_checked: _ensure_actor_index(world)
	if not passing:
		# Taking a position for use still checks competing claims around it.
		var bounds: Rect2 = rect
		if standing!=null:
			var low: Vector2 = rect.position.min(standing.position).floor()
			var high: Vector2 = rect.end.max(standing.end).ceil()
			bounds = Rect2(low,high-low)
		for region: Dictionary in _reservation_regions(world,floor_id,bounds):
			var reservation: Dictionary = region.reservation
			if int(reservation.floor_id)!=floor_id or RouteClearance.reservation_allows(reservation,actor_id,members):
				continue
			if rect.intersects(region.rect,false) or (standing!=null and region.blocks_passage and reservation.kind=="facility" and standing.intersects(region.rect,false)):
				return false
	if not actors_checked:
		var projection: Dictionary = _actor_exclusion_scope(world)
		var ignored: Array = members if projection.is_empty() else members+projection.actor_exclusions
		if _actor_index.intersects(floor_id,rect,actor_id,ignored):
			return false
	if _actor_index.sweep_intersects(floor_id,rect,actor_id,members):
		return false
	return true

func facility_layout(world: WorldState, facility_id: String) -> Dictionary:
	var facility: Dictionary = world.facts.facilities[facility_id]
	var layout: Dictionary = facility.duplicate()
	var reservation: Dictionary = world.facts.adaptations.get(facility_id,{})
	for field: String in ["footprint","patient_cell","operator_cells","repair_cell"]:
		if reservation.has(field):
			layout[field] = reservation[field]
	if facility.definition_id=="core:SE01":
		if not reservation.has("patient_cell"): layout.patient_cell=guidance_patient_post(world,facility_id).cell
		var nurses: Array=reservation.get("staff_ids",[]).duplicate()
		if not reservation.has("operator_cells"):
			var nurse: String=str(world.facts.get("floor_guidance",{}).get("desks",{}).get(facility_id,{}).get("nurse_id",""))
			if not world.facts.actors.has(nurse): nurse=""
			nurses=[] if nurse.is_empty() else [nurse]
			layout.operator_cells=[guidance_operator_cell(world,facility_id,nurse)]
		layout.operator_clearances=[]
		for index: int in layout.operator_cells.size():
			var size: int=clearance(world.facts.actors[nurses[index]]) if index<nurses.size() and world.facts.actors.has(nurses[index]) else 1
			# The frozen quote remains authoritative after its nurse is released.
			if reservation.has("operator_cells") and index+3<reservation.get("regions",[]).size(): size=int(reservation.regions[index+3][2])
			layout.operator_clearances.append(size)
	return layout

func facility_travel_lower_bound_ticks(world: WorldState, facility_id: String, actor_id: String) -> int:
	if not world.facts.facilities.has(facility_id) or not world.facts.actors.has(actor_id): return 0
	var actor: Dictionary = world.facts.actors[actor_id]
	if actor.location.kind!="floor": return 0
	var dimensions: Dictionary = body(actor)
	var longest: float = 0.0
	for axis: String in ["width_m","depth_m","height_m"]:
		var extent: Variant = dimensions.get(axis)
		if not (extent is int or extent is float) or not is_finite(float(extent)) or float(extent)<=0.0: return 0
		longest = maxf(longest,float(extent))
	var k: int = clearance(actor)
	var speed: Variant = content.balance.get("movement_speeds",{}).get(str(k))
	if not (speed is int or speed is float) or not is_finite(float(speed)) or float(speed)<=0.0: return 0
	var facility: Dictionary = world.facts.facilities[facility_id]
	var layout: Dictionary = facility_layout(world,facility_id)
	for point: Variant in [actor.location.get("cell"),facility.get("cell"),facility.get("footprint"),layout.get("footprint"),facility.get("patient_cell"),layout.get("patient_cell")]:
		if not point is Array or point.size()!=2: return 0
		for coordinate: Variant in point:
			if not (coordinate is int or coordinate is float) or not is_finite(float(coordinate)): return 0
	var maximum: int = ceili(longest/CELL_METERS)
	var width: int = maxi(maxi(int(facility.footprint[0]),int(layout.footprint[0])),maximum)
	var depth: int = maxi(maxi(int(facility.footprint[1]),int(layout.footprint[1])),maximum)
	var x: int = int(facility.cell[0])
	var y: int = int(facility.cell[1])
	# Include custom/base/current targets and every rotated adapted front.
	# route() truncates targets and rounds its start; use the same grid here.
	var low: Vector2i = Vector2i(x-k,y-k).min(Vector2i(int(facility.patient_cell[0]),int(facility.patient_cell[1]))).min(Vector2i(int(layout.patient_cell[0]),int(layout.patient_cell[1])))
	var high: Vector2i = Vector2i(x+width,y+depth).max(Vector2i(int(facility.patient_cell[0]),int(facility.patient_cell[1]))).max(Vector2i(int(layout.patient_cell[0]),int(layout.patient_cell[1])))
	var start: Vector2i = Vector2i(roundi(actor.location.cell[0]),roundi(actor.location.cell[1]))
	var distance: int = maxi(maxi(low.x-start.x,start.x-high.x),0)+maxi(maxi(low.y-start.y,start.y-high.y),0)
	# Floor edges are orthogonal and connectors retain their anchor XY. Stub,
	# boarding, waiting and vertical travel only add nonnegative time.
	return HospitalTransit.walking_ticks(self,actor,[],float(distance))

func support_anchor(world: WorldState, facility_id: String) -> Vector3:
	var facility: Dictionary = world.facts.facilities[facility_id]
	var layout: Dictionary = facility_layout(world,facility_id)
	var asset: Dictionary = content._assets.get(facility.definition_id,{})
	if not asset.get("anchors_engine_local_m",{}).has("patient_support"):
		var definition: Dictionary = content.facility_definition(facility.definition_id)
		var profile: Dictionary = content.definition("facility_fit_profiles",str(definition.get("fit_profile_id","")))
		var height: float = float(definition.get("support_height_m",0.9 if profile.get("pose","")=="reclined" else 0.45))
		return Vector3(float(layout.footprint[0])*CELL_METERS*0.5,height,float(layout.footprint[1])*CELL_METERS*0.5)
	var anchor: Vector3 = content.asset_anchor(facility.definition_id,"patient_support")
	anchor += Vector3(float(layout.footprint[0])-float(facility.footprint[0]),0,float(layout.footprint[1])-float(facility.footprint[1]))*CELL_METERS*0.5
	return anchor

func support_location(world: WorldState, actor: Dictionary, facility: Dictionary) -> Dictionary:
	var anchor: Vector3 = support_anchor(world,facility.id)
	var dimensions: Dictionary = content.actor_body(actor)
	var center: float = float(clearance(actor))*0.5
	return {"kind":"floor","floor_id":int(facility.floor_id),"cell":[float(facility.cell[0])+anchor.x/CELL_METERS-center,float(facility.cell[1])+(anchor.z+float(dimensions.height_m)*0.5)/CELL_METERS-center],"height_m":anchor.y+reclined_thickness(actor,anchor.y)*0.5}

func reclined_thickness(actor: Dictionary, seat_height: float) -> float:
	var floors: Dictionary = content.balance.floors
	var maximum_top: float = float(floors.height_m)-float(floors.door_structure_m)-float(content.balance.door_safety_margin_m)
	return minf(float(body(actor).depth_m),maximum_top-seat_height)

func support_exit_ticks(actor: Dictionary, facility: Dictionary, until_clear: bool = false) -> int:
	# The same straight support-exit movement and speed as advance(). This is
	# a forecast of known geometry, never a movement of the actual actor.
	var start: Vector2 = Vector2(float(actor.location.cell[0]),float(actor.location.cell[1]))
	var target: Vector2 = Vector2(float(facility.patient_cell[0]),float(facility.patient_cell[1]))
	var speed: float = float(content.balance.movement_speeds[str(clearance(actor))])*WorldState.TICK_SECONDS
	var ticks: int = maxi(1,ceili(start.distance_to(target)/speed))
	if not until_clear: return ticks
	var rectangle: Rect2 = Rect2(float(facility.cell[0]),float(facility.cell[1]),float(facility.footprint[0]),float(facility.footprint[1]))
	if not body_rectangle(actor).intersects(rectangle,false): return 0
	var moving: Dictionary = actor.duplicate()
	moving.location = actor.location.duplicate()
	for elapsed: int in range(1,ticks+1):
		var next: Vector2 = start.move_toward(target,speed*elapsed)
		moving.facing = atan2(target.x-start.x,target.y-start.y)
		moving.location.cell = [next.x,next.y]
		if elapsed==ticks: moving.posture = "standing"
		if not body_rectangle(moving).intersects(rectangle,false): return elapsed
	return ticks

func queue_body(world: WorldState, actor: Dictionary, facility_id: String = "") -> Dictionary:
	var move: Dictionary = world.facts.moves.get(actor.id,{})
	if move.has("convoy"):
		var shapes: Array=[]
		var convoy: Dictionary = move.convoy
		var trail: float = float(convoy.spacing)*(move.members.size()-1)
		var body := Rect2(Vector2.ONE*float(convoy.shift),Vector2.ONE*float(convoy.size))
		for forward: Vector2 in [Vector2.DOWN,Vector2.RIGHT,Vector2.UP,Vector2.LEFT]:
			shapes.append(body.merge(Rect2(body.position-forward*trail,body.size)))
		return {"shapes":shapes}
	var key: Array=[actor.species_id,actor.get("body_binding_id",""),actor.get("posture","standing"),actor.get("_convoy_size",0)]
	var result: Dictionary=_queue_bodies.get(key,{})
	if result.is_empty():
		var shapes: Array=[]
		for facing: float in [0.0,PI*0.5,PI,PI*1.5]:
			shapes.append(_actor_rect(actor,Vector2.ZERO,facing))
		result={"shapes":shapes,"clearance":clearance(actor)}
		_queue_bodies[key]=result
	if facility_id.is_empty(): return result
	var frozen: Dictionary=world.facts.adaptations.get(facility_id,{})
	if frozen.get("kind","")=="facility" and frozen.get("actor_id","")==actor.id and frozen.has("patient_cell"):
		result=result.duplicate()
		result.frozen_cell=frozen.patient_cell.duplicate()
		result.frozen_facing=float(actor.facing)
		result.frozen_shape=_actor_rect(actor,Vector2.ZERO)
	return result

func guidance_patient_post(world: WorldState, facility_id: String, actor_id: String = "") -> Dictionary:
	var shape:=Rect2(Vector2.ZERO,Vector2.ONE)
	var data: Dictionary={"clearance":1,"shapes":[shape,shape,shape,shape]}
	if not actor_id.is_empty(): data=queue_body(world,world.facts.actors[actor_id],facility_id)
	var post: Dictionary=PhysicalQueue.patient_post(world.facts.facilities[facility_id],data)
	if not actor_id.is_empty() and not post.is_empty():
		# Reconstruct at the published actor cell through the exact body owner.
		# Subtracting a shape offset and adding it back can round by one ulp.
		post.rect=_actor_rect(world.facts.actors[actor_id],Vector2(float(post.cell[0]),float(post.cell[1])),float(post.facing))
	return post

func guidance_operator_cell(world: WorldState, facility_id: String, nurse_id: String = "") -> Array:
	var facility: Dictionary = world.facts.facilities[facility_id]
	var k: int = 1 if nurse_id.is_empty() else clearance(world.facts.actors[nurse_id])
	var x: int = int(facility.cell[0]); var y: int = int(facility.cell[1])
	var w: int = int(facility.footprint[0]); var h: int = int(facility.footprint[1])
	match posmod(int(facility.get("rotation",0)),4):
		1: return [x+w,y]
		2: return [x+maxi(0,w-k),y+h]
		3: return [x-k,y+maxi(0,h-k)]
	return [x,y-k]

func facility_quote(world: WorldState, facility_id: String, actor_id: String, staff_ids: Array = []) -> Dictionary:
	return _facility_quote(world,facility_id,actor_id,staff_ids,false)

# Check the exact layout, handoff and current occupancy before arrival routing.
# This does not prove other actors' exits or authorize a reservation; a complete
# facility_quote is still required after the arrival routes succeed.
func facility_preflight_quote(world: WorldState, facility_id: String, actor_id: String, staff_ids: Array = []) -> Dictionary:
	return _facility_quote(world,facility_id,actor_id,staff_ids,false,false)

# Read only built geometry and body dimensions. This grants no occupancy or
# route: actual arrival must still pass the complete facility_quote.
func facility_geometry_quote(world: WorldState, facility_id: String, actor_id: String, staff_ids: Array = []) -> Dictionary:
	return _facility_quote(world,facility_id,actor_id,staff_ids,true)

func _facility_quote(world: WorldState, facility_id: String, actor_id: String, staff_ids: Array, geometry_only: bool, prove_exits: bool = true) -> Dictionary:
	if not world.facts.facilities.has(facility_id) or not world.facts.actors.has(actor_id):
		return {"ok":false,"reason":"设备或实际使用者不存在"}
	var bed_owner: Dictionary = world.facts.get("staff_life",{}).get("personal_beds",{}).get(facility_id,{})
	if not bed_owner.is_empty() and bed_owner.staff_id!=actor_id: return {"ok":false,"reason":"他人个人床"}
	var facility: Dictionary = world.facts.facilities[facility_id]
	var actor: Dictionary = world.facts.actors[actor_id]
	var guidance_post: Dictionary=guidance_patient_post(world,facility_id,actor_id) if facility.definition_id=="core:SE01" else {}
	var reference: Dictionary = _route_queries.back().reference if not geometry_only and not _route_queries.is_empty() and _route_queries.back().world==world else {}
	var nominal: bool = geometry_only or not reference.is_empty()
	var reference_key: String = ""
	if not reference.is_empty():
		var bodies: Array = [body(actor)]
		for staff_id: String in staff_ids:
			bodies.append(body(world.facts.actors[staff_id]))
		reference_key = JSON.stringify([facility_id,bodies])
		if not guidance_post.is_empty():
			var post: Rect2=guidance_post.rect
			reference_key=JSON.stringify([facility_id,bodies,guidance_post.cell,guidance_post.facing,[post.position.x,post.position.y,post.size.x,post.size.y]])
		if reference.fits.has(reference_key):
			var saved: Dictionary = reference.fits[reference_key].duplicate(true)
			saved.actor_id = actor_id
			saved.staff_ids = staff_ids.duplicate()
			return saved
	var current: Dictionary = world.facts.adaptations.get(facility_id,{})
	if not nominal and facility.definition_id=="core:FUR02" and not current.is_empty() and current.get("staff_ids",[])!=staff_ids:
		var room: Dictionary = world.facts.rooms.get(facility.get("room_id",""),{})
		for previous_id: String in current.get("staff_ids",[]):
			if previous_id in staff_ids:
				continue
			var previous: Dictionary = world.facts.actors[previous_id]
			if previous.location.kind=="floor" and int(previous.location.floor_id)==int(facility.floor_id) and not room.is_empty() and room_contains(room,body_rectangle(previous)):
				return {"ok":false,"reason":"等待原医生沿实际路线离开诊室后交接岗位"}
	var definition: Dictionary = content.facility_definition(facility.definition_id)
	if definition.is_empty():
		return {"ok":false,"reason":"设备适配定义缺失"}
	var profile: Dictionary = content.definition("facility_fit_profiles",str(definition.get("fit_profile_id","")))
	if not definition.has("adapter_capacity") and profile.is_empty():
		return {"ok":true,"unchanged":true}
	var dimensions: Dictionary = body(actor)
	var actor_clearance: int = clearance(actor)
	var capacity: Dictionary = definition.get("adapter_capacity",definition)
	if actor_clearance>int(capacity.get("max_clearance_cells",96)) or float(dimensions.height_m)>float(capacity.get("max_height_m",INF)):
		return {"ok":false,"reason":"身体超过设备实际适配能力"}
	var turns: int = posmod(int(facility.get("rotation",0)),4)
	var footprint: Array = facility.footprint.duplicate()
	var stretching_bed: bool = profile.get("kind","")=="bed" and profile.get("extent_rule","")=="max_base_and_reclined_body"
	if stretching_bed:
		var reclined: bool = profile.get("pose","")=="reclined" or facility.definition_id in ["core:EQ01","core:EQ05"]
		var depth: float = maxf(float(dimensions.depth_m),float(dimensions.height_m)) if reclined else float(dimensions.depth_m)
		var width_cells: int = ceili(float(dimensions.width_m)/CELL_METERS)
		var depth_cells: int = ceili(depth/CELL_METERS)
		footprint = [maxi(int(facility.footprint[0]),depth_cells if turns%2==1 else width_cells),maxi(int(facility.footprint[1]),width_cells if turns%2==1 else depth_cells)]
	if footprint==facility.footprint and profile.is_empty():
		return {"ok":true,"unchanged":true}
	var x: int = int(facility.cell[0])
	var y: int = int(facility.cell[1])
	var w: int = int(footprint[0])
	var h: int = int(footprint[1])
	var patient_cell: Array = facility.get("patient_cell",[x,y+h]).duplicate()
	var operators: Array = facility.get("operator_cells",[]).duplicate(true)
	var repair: Array = facility.get("repair_cell",[x-1,y]).duplicate()
	if footprint!=facility.footprint:
		patient_cell = _adapted_front(facility,footprint,actor_clearance)
		operators.clear()
	for index: int in staff_ids.size():
		if not world.facts.actors.has(staff_ids[index]):
			return {"ok":false,"reason":"操作岗位缺少实际人员"}
		if index>=operators.size():
			var staff_size: int = clearance(world.facts.actors[staff_ids[index]])
			if facility.definition_id=="core:EQ05" and operators.is_empty():
				# Care and the final round use one bedside place in sequence. An
				# expanded bed needs a place clear for both actual staff bodies.
				for participant_id: String in staff_ids:
					if not world.facts.actors.has(participant_id):
						return {"ok":false,"reason":"操作岗位缺少实际人员"}
					staff_size = maxi(staff_size,clearance(world.facts.actors[participant_id]))
				match turns:
					1: operators.append([x+w-1-staff_size,y-staff_size])
					2: operators.append([x+w,y+h-1-staff_size])
					3: operators.append([x+1,y+h])
					_: operators.append([x-staff_size,y+1])
			elif facility.definition_id=="core:EQ05" and index==1 and operators.size()==1:
				operators.append(operators[0].duplicate())
			else:
				operators.append([x-staff_size,y+1] if index==0 else [x+w,y if index==1 else y+h-staff_size])
	if facility.definition_id=="core:SE01":
		patient_cell = guidance_post.cell.duplicate()
		if staff_ids.is_empty(): operators=[guidance_operator_cell(world,facility_id)]
		else: operators[0]=guidance_operator_cell(world,facility_id,str(staff_ids[0]))
	var regions: Array = [[x,y,w,h],[patient_cell[0],patient_cell[1],actor_clearance,actor_clearance],[repair[0],repair[1],1,1]]
	if not guidance_post.is_empty():
		var post: Rect2=guidance_post.rect
		regions[1]=[post.position.x,post.position.y,post.size.x,post.size.y]
	for index: int in staff_ids.size():
		var k: int = clearance(world.facts.actors[staff_ids[index]])
		regions.append([operators[index][0],operators[index][1],k,k])
	var allowed: Array = [actor_id]+staff_ids
	var room: Dictionary = world.facts.rooms.get(facility.get("room_id",""),{})
	var static_regions: Dictionary = _facility_geometry_view(world,facility)
	# Only an unscoped, real quote owns raw observations. Ordinary four-argument
	# blockers compute directly; scoped/reference quotes do not allocate a table.
	var raw_bodies: Variant={} if not nominal and (_route_queries.is_empty() or _route_queries.back().world!=world) else null
	for area: Array in regions:
		var rect: Rect2 = Rect2(float(area[0]),float(area[1]),float(area[2]),float(area[3]))
		if not static_regions.has(rect): static_regions[rect] = _facility_region_reason(world,facility,room,rect)
		var static_reason: String = static_regions[rect]
		if not static_reason.is_empty(): return {"ok":false,"reason":static_reason}
		if not nominal:
			var other_actor: String = _blocking_actor(world,int(facility.floor_id),rect,allowed,raw_bodies)
			if not other_actor.is_empty(): return {"ok":false,"reason":"展开或操作区域有实际身体："+other_actor}
			# The scoped blocker just checked the identical body index and exclusions.
			# Unscoped diagnostics use raw bodies and retain the indexed safety check.
			var actors_checked: bool = not _route_queries.is_empty() and _route_queries.back().world==world
			if not _dynamic_clear(world,actor_id,int(facility.floor_id),rect,allowed,actors_checked):
				return {"ok":false,"reason":"展开区域与已有实际预约相交"}
	var quote: Dictionary = {"ok":true,"kind":"facility","facility_id":facility_id,"actor_id":actor_id,"staff_ids":staff_ids.duplicate(),"floor_id":facility.floor_id,
		"footprint":footprint,"patient_cell":patient_cell,"operator_cells":operators,"repair_cell":repair,"regions":regions}
	# Nominal capacity proves built geometry and bodies. Occupancy, reservations
	# and preservation of each real actor's exit belong to actual service start.
	if not reference.is_empty():
		reference.fits[reference_key] = quote
	if nominal or not prove_exits or not stretching_bed: return quote
	return _facility_exit_quote(world,facility_id,actor_id,staff_ids,quote)

# Region legality depends on built geometry and the actual fixed/bed footprint,
# never on the current people or queue. A new source replaces this floor's views;
# actual quotes and commits still execute every dynamic conflict check below.
func _facility_geometry_view(world: WorldState, facility: Dictionary) -> Dictionary:
	var floor_id: int = int(facility.floor_id)
	var version: String = _navigation.floor_static_version(self,world,floor_id)
	var saved: Dictionary = _facility_geometry.get(floor_id,{})
	if saved.is_empty() or saved.version!=version:
		saved = {"version":version,"facilities":{}}
		_facility_geometry[floor_id] = saved
	var key: String = str(facility.id)+":"+str(facility.get("room_id",""))
	if not saved.facilities.has(key): saved.facilities[key] = {}
	return saved.facilities[key]

# Built geometry is fixed within the owning read-only query scope. Dynamic
# bodies and reservation permissions still run in the original region order.
func _facility_region_reason(world: WorldState, facility: Dictionary, room: Dictionary, rect: Rect2) -> String:
	for cx: int in range(floori(rect.position.x),ceili(rect.end.x)):
		for cy: int in range(floori(rect.position.y),ceili(rect.end.y)):
			if not owned(world,int(facility.floor_id),Vector2i(cx,cy)) or [cx,cy] in world.facts.floors.overrides.get(str(facility.floor_id),{}).get("blocked",[]):
				return "展开或退出区域受墙、地块阻挡：%d,%d" % [cx,cy]
	if facility.definition_id=="core:SE01":
		# Guidance belongs to the desk, not its room label. Preserve real
		# walls (including partial/concave walls and actual doorway gaps).
		var walls: Array = world.facts.floors.overrides.get(str(facility.floor_id),{}).get("wall_edges",[])
		for wall: Dictionary in walls:
			var horizontal: bool=str(wall.axis)=="x"
			var low: float=rect.position.y if horizontal else rect.position.x
			var high: float=rect.end.y if horizontal else rect.end.x
			var across_low: float=rect.position.x if horizontal else rect.position.y
			var across_high: float=rect.end.x if horizontal else rect.end.y
			if float(wall.line)>low and float(wall.line)<high and float(wall.high)>across_low and float(wall.low)<across_high:return "导诊操作区域跨越实际墙体"
	elif not room.is_empty() and not room_contains(room,rect): return "展开、岗位或出口超出本房间"
	var other: String = _blocking_facility(world,int(facility.floor_id),rect,str(facility.id))
	return "" if other.is_empty() else "展开区域有其他实际设施："+other

# Continuation of a preflight in the same synchronous read-only enumeration.
# Actual reserve_facility always calls facility_quote and repeats full preflight.
func _facility_exit_quote(world: WorldState, facility_id: String, actor_id: String, staff_ids: Array, quote: Dictionary) -> Dictionary:
	if not quote.ok or quote.get("unchanged",false) or nominal_query(world): return quote
	var definition: Dictionary = content.facility_definition(world.facts.facilities[facility_id].definition_id)
	var profile: Dictionary = content.definition("facility_fit_profiles",str(definition.get("fit_profile_id","")))
	if profile.get("kind","")!="bed" or profile.get("extent_rule","")!="max_base_and_reclined_body": return quote
	var facility: Dictionary = world.facts.facilities[facility_id]
	var current: Dictionary = world.facts.adaptations.get(facility_id,{})
	var footprint: Array = quote.footprint
	var regions: Array = quote.regions
	var allowed: Array = [actor_id]+staff_ids
	var same_reservation: bool = current.get("kind","")=="facility" and current.get("actor_id","")==actor_id and current.get("staff_ids",[])==staff_ids
	for field: String in ["floor_id","footprint","patient_cell","operator_cells","repair_cell","regions"]:
		same_reservation = same_reservation and current.get(field)!=null and current[field]==quote[field]
	# All current fit/occupancy checks above still run. An identical reservation
	# cannot newly cut another actor's exit: the candidate changes no geometry.
	if same_reservation: return quote
	var candidate: WorldState
	var previous_footprint: Array = facility_layout(world,facility_id).footprint
	var same_footprint: bool = footprint==previous_footprint
	# Bedside use claims do not add passage obstacles. The preflight still
	# checked current bodies, competing uses and the whole placement bundle.
	if facility.definition_id=="core:EQ05" and same_footprint:
		query_counts["bed_unchanged_passage_quotes"] = int(query_counts.get("bed_unchanged_passage_quotes",0))+1
		return quote
	# A real extension may not materialize through any body, including its
	# own nurse/doctor. Permission to use a post is not a collision exception.
	var x: int=int(facility.cell[0]);var y: int=int(facility.cell[1])
	var additions: Array[Rect2]=[]
	if int(footprint[0])>int(previous_footprint[0]): additions.append(Rect2(x+int(previous_footprint[0]),y,int(footprint[0])-int(previous_footprint[0]),int(footprint[1])))
	if int(footprint[1])>int(previous_footprint[1]): additions.append(Rect2(x,y+int(previous_footprint[1]),mini(int(footprint[0]),int(previous_footprint[0])),int(footprint[1])-int(previous_footprint[1])))
	for addition: Rect2 in additions:
		if intersects_actor_body(world,int(facility.floor_id),addition) or _actor_index.sweep_intersects(int(facility.floor_id),addition,""): return {"ok":false,"reason":"护理床新增实体区域仍有实际身体"}
	# Genuine changed bed geometry retains the existing full safety proof.
	# This is not a fallback for unchanged beds or a claim of local expansion.
	var expands: bool = int(footprint[0])>=int(previous_footprint[0]) and int(footprint[1])>=int(previous_footprint[1])
	var candidate_source: Dictionary = {}
	var geometries: Dictionary = {}
	for other: Dictionary in world.facts.actors.values():
		if other.id in allowed or other.location.kind!="floor" or int(other.location.floor_id)!=int(facility.floor_id):
			continue
		var start: Vector2i = Vector2i(roundi(other.location.cell[0]),roundi(other.location.cell[1]))
		var target: Array = exit_cell(world,other,int(facility.floor_id))
		var exit: Vector2i = Vector2i(int(target[0]),int(target[1]))
		var before: Dictionary = _exit_witness(world,other,int(facility.floor_id),start,exit)
		if not before.ok:
			continue
		if same_footprint and _route_avoids_regions(before,regions):
			continue
		if candidate==null:
			var facts: Dictionary = world.facts.duplicate()
			facts.adaptations = world.facts.adaptations.duplicate()
			candidate = WorldState.new(facts)
			candidate.put("adaptations",facility_id,quote)
		var navigation: Dictionary = {}
		if expands:
			# Expansion can only remove routes. Search the original graph with
			# all candidate nodes/edges checked, without replacing the shared
			# live graph for each hypothetical fit. Shrinkage uses a fresh graph.
			navigation = _navigation.query_graphs(self,world,int(facility.floor_id),other,[],{})
			var geometry: RouteClearance = navigation.graph.geometry
			if not same_footprint:
				var id: int = geometry.get_instance_id()
				if not geometries.has(id):
					if candidate_source.is_empty(): candidate_source = RouteClearance.capture_source(self,candidate,int(facility.floor_id))
					begin_route_query(candidate)
					geometries[id] = RouteClearance.new(self,candidate,other,int(facility.floor_id),[],{},false,candidate_source)
					end_route_query()
				geometry = geometries[id]
			navigation.query = RouteClearance.new(self,candidate,other,int(facility.floor_id),[],{},true,geometry.source,geometry)
			navigation.overlay = not same_footprint
		if not _floor_route(candidate,other,int(facility.floor_id),start,exit,[],{},true,navigation,true).ok:
			return {"ok":false,"reason":"展开会切断在院角色的安全出口："+str(other.id)}
	return quote

func _exit_witness(world: WorldState, actor: Dictionary, floor_id: int, start: Vector2i, exit: Vector2i) -> Dictionary:
	# Exit proofs may use any complete legal path. Actual movement keeps its
	# original path selection and FIFO; proposed reservations still get checked.
	var exits: Dictionary = {}
	var key: String = ""
	if not _route_queries.is_empty() and _route_queries.back().world==world:
		exits = _route_queries.back().exits
		key = JSON.stringify([actor.id,floor_id,start.x,start.y,exit.x,exit.y])
		if exits.has(key): return exits[key]
	var result: Dictionary = _navigation.travel_distance(self,world,floor_id,actor,start,exit,true)
	if not result.ready: result = _floor_route(world,actor,floor_id,start,exit,[],{},true)
	if result.ok:
		var size: int = clearance(actor)
		var previous: Rect2 = Rect2(Vector2(start),Vector2.ONE*size)
		var bounds: Rect2 = previous
		var sweeps: Array[Rect2] = [previous]
		var direction: Vector2 = Vector2.ZERO
		for segment: Dictionary in result.path:
			var current: Rect2 = Rect2(Vector2(float(segment.cell[0]),float(segment.cell[1])),Vector2.ONE*size)
			var step: Vector2 = current.position-previous.position
			if step==direction: sweeps[-1] = sweeps[-1].merge(current)
			else: sweeps.append(previous.merge(current))
			direction = step
			bounds = bounds.merge(current)
			previous = current
		result.bounds = bounds
		result.sweeps = sweeps
	if not key.is_empty(): exits[key] = result
	return result

func _route_avoids_regions(witness: Dictionary, regions: Array) -> bool:
	for area: Array in regions:
		var obstacle: Rect2 = Rect2(float(area[0]),float(area[1]),float(area[2]),float(area[3]))
		if not witness.bounds.intersects(obstacle,false): continue
		for sweep: Rect2 in witness.sweeps:
			if sweep.intersects(obstacle,false): return false
	return true

func _adapted_front(facility: Dictionary, footprint: Array, k: int) -> Array:
	var x: int = int(facility.cell[0])
	var y: int = int(facility.cell[1])
	match posmod(int(facility.get("rotation",0)),4):
		1: return [x-k,y]
		2: return [x+maxi(0,int(footprint[0])-k),y-k]
		3: return [x+int(footprint[0]),y+maxi(0,int(footprint[1])-k)]
	return [x,y+int(footprint[1])]

func room_contains(room: Dictionary, rect: Rect2) -> bool:
	if not room.has("cells"):
		return Rect2(float(room.origin[0]),float(room.origin[1]),float(room.size[0]),float(room.size[1])).encloses(rect)
	for x: int in range(floori(rect.position.x),ceili(rect.end.x)):
		for y: int in range(floori(rect.position.y),ceili(rect.end.y)):
			if not [x,y] in room.cells:
				return false
	return true

func exit_cell(world: WorldState, actor: Dictionary, floor_id: int = 1) -> Array:
	var target: Array = world.facts.entry.get("exit_cell",[47,93])
	if floor_id!=1:
		for id: String in world.ids("connectors"):
			if HospitalTransit.has_stop(world.facts.connectors[id],floor_id):
				return world.facts.connectors[id].anchor.duplicate()
	var k: int = clearance(actor)
	var cell := Vector2i(int(target[0]),int(target[1]))
	var plot := Vector2i(floori(float(cell.x)/32.0),floori(float(cell.y)/32.0))
	var limit: Vector2i = (plot+Vector2i.ONE)*32-Vector2i.ONE*k
	if cell.x<=limit.x and cell.y<=limit.y: return target.duplicate()
	var layout: Dictionary = world.facts.floors.overrides.get(str(floor_id),{})
	if [plot.x,plot.y] in layout.get("plots",[]):
		var origin: Vector2i = plot*32
		return [clampi(cell.x,origin.x,limit.x),clampi(cell.y,origin.y,limit.y)]
	return target.duplicate()

func facility_reservation_reason(world: WorldState, facility_id: String, actor_id: String) -> String:
	var owner: Dictionary = world.facts.get("staff_life",{}).get("personal_beds",{}).get(facility_id,{})
	if not owner.is_empty() and owner.staff_id!=actor_id: return "他人个人床"
	var current: Dictionary = world.facts.adaptations.get(facility_id,{})
	return "等待原使用者实际离开后收拢" if not current.is_empty() and current.actor_id!=actor_id else ""

func facility_trip_quote(world: WorldState, facility_id: String, actor_id: String, staff_ids: Array = []) -> Dictionary:
	var fit: Dictionary = facility_quote(world,facility_id,actor_id,staff_ids)
	if not fit.ok: return fit
	var layout: Dictionary = facility_layout(world,facility_id)
	if world.facts.facilities[facility_id].definition_id!=str(content.balance.staff_sleep.bed_definition_id):
		# A fixed public object only contributes short-lived use occupancy. That
		# occupancy does not change the structural navigation problem.
		var target: Array = fit.get("patient_cell",layout.patient_cell)
		var forward: Dictionary = {"ok":true,"travel_ticks":0} if at(world,actor_id,int(layout.floor_id),target) else route_cost(world,actor_id,int(layout.floor_id),target)
		if not forward.ok or not forward.has("travel_ticks"): return {"ok":false,"reason":forward.get("reason","实际设施行程无法估计")}
		return {"ok":true,"facility_id":facility_id,"floor_id":int(layout.floor_id),"cell":target.duplicate(),"patient_cell":target.duplicate(),"travel_ticks":int(forward.travel_ticks),"fit":fit}
	# Long-term personal-bed assignment still owns the original lawful round
	# trip. It shares this helper, but is not a public-facility selection.
	var facts: Dictionary = world.facts.duplicate()
	facts.adaptations = world.facts.adaptations.duplicate()
	facts.actors = world.facts.actors.duplicate()
	facts.actors[actor_id] = world.facts.actors[actor_id].duplicate(true)
	var candidate: WorldState = WorldState.new(facts)
	if not fit.get("unchanged",false):
		var adaptation: Dictionary = fit.duplicate(true)
		adaptation.erase("ok")
		adaptation.owner_id = "public_trip_preview"
		candidate.put("adaptations",facility_id,adaptation)
		layout = facility_layout(candidate,facility_id)
	prepare_projection(world,candidate,[facility_id])
	begin_route_query(candidate,{},false)
	var forward: Dictionary = _route_result(candidate,actor_id,int(layout.floor_id),layout.patient_cell,[],{},true,true)
	end_route_query()
	if not forward.ok or not forward.has("travel_ticks"): return {"ok":false,"reason":forward.get("reason","实际设施行程无法估计")}
	var origin: Dictionary = world.facts.actors[actor_id].location
	candidate.facts.actors[actor_id].location = {"kind":"floor","floor_id":int(layout.floor_id),"cell":layout.patient_cell.duplicate(),"height_m":0.0}
	begin_route_query(candidate,{},false)
	var back: Dictionary = _route_result(candidate,actor_id,int(origin.floor_id),origin.cell,[],{},true,true)
	end_route_query()
	if not back.ok: return {"ok":false,"reason":"设施没有合法返回路线"}
	return {"ok":true,"facility_id":facility_id,"floor_id":int(layout.floor_id),"cell":layout.patient_cell.duplicate(),"patient_cell":layout.patient_cell.duplicate(),"travel_ticks":int(forward.travel_ticks),"fit":fit}

func reserve_facility(world: WorldState, facility_id: String, actor_id: String, owner_id: String, staff_ids: Array = []) -> String:
	var reason: String = facility_reservation_reason(world,facility_id,actor_id)
	if not reason.is_empty():
		return reason
	var current: Dictionary = world.facts.adaptations.get(facility_id,{})
	if not current.is_empty():
		if current.staff_ids==staff_ids:
			if current.owner_id!=owner_id:
				current.owner_id = owner_id
				reservation_changed(world,facility_id)
			return ""
	var quote: Dictionary = facility_quote(world,facility_id,actor_id,staff_ids)
	if not quote.ok:
		return quote.reason
	if quote.get("unchanged",false):
		return ""
	quote.erase("ok")
	quote.owner_id = owner_id
	var before: Dictionary = facility_layout(world,facility_id)
	world.put("adaptations",facility_id,quote)
	reservation_changed(world,facility_id)
	_facility_layout_changed(world,before,facility_layout(world,facility_id))
	return ""

func _facility_layout_changed(world: WorldState, before: Dictionary, after: Dictionary) -> void:
	public_areas.facility_changed(world,before,after)
	if guidance_queue_provider==null:return
	var provider: RefCounted=guidance_queue_provider.get_ref()
	if provider!=null and provider.has_method("facility_layout_changed"):provider.facility_layout_changed(world,before,after)

func grant_facility_access(world: WorldState, facility_id: String, staff_id: String) -> void:
	var reservation: Dictionary = world.facts.adaptations.get(facility_id,{})
	if reservation.is_empty() or staff_id in reservation.staff_ids: return
	reservation.staff_ids.append(staff_id)
	reservation_changed(world,facility_id)

# Ordinary consultation posts remain usable while the same doctor stays at work.
# Expanded bodies and every active service retain the original reservation rules.
func ordinary_consultation_regions(facility: Dictionary) -> Array:
	if facility.get("definition_id","")!="core:FUR02": return []
	var cell: Array = facility.cell
	var size: Array = facility.footprint
	var patient: Array = facility.patient_cell
	var repair: Array = facility.repair_cell
	var regions: Array = [[cell[0],cell[1],size[0],size[1]],[patient[0],patient[1],1,1],[repair[0],repair[1],1,1]]
	for point: Array in facility.operator_cells: regions.append([point[0],point[1],1,1])
	return regions

func _ordinary_consultation_reservation(world: WorldState, reservation: Dictionary) -> bool:
	if reservation.kind!="facility" or reservation.owner_id!=reservation.actor_id: return false
	var facility: Dictionary = world.facts.facilities.get(reservation.facility_id,{})
	var regions: Array = ordinary_consultation_regions(facility)
	if regions.is_empty() or regions!=reservation.regions: return false
	for key: String in ["floor_id","footprint","patient_cell","operator_cells","repair_cell"]:
		if facility.get(key)!=reservation.get(key): return false
	return true

func _at_ordinary_operator_post(actor: Dictionary, reservation: Dictionary) -> bool:
	if actor.location.kind!="floor" or int(actor.location.floor_id)!=int(reservation.floor_id): return false
	var rectangle: Rect2 = body_rectangle(actor)
	for point: Array in reservation.operator_cells:
		if Rect2(float(point[0]),float(point[1]),1,1).encloses(rectangle): return true
	return false

func _occupies_adaptation(actor: Dictionary, reservation: Dictionary) -> bool:
	if actor.location.kind!="floor" or int(actor.location.floor_id)!=int(reservation.floor_id): return false
	var body: Rect2 = body_rectangle(actor)
	for area: Array in reservation.regions:
		if body.intersects(Rect2(float(area[0]),float(area[1]),float(area[2]),float(area[3])),false): return true
	return false

func release_adaptations(world: WorldState) -> void:
	var ids: Array=world.ids("adaptations")
	if ids.is_empty(): return
	var tickets: Dictionary=world.facts.tickets
	var sessions: Dictionary=world.facts.sessions
	var preparations: Dictionary=world.facts.preparations
	var stays: Dictionary=world.facts.ward_stays
	var staff_reservations: Dictionary=world.facts.get("staff_life",{}).get("reservations",{})
	for id: String in ids:
		var reservation: Dictionary = world.facts.adaptations[id]
		if reservation.kind=="facility":
			var owner: String=reservation.owner_id
			if tickets.has(owner) or sessions.has(owner) or preparations.has(owner) or stays.has(owner) or staff_reservations.has(id) or HospitalVisitQueues.owns_reservation(world,reservation): continue
		if _occupies_adaptation(world.facts.actors[reservation.actor_id],reservation): continue
		var inside: bool = false
		var ordinary_consultation: bool = not reservation.staff_ids.is_empty() and _ordinary_consultation_reservation(world,reservation)
		for participant_id: String in reservation.staff_ids:
			if participant_id==reservation.actor_id: continue
			var participant: Dictionary = world.facts.actors[participant_id]
			if ordinary_consultation and _at_ordinary_operator_post(participant,reservation): continue
			if _occupies_adaptation(participant,reservation):
				inside = true
				break
		if not inside:
			var before: Dictionary=facility_layout(world,id) if reservation.kind=="facility" and world.facts.facilities.has(id) else reservation
			world.erase("adaptations",id)
			reservation_changed(world,id)
			if reservation.kind=="facility" and world.facts.facilities.has(id):
				_facility_layout_changed(world,before,facility_layout(world,id))
				facility_vacated.emit(world,id)

func _door_span(actor: Dictionary, door: Dictionary) -> int:
	return maxi(int(door.span),ceili((passage_width(actor)+float(content.balance.door_safety_margin_m))/CELL_METERS))

func door_quote(world: WorldState, actor: Dictionary, floor_id: int, door: Dictionary, members: Array = []) -> Dictionary:
	var width: float = passage_width(actor)
	for id: String in members:
		width = maxf(width,passage_width(world.facts.actors[id]))
	var definition: Dictionary = content.definition("doors",door.definition_id)
	var width_with_margin: float = width+float(content.balance.door_safety_margin_m)
	var span: int = maxi(int(door.span),ceili(width_with_margin/CELL_METERS))
	var opening: Rect2 = _door_rect(door,span)
	var geometry: FloorStaticGeometry = _navigation.floor_geometry(self,world,floor_id)
	var reason: String = geometry.opening_reason(floor_id,door,opening,ceili(width/CELL_METERS))
	if not reason.is_empty(): return {"ok":false,"reason":reason}
	return {"ok":true,"span":span,"clear_width_m":maxf(float(definition.clear_width_m),width_with_margin)}

# Construction records actual use after the collision operation has committed.
# Only motion across a cell boundary can cross a room's wall line.
func record_door_crossing(world: WorldState, floor_id: int, before: Rect2, after: Rect2) -> void:
	var source: Vector2 = before.get_center().floor()
	var destination: Vector2 = after.get_center().floor()
	if source==destination: return
	var doors: Array = world.facts.floors.overrides.get(str(floor_id),{}).get("doors",[])
	if doors.is_empty(): return
	var floor: FloorStaticGeometry = _navigation.floor_geometry(self,world,floor_id)
	var bounds: Rect2 = before.merge(after)
	if source.y!=destination.y: floor.mark_crossings(doors,floor.horizontal_door_lines,int(source.y),int(destination.y),bounds)
	if source.x!=destination.x: floor.mark_crossings(doors,floor.vertical_door_lines,int(source.x),int(destination.x),bounds)

func _door_rect(door: Dictionary, span: int) -> Rect2:
	return Rect2(float(door.cell[0]),float(door.cell[1]),float(span) if door.axis=="x" else 1.0,1.0 if door.axis=="x" else float(span))

# Immutable journey membership is bound once. Each step publishes only its
# occupied trail; no follower is queried for movement permission.
func walking_speed(actor: Dictionary) -> float:
	var dimensions: Dictionary = content.actor_body(actor) if actor.has("_convoy_body") else body(actor)
	var k: int = ceili(maxf(float(dimensions.width_m),float(dimensions.depth_m))/CELL_METERS)
	return float(content.balance.movement_speeds[str(k)])

func _sync_convoys(world: WorldState) -> void:
	for owner: String in _convoy_members.keys():
		if not world.facts.moves.get(owner,{}).has("convoy"):
			_end_convoy(world,{"actor_id":owner,"members":_convoy_members[owner]})
	movement._ensure_membership(world)
	var owners: Dictionary = {}
	for membership: Dictionary in movement._member_owners.values(): owners[membership.owner] = true
	for owner: String in owners:
		var journey: Dictionary = world.facts.moves.get(owner,{})
		if journey.has("convoy"): _sync_convoy(world,journey)

func _sync_convoy(world: WorldState, journey: Dictionary) -> void:
	var owner: String = str(journey.actor_id)
	if not _convoy_members.has(owner):
		_convoy_members[owner] = journey.members.duplicate()
		for id: String in journey.members:
			_convoy_owner[id] = owner
			if id!=owner: _actor_index.remove(id)
	var actor: Dictionary = world.facts.actors[owner]
	var regions: Array[Rect2] = ConvoyTrail.ground_regions(world,actor,journey.convoy)
	_actor_index.update_compound(owner,int(journey.convoy.floor_id),regions)

func _end_convoy(world: WorldState, journey: Dictionary) -> void:
	var owner: String = str(journey.actor_id)
	var former: Array = _convoy_members.get(owner,journey.get("members",[owner])).duplicate()
	_convoy_members.erase(owner)
	for id: String in former:
		_convoy_owner.erase(id)
		if world.facts.actors.has(id): _sync_actor(world,id)
