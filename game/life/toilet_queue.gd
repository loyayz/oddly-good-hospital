class_name HospitalToiletQueue
extends RefCounted

const PhysicalQueue = preload("res://game/building/physical_queue.gd")

var space: HospitalSpace

func _init(geometry: HospitalSpace) -> void:
	space=geometry

func ensure(world: WorldState) -> void:
	if not world.facts.waiting_life.has("toilet_queues"): world.facts.waiting_life.toilet_queues={}

func choose(world: WorldState, actor_id: String, excluded: Array, rooms_by_body: Variant = null) -> String:
	var actor: Dictionary = world.facts.actors[actor_id]
	if actor.location.kind!="floor": return ""
	var floor_id: int = int(actor.location.floor_id)
	var ids: Array
	if rooms_by_body==null or not excluded.is_empty():
		ids = _usable_rooms(world,actor_id,floor_id,excluded)
	else:
		# Within one waiting pass, only actual use and queues change. The
		# same fixtures fit the same body on this floor for each initial choice.
		var key: Array = [floor_id,space.body(actor),space.clearance(actor)]
		if not rooms_by_body.has(key): rooms_by_body[key] = _usable_rooms(world,actor_id,floor_id,excluded)
		ids = rooms_by_body[key]
	return str(ids[world.draw("guidance",ids.size())]) if not ids.is_empty() else ""

func _usable_rooms(world: WorldState, actor_id: String, floor_id: int, excluded: Array) -> Array:
	var ids: Array=[]
	for room_id: String in space.room_use.rooms(world,"core:toilet"):
		if room_id in excluded: continue
		# The room index has checked the structure. The fixture loop already
		# rejects rooms without an eligible toilet.
		var room: Dictionary = world.facts.rooms[room_id]
		if int(room.floor_id)!=floor_id or not room.get("open_intent",true): continue
		for id: String in space.room_use.facilities(world,room_id,["core:FUR07","core:AE03"]):
			var facility: Dictionary=world.facts.facilities[id]
			if facility.get("failed",false) or HospitalRemodel.blocked(world,id): continue
			if space.facility_geometry_quote(world,id,actor_id).ok:
				ids.append(room_id); break
	return ids

func leave(world: WorldState, actor_id: String) -> void:
	ensure(world)
	for queue: Dictionary in world.facts.waiting_life.toilet_queues.values(): queue.actor_ids.erase(actor_id)

func members(world: WorldState, room_id: String) -> Array:
	ensure(world)
	return world.facts.waiting_life.toilet_queues.get_or_add(room_id,{"actor_ids":[]}).actor_ids

func layout(world: WorldState, room_id: String) -> Dictionary:
	var room: Dictionary=world.facts.rooms.get(room_id,{})
	if room.is_empty(): return {}
	var floor_id: int = int(room.floor_id)
	var door: Dictionary={}
	for candidate: Dictionary in world.facts.floors.overrides.get(str(floor_id),{}).get("doors",[]):
		if candidate.get("room_id","")==room_id: door=candidate; break
	if door.is_empty(): return {}
	var outward:=Vector2(0.0,-float(door.get("interior_side",1))) if door.axis=="x" else Vector2(-float(door.get("interior_side",1)),0.0)
	var edge:=Vector2(float(door.cell[0])+float(door.span)*0.5,float(door.cell[1])) if door.axis=="x" else Vector2(float(door.cell[0]),float(door.cell[1])+float(door.span)*0.5)
	if door.axis=="x" and outward.y>0: edge.y+=1.0
	elif door.axis=="y" and outward.x>0: edge.x+=1.0
	var right:=Vector2(outward.y,-outward.x)
	var packing: Dictionary=PhysicalQueue.from_edge(edge+outward,outward,right,float(door.span),[])
	packing.floor_id=floor_id
	return packing

func point(world: WorldState, room_id: String, actor_id: String, packing: Dictionary) -> Dictionary:
	var ids: Array=members(world,room_id)
	if not actor_id in ids: ids=ids+[actor_id]
	var bodies: Array = []
	for id: String in ids:
		bodies.append(space.queue_body(world,world.facts.actors[id]))
		if id==actor_id: break
	if PhysicalQueue._fill(packing,bodies).is_empty(): return {}
	var point: Dictionary = packing.placements.back()
	point.floor_id=packing.floor_id
	return point

func validate(world: WorldState) -> String:
	if not world.facts.waiting_life.get("toilet_queues",{}) is Dictionary: return "卫生间队列集合无效"
	var seen: Dictionary={}
	for room_id: String in world.facts.waiting_life.get("toilet_queues",{}):
		var queue: Variant=world.facts.waiting_life.toilet_queues[room_id]
		if not queue is Dictionary or not queue.get("actor_ids") is Array: return "卫生间队列顺序无效"
		for id: Variant in queue.actor_ids:
			if not id is String or not world.facts.actors.has(id) or seen.has(id): return "卫生间重复入队或人物缺失"
			seen[id]=true
	return ""
