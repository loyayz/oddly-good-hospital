extends RefCounted

# World-space Vector2 coordinates must leave bodies clear after float rounding.
const BODY_GAP: float = 0.001

# Queue geometry uses the actual bodies and their four cardinal shapes.
# Each service provides the edge that starts the queue and the local width.
static func snake(facility: Dictionary, bodies: Array, setback: float = 0.0) -> Dictionary:
	return _fill(facility_layout(facility,setback),bodies)

static func facility_layout(facility: Dictionary, setback: float = 0.0) -> Dictionary:
	var turn: int=posmod(int(facility.get("rotation",0)),4)
	var front: Vector2=[Vector2.DOWN,Vector2.LEFT,Vector2.UP,Vector2.RIGHT][turn]
	var right:=Vector2(front.y,-front.x)
	var origin:=Vector2(float(facility.cell[0]),float(facility.cell[1]))
	var size:=Vector2(float(facility.footprint[0]),float(facility.footprint[1]))
	var edge: Vector2=origin
	match turn:
		0:edge+=Vector2(size.x*0.5,size.y)
		1:edge+=Vector2(0,size.y*0.5)
		2:edge+=Vector2(size.x*0.5,0)
		3:edge+=Vector2(size.x,size.y*0.5)
	var width: float=size.x if front.x==0 else size.y
	var result: Dictionary = _start(edge+front*setback,front,right,width)
	result.floor_id=facility.get("floor_id",0)
	if setback==0.0:
		result.origin=origin
		result.size=size
		result.rotation=turn
		result.front_anchor=facility.get("queue_front_cell",[])
	return result

static func from_edge(edge: Vector2, front: Vector2, right: Vector2, width: float, bodies: Array) -> Dictionary:
	return _fill(_start(edge,front,right,width),bodies)

static func _start(edge: Vector2, front: Vector2, right: Vector2, width: float) -> Dictionary:
	return {"placements":[],"front":front,"right":right,"edge":edge,"width":width,"row":0,"row_top":0.0,"bottom":0.0,"single":false}

static func _fill(result: Dictionary, bodies: Array) -> Dictionary:
	for body: Dictionary in bodies:
		var placement: Dictionary=snake_append(result,body)
		if placement.is_empty():return {}
		snake_accept(result,placement)
	return result

# Read-only probe: a walking visitor must not alter the accepted queue.
static func snake_append(packing: Dictionary, body: Dictionary) -> Dictionary:
	if packing.is_empty() or body.get("shapes",[]).size()!=4:return {}
	var front: Vector2=packing.front
	var right: Vector2=packing.right
	var rows: Array=packing.placements
	var row: int=int(packing.row)
	var row_top: float=float(packing.row_top)
	var single: bool=false
	var direction: float=1.0 if row%2==0 else -1.0
	var facing: float=atan2(-front.x,-front.y)
	var shape: Rect2=_snake_shape(body,facing)
	var size: Vector2=_snake_size(shape,right,front)
	var local: Rect2
	if rows.is_empty():
		# The existing service anchor is a cell-envelope origin, not a body
		# edge. Borrow only its normal coordinate; the actual body remains
		# centered on the desk and retains its own engine shape offset.
		var anchor: Array=packing.get("front_anchor",[])
		if packing.has("origin") and body.has("clearance"):
			var k: int=int(body.clearance)
			var origin: Vector2=packing.origin
			var extent: Vector2=packing.size
			match int(packing.rotation):
				1:anchor=[origin.x-k,origin.y]
				2:anchor=[origin.x,origin.y-k]
				3:anchor=[origin.x+extent.x,origin.y]
				_:anchor=[origin.x,origin.y+extent.y]
		if anchor.size()==2:
			var anchor_point:=Vector2(float(anchor[0]),float(anchor[1]))
			var shape_front: float=shape.position.dot(front)+minf(0.0,shape.size.x*front.x)+minf(0.0,shape.size.y*front.y)
			row_top=anchor_point.dot(front)-Vector2(packing.edge).dot(front)+shape_front
		local=Rect2(Vector2(-size.x*0.5,row_top),size)
		if body.has("frozen_cell"):
			# An already working service retains its exact original point and
			# orientation. Its physical body, not its old integer reservation box,
			# supplies the geometry for the remaining actual queue.
			facing=float(body.frozen_facing)
			shape=body.frozen_shape
			size=_snake_size(shape,right,front)
			var fixed:=Vector2(float(body.frozen_cell[0]),float(body.frozen_cell[1]))
			var low: Vector2=fixed+shape.position-Vector2(packing.edge)
			var high: Vector2=low+shape.size
			local=Rect2(Vector2(minf(low.dot(right),high.dot(right)),minf(low.dot(front),high.dot(front))),size)
			row_top=local.position.y
	else:
		var previous: Rect2=rows.back().local_rect
		var lateral_facing: float=atan2(-right.x*direction,-right.y*direction)
		var lateral_shape: Rect2=_snake_shape(body,lateral_facing)
		var lateral_size: Vector2=_snake_size(lateral_shape,right,front)
		# A desk too narrow for two actual adjacent bodies is a single
		# file, left aligned with its predecessor rather than edge zigzags.
		single=previous.size.x+lateral_size.x+BODY_GAP>float(packing.width)+0.000001
		if single:
			# This pair needs a single-file step; it does not lock later
			# smaller people into that mode. A vertical step begins a new
			# actual row, so later sideward placement stays below prior rows.
			row+=1
			row_top=float(packing.bottom)+BODY_GAP
			local=Rect2(Vector2(previous.position.x,row_top),size)
		else:
			facing=lateral_facing
			shape=lateral_shape
			size=lateral_size
			var x: float=previous.end.x+BODY_GAP if direction>0 else previous.position.x-size.x-BODY_GAP
			# Left edge in the patient's facing frame: bottom for left-facing
			# people, top for right-facing people. Large bodies use real depth.
			var y: float=previous.end.y-size.y if direction>0 else previous.position.y
			local=Rect2(Vector2(x,maxf(row_top,y)),size)
			if local.end.x>float(packing.width)*0.5+0.000001 or local.position.x< -float(packing.width)*0.5-0.000001:
				row+=1
				row_top=float(packing.bottom)+BODY_GAP
				facing=atan2(-front.x,-front.y)
				shape=_snake_shape(body,facing)
				size=_snake_size(shape,right,front)
				# Alternating rows begin at the actual desk edge. An oversized
				# body may extend beyond it, never shrink to a nominal grid cell.
				x=float(packing.width)*0.5-size.x if row%2==1 else -float(packing.width)*0.5
				local=Rect2(Vector2(x,row_top),size)
	var a: Vector2=packing.edge+right*local.position.x+front*local.position.y
	var b: Vector2=packing.edge+right*local.end.x+front*local.end.y
	var rect:=Rect2(a.min(b),(a-b).abs())
	var cell: Vector2=rect.position-shape.position
	if rows.is_empty() and body.has("frozen_cell"):
		cell=Vector2(float(body.frozen_cell[0]),float(body.frozen_cell[1]))
		rect=Rect2(cell+shape.position,shape.size)
	return {"cell":[cell.x,cell.y],"facing":facing,"rect":rect,"row":row,"local_rect":local,"row_top":row_top,"single":single}

# Only an actual accepted queue member is appended. This is deliberately
# separate from snake_append, which is safe to use for a destination probe.
static func snake_accept(packing: Dictionary, placement: Dictionary) -> void:
	packing.placements.append(placement)
	packing.row=int(placement.row)
	packing.row_top=float(placement.row_top)
	packing.single=bool(placement.single)
	packing.bottom=maxf(float(packing.bottom),float(placement.local_rect.end.y))

static func snake_next(facility: Dictionary, bodies: Array, body: Dictionary) -> Dictionary:
	return snake_append(snake(facility,bodies),body)

# The service post is exactly the first actual-body placement of the same snake.
static func patient_post(facility: Dictionary, body: Dictionary) -> Dictionary:
	return snake_next(facility,[],body)

static func approach_cells(layout: Dictionary, origin: Vector2, clearance: int) -> Array[Vector2i]:
	var edge: Vector2=layout.edge
	var front: Vector2=layout.front
	var right: Vector2=layout.right
	var half_width: float=float(layout.width)*0.5
	var envelope:=Vector2.ONE*clearance
	var inner: float=-half_width-minf(0.0,envelope.dot(right))
	var lateral: float=clampf((origin-edge).dot(right),maxf(1.0-half_width,inner),half_width+2.0)
	var along_side: float=clampf((origin-edge).dot(right),maxf(1.0-half_width,inner),half_width+3.0)
	var depth: Vector2=front*maxf(2.0,-envelope.dot(front))
	var center: Vector2=right*maxf(0.0,inner)
	var result: Array[Vector2i]=[]
	for point: Vector2 in [origin,edge+depth+right*along_side,edge+depth+right*lateral,edge+depth+right*(half_width+2.0),edge+depth+center,edge+front*3.0,edge+front]:
		var cell:=Vector2i(point.round())
		if not cell in result and _origin_inside(Vector2(cell),edge,front,right,half_width) and _body_clear(Rect2(Vector2(cell),envelope),edge,front,right,half_width):
			result.append(cell)
	return result

static func _origin_inside(origin: Vector2, edge: Vector2, front: Vector2, right: Vector2, half_width: float) -> bool:
	var delta: Vector2=origin-edge
	var forward: float=delta.dot(front)
	var lateral: float=delta.dot(right)
	return forward>=0.0 and forward<=half_width+4.0 and lateral>= -half_width and lateral<=half_width+3.0

static func _body_clear(body: Rect2, edge: Vector2, front: Vector2, right: Vector2, half_width: float) -> bool:
	# The inner edges separate standing bodies from the venue's service space.
	var low: Vector2=body.position-edge
	var high: Vector2=body.end-edge
	return minf(low.dot(front),high.dot(front))>=0.0 and minf(low.dot(right),high.dot(right))>= -half_width

static func area_destination(layout: Dictionary) -> Dictionary:
	var edge: Vector2=layout.edge
	var front: Vector2=layout.front
	var right: Vector2=layout.right
	return {"floor_id":layout.floor_id,"edge":[edge.x,edge.y],"front":[front.x,front.y],"right":[right.x,right.y],"half_width":float(layout.width)*0.5}

static func _actor_inside(space: HospitalSpace, actor: Dictionary, origin: Vector2, edge: Vector2, front: Vector2, right: Vector2, half_width: float) -> bool:
	return _origin_inside(origin,edge,front,right,half_width) and _body_clear(space._actor_rect(actor,origin),edge,front,right,half_width)

static func reached_area(space: HospitalSpace, actor: Dictionary, destination: Dictionary) -> bool:
	var location: Dictionary = actor.location
	if location.kind!="floor" or destination.floor_id!=location.floor_id: return false
	var half_width: float=destination.half_width
	if destination.has("tail"):
		var tail: Array=destination.tail
		var body: Rect2=space.body_rectangle(actor)
		if not Rect2(tail[0],tail[1],tail[2],tail[3]).has_point(body.get_center()): return false
		return _body_clear(body,ConvoyTrail.point(destination.edge),ConvoyTrail.point(destination.front),ConvoyTrail.point(destination.right),half_width)
	var origin:=ConvoyTrail.point(location.cell)
	var edge:=ConvoyTrail.point(destination.edge)
	var front:=ConvoyTrail.point(destination.front)
	var delta:=origin-edge
	var forward: float=delta.dot(front)
	if forward<0.0 or forward>half_width+4.0: return false
	var right:=ConvoyTrail.point(destination.right)
	var lateral: float=delta.dot(right)
	return lateral>= -half_width and lateral<=half_width+3.0 and _body_clear(space._actor_rect(actor,origin),edge,front,right,half_width)

static func mark_approach(world: WorldState, actor_id: String, layout: Dictionary, cell: Array) -> void:
	var movement: Dictionary=world.facts.moves.get(actor_id,{})
	var waypoint: Dictionary=movement.get("route_waypoint",{})
	if waypoint.get("floor_id")==layout.floor_id and waypoint.get("cell")==cell:
		movement.queue_approach=area_destination(layout)
	elif movement.get("target_floor")==layout.floor_id and movement.get("target_cell")==cell:
		movement.queue_goal=area_destination(layout)

static func approach_point(space: HospitalSpace, world: WorldState, actor_id: String, layout: Dictionary) -> Array:
	var actor: Dictionary=world.facts.actors[actor_id]
	var floor_id: int=int(layout.floor_id)
	var origin: Vector2=ConvoyTrail.point(actor.location.cell) if int(actor.location.get("floor_id",0))==floor_id else Vector2(layout.edge)-Vector2(layout.front)
	var geometry: RouteClearance=space.navigation.structural_clearance(world,actor,floor_id)
	for cell: Vector2i in approach_cells(layout,origin,space.clearance(actor)):
		var rect: Rect2=space._actor_rect(actor,Vector2(cell))
		if geometry.rectangle_reason(rect).is_empty() and space._dynamic_clear(world,actor_id,floor_id,rect,[],false,true):
			return [cell.x,cell.y]
	return []

# The queue area and the tail are separate walking destinations. Every
# caller waits for the entire party's current walk to end before reading a spot.
static func advance(space: HospitalSpace, world: WorldState, layout: Dictionary, line: Array, party: Variant, actors: Array, progress: Dictionary, points: Callable, walk: Callable, joining: bool = false) -> bool:
	var floor_id: int=int(layout.floor_id)
	for id: String in actors:
		var actor: Dictionary=world.facts.actors[id]
		if actor.location.kind!="floor" or actor.get("posture","standing")!="standing": return false
		var movement: Variant=world.facts.moves.get(id)
		if movement!=null and not HospitalTransit.waiting_on_floor(movement,int(actor.location.floor_id)): return false
	var index: int=-1 if joining else line.find(party)
	if index==0: return true
	var edge: Vector2=layout.edge
	var arrival: Dictionary=progress.get("queue_area",{})
	var same_area: bool=arrival.get("floor_id",0)==floor_id and arrival.get("x")==edge.x and arrival.get("y")==edge.y
	# A standing member keeps the position until a predecessor leaves or the
	# layout changes. Advancing the line is an actual walk, just like joining.
	if index>0 and same_area and arrival.get("index",-1)==index: return true
	if index<0 and not same_area:
		for id: String in actors:
			var actor: Dictionary=world.facts.actors[id]
			if int(actor.location.floor_id)==floor_id and _actor_inside(space,actor,ConvoyTrail.point(actor.location.cell),edge,layout.front,layout.right,float(layout.width)*0.5): continue
			var cell: Array=approach_point(space,world,id,layout)
			if not cell.is_empty():
				walk.call(id,floor_id,cell)
				mark_approach(world,id,layout,cell)
			return false
		progress.queue_area={"floor_id":floor_id,"x":edge.x,"y":edge.y}
	if joining:
		if not _walk_to_lift_tail(space,world,layout,points.call(),walk): return false
	elif not take_place(space,world,floor_id,points.call(),walk): return false
	if index<0:
		index=line.size()
		line.append(party)
	progress.queue_area={"floor_id":floor_id,"x":edge.x,"y":edge.y,"index":index}
	return true

static func _walk_to_lift_tail(space: HospitalSpace, world: WorldState, layout: Dictionary, points: Dictionary, walk: Callable) -> bool:
	if points.is_empty(): return false
	var arrived: bool=true
	for id: String in points:
		var place: Dictionary=points[id]
		if place.is_empty(): return false
		var rect: Rect2=place.rect
		var actor: Dictionary=world.facts.actors[id]
		var body: Rect2=space.body_rectangle(actor)
		if actor.location.floor_id==layout.floor_id and _inside_tail(body,rect,layout.edge,layout.front,layout.right,float(layout.width)*0.5): continue
		arrived=false
		var cell: Array=_lift_tail_goal(space,world,id,layout,place,body)
		if cell.is_empty(): continue
		walk.call(id,int(layout.floor_id),cell)
		var movement: Dictionary=world.facts.moves[id]
		if movement.get("route_waypoint",{}).get("cell",[])==cell:
			var target: Dictionary=area_destination(layout)
			target.tail=[rect.position.x,rect.position.y,rect.size.x,rect.size.y]
			movement.queue_approach=target
	return arrived

static func _inside_tail(body: Rect2, tail: Rect2, edge: Vector2, front: Vector2, right: Vector2, half_width: float) -> bool:
	return tail.has_point(body.get_center()) and _body_clear(body,edge,front,right,half_width)

static func _lift_tail_goal(space: HospitalSpace, world: WorldState, id: String, layout: Dictionary, place: Dictionary, current_body: Rect2) -> Array:
	var rect: Rect2=place.rect
	var floor_id: int=layout.floor_id
	var centers: Rect2=rect.grow(-BODY_GAP)
	# A body in this intersection blocks the centre and every possible edge
	# placement. Recheck its live bounds and the approaching party's exclusions.
	var common:=Rect2(centers.end-current_body.size*0.5,current_body.size-centers.size).grow(-BODY_GAP*0.125)
	if common.has_area(): common=common.intersection(rect)
	var held: Variant=space._queue_obstructions.get(id)
	if held!=null and not held.approaching and common.has_area():
		space._ensure_actor_index(world)
		if _standing_blocker(space,world,id,held.actor_id,floor_id,common): return []
	if _ready_for_place(space,world,id,floor_id,rect): return place.cell
	# The preceding person may stand off centre. Try the near and far edges
	# of this same slot with the real body, leaving the boarding lane clear.
	var actor: Dictionary=world.facts.actors[id]
	# Every off-centre candidate covers this intersection. The obstruction
	# just witnessed at the nominal slot can rule them all out in one check.
	var obstruction: Variant=space._queue_obstructions.get(id)
	var standing_body:=Rect2()
	if obstruction!=null:
		if not obstruction.approaching:
			var record: BodyIndex.Record=space._actor_index.record(obstruction.actor_id)
			if record.regions.is_empty(): standing_body=record.rect
		if common.has_area():
			var other: String=obstruction.actor_id
			if not obstruction.approaching:
				if space._actor_index.overlaps(other,floor_id,common): return []
			elif space._actor_index.overlaps(other,floor_id,common.grow(8.0)) and _walk_targets_place(space,world,other,floor_id,common,world.facts.moves[other]): return []
	var shape: Rect2=space._actor_rect(actor,Vector2.ZERO)
	var nearest: Vector2=current_body.get_center().clamp(centers.position,centers.end)
	for center: Vector2 in [nearest,centers.position,centers.end,Vector2(centers.position.x,centers.end.y),Vector2(centers.end.x,centers.position.y)]:
		var origin: Vector2=center-shape.get_center()
		var body:=Rect2(origin+shape.position,shape.size)
		# None of the alternatives can move the body just observed at the tail.
		if standing_body.has_area() and standing_body.intersects(body,false): continue
		if _body_clear(body,layout.edge,layout.front,layout.right,float(layout.width)*0.5) and _ready_for_place(space,world,id,floor_id,body):
			return [origin.x,origin.y]
	return []

static func take_place(space: HospitalSpace, world: WorldState, floor_id: int, points: Dictionary, walk: Callable) -> bool:
	if points.is_empty(): return false
	var settled: bool = true
	for id: String in points:
		var point: Dictionary = points[id]
		if point.is_empty(): return false
		if space.at(world,id,floor_id,point.cell):
			settled = settle(space,world,id,floor_id,point) and settled
			continue
		settled = false
		if _ready_for_place(space,world,id,floor_id,point.rect): walk.call(id,floor_id,point.cell)
	return settled

static func _standing_blocker(space: HospitalSpace, world: WorldState, id: String, other: String, floor_id: int, place: Rect2) -> bool:
	if other==id: return false
	var journey: Variant=world.facts.moves.get(id)
	if journey!=null and journey.has("members") and other in journey.members: return false
	var projection: Dictionary=space._actor_exclusion_scope(world)
	return (projection.is_empty() or not other in projection.actor_exclusions) and space._actor_index.overlaps(other,floor_id,place)

static func _ready_for_place(space: HospitalSpace, world: WorldState, id: String, floor_id: int, place: Rect2) -> bool:
	space._ensure_actor_index(world)
	var index: BodyIndex = space._actor_index
	var previous: Variant = space._queue_obstructions.get(id)
	if previous!=null and previous.approaching:
		var other: String = previous.actor_id
		if index.overlaps(other,floor_id,place.grow(8.0)):
			var approach: Variant = world.facts.moves.get(other)
			if approach!=null and _walk_targets_place(space,world,other,floor_id,place,approach): return false
	if previous!=null:
		var other: String = previous.actor_id
		if not previous.approaching and _standing_blocker(space,world,id,other,floor_id,place): return false
		space._queue_obstructions.erase(id)
	var journey: Variant = world.facts.moves.get(id)
	var members: Array = journey.get("members",[]) if journey!=null else []
	var projection: Dictionary = space._actor_exclusion_scope(world)
	var ignored: Array = members if projection.is_empty() else members+projection.actor_exclusions
	# Both exact tests use the same live floor and rectangle. Their exclusion
	# rules differ for projected actors, and only a standing body is remembered.
	var nearby: Array = index._query(floor_id,place)
	var blocker: String = index.first_overlap(floor_id,place,id,ignored,nearby)
	if not blocker.is_empty():
		space._queue_obstructions[id]={"actor_id":blocker,"approaching":false}
		return false
	if index.sweep_intersects(floor_id,place,id,members,nearby): return false
	var actor: Dictionary = world.facts.actors[id]
	var geometry: RouteClearance = space.navigation.structural_clearance(world,actor,floor_id) if journey==null else space.movement._route_geometry(world,actor,floor_id)
	if not geometry.rectangle_reason(place).is_empty(): return false
	blocker = _local_approach_in_progress(space,world,id,floor_id,place)
	if blocker.is_empty(): return true
	space._queue_obstructions[id]={"actor_id":blocker,"approaching":true}
	return false

# A real local walk toward this part of the tail runs to its end before
# another party sets out for the same space. Distant trips claim no place.
static func _local_approach_in_progress(space: HospitalSpace, world: WorldState, actor_id: String, floor_id: int, place: Rect2) -> String:
	var index: BodyIndex = space._actor_index
	var area: Rect2 = place.grow(8.0)
	var ids: Array = index._query(floor_id,area)
	ids.sort()
	var moves: Dictionary = world.facts.moves
	for id: String in ids:
		if id==actor_id: continue
		var move: Variant = moves.get(id)
		if move!=null and index.overlaps(id,floor_id,area) and _walk_targets_place(space,world,id,floor_id,place,move): return id
	return ""

static func _walk_targets_place(space: HospitalSpace, world: WorldState, id: String, floor_id: int, place: Rect2, move: Dictionary) -> bool:
	if move.is_empty() or int(move.get("route_retry_tick",0))>world.sim_tick: return false
	var waypoint: Variant = move.get("route_waypoint")
	var target: Array
	if waypoint!=null and int(waypoint.get("floor_id",0))==floor_id:
		target=waypoint.cell
	elif int(move.target_floor)==floor_id:
		target=move.target_cell
	elif int(move.cursor)<move.path.size()-1 and move.path[-1].kind=="connector" and move.path[-2].kind=="floor":
		target=move.path[-2].cell
	else: return false
	return not target.is_empty() and place.grow(-0.0001).intersects(space._actor_rect(world.facts.actors[id],ConvoyTrail.point(target)),false)

static func is_head(line: Array, party: Variant) -> bool:
	return not line.is_empty() and line.front()==party

static func settle(space: HospitalSpace, world: WorldState, actor_id: String, floor_id: int, point: Dictionary) -> bool:
	var movement: Dictionary = world.facts.moves.get(actor_id,{})
	var local: Dictionary = movement.get("local_move",{})
	if movement.get("route_pending",false) or movement.has("detour") or local.has("retreat") or local.has("corridor"): return false
	if movement.has("convoy"):
		# A formation preserves the actual headings of the members along its trail.
		return true
	var actor: Dictionary = world.facts.actors[actor_id]
	if not space._dynamic_clear(world,actor_id,floor_id,space._actor_rect(actor,ConvoyTrail.point(point.cell),point.facing)): return false
	if float(actor.facing)!=float(point.facing):
		actor.facing=point.facing
		space.sync_actor(world,actor_id)
	return true

static func _snake_shape(body: Dictionary, facing: float) -> Rect2:
	return body.shapes[posmod(roundi(facing/(PI*0.5)),4)]

static func _snake_size(shape: Rect2, right: Vector2, front: Vector2) -> Vector2:
	return Vector2(absf(right.x)*shape.size.x+absf(right.y)*shape.size.y,absf(front.x)*shape.size.x+absf(front.y)*shape.size.y)
