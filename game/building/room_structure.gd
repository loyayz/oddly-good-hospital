extends RefCounted

# Walls and directed doors own structure. Rooms retain only the resulting
# interior, chosen purpose and opening intention; recognition runs on edits.

static func key(axis: String, line: int, along: int) -> String:
	return "%s:%d:%d" % [axis,line,along]

static func units(edges: Array) -> Dictionary:
	var result: Dictionary = {}
	for edge: Dictionary in edges:
		for along: int in range(int(edge.low),int(edge.high)):
			result[key(edge.axis,int(edge.line),along)] = {"axis":edge.axis,"line":int(edge.line),"low":along,"high":along+1}
	return result

static func edges(pieces: Dictionary) -> Array:
	var groups: Dictionary = {}
	for edge: Dictionary in pieces.values():
		var line_key: String = str(edge.axis)+":"+str(edge.line)
		groups.get_or_add(line_key,[]).append(int(edge.low))
	var result: Array = []
	var lines: Array = groups.keys()
	lines.sort()
	for line_key: String in lines:
		var positions: Array = groups[line_key]
		positions.sort()
		var parts: PackedStringArray = line_key.split(":")
		var start: int = int(positions[0])
		var end: int = start+1
		for along: int in positions.slice(1):
			if along==end: end += 1
			else:
				result.append({"axis":parts[0],"line":int(parts[1]),"low":start,"high":end})
				start = along
				end = along+1
		result.append({"axis":parts[0],"line":int(parts[1]),"low":start,"high":end})
	return result

static func door_sides(door: Dictionary, offset: int = 0) -> Array[Vector2i]:
	var along: int = int(door.cell[0] if door.axis=="x" else door.cell[1])+offset
	var line: int = int(door.cell[1] if door.axis=="x" else door.cell[0])
	var before: Vector2i = Vector2i(along,line-1) if door.axis=="x" else Vector2i(line-1,along)
	var after: Vector2i = Vector2i(along,line) if door.axis=="x" else Vector2i(line,along)
	var result: Array[Vector2i] = []
	result.append(after if int(door.get("interior_side",-1))>0 else before)
	result.append(before if int(door.get("interior_side",-1))>0 else after)
	return result

static func seeds(changed: Array) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for edge: Dictionary in changed:
		for along: int in range(int(edge.low),int(edge.high)):
			var before: Vector2i = Vector2i(along,int(edge.line)-1) if edge.axis=="x" else Vector2i(int(edge.line)-1,along)
			var after: Vector2i = before+(Vector2i.DOWN if edge.axis=="x" else Vector2i.RIGHT)
			if not before in result: result.append(before)
			if not after in result: result.append(after)
	return result

static func owned(plots: Dictionary, point: Vector2i) -> bool:
	return point.x>=0 and point.y>=0 and point.x<96 and point.y<96 and plots.has(Vector2i(point.x/32,point.y/32))

static func _component_at(labels: PackedInt64Array, point: Vector2i) -> int:
	if point.x<0 or point.y<0 or point.x>=96 or point.y>=96: return -1
	return int(labels[point.y*96+point.x])

static func _component_cells(labels: PackedInt64Array, component: Dictionary) -> Array:
	var cells: Array = []
	for y: int in range(int(component.origin[1]),int(component.origin[1])+int(component.size[1])):
		for x: int in range(int(component.origin[0]),int(component.origin[0])+int(component.size[0])):
			if int(labels[y*96+x])==int(component.id): cells.append([x,y])
	return cells

static func reconcile(world: WorldState, floor_id: int, starts: Array[Vector2i], protected_facilities: Dictionary = {}, requested: Dictionary = {}) -> Dictionary:
	var layout: Dictionary = world.facts.floors.overrides[str(floor_id)]
	var generated: Dictionary = PlatformArrivalMath.room_components({"plots":HospitalSpace.floor_plots(world,floor_id),"wall_edges":layout.get("wall_edges",[]),"doors":layout.doors,"starts":starts})
	if not generated.get("labels") is PackedInt64Array or generated.labels.size()!=9216 or not generated.get("components") is Array:
		return BuildGeometry.failure("墙门连通计算未完成："+str(generated.get("error","原布局保留")))
	var visited: PackedInt64Array = generated.labels
	var components: Array = generated.components
	var plots: Dictionary = {}
	for plot: Array in HospitalSpace.floor_plots(world,floor_id): plots[Vector2i(int(plot[0]),int(plot[1]))] = true
	for component: Dictionary in components:
		if not component.closed: continue
		for door: Dictionary in layout.doors:
			var inside: bool = true
			var facing_away: bool = false
			for offset: int in int(door.span):
				var sides: Array[Vector2i] = door_sides(door,offset)
				if _component_at(visited,sides[1])==int(component.id) and _component_at(visited,sides[0])!=int(component.id): facing_away = true
				if _component_at(visited,sides[0])!=int(component.id) or _component_at(visited,sides[1])==int(component.id) or not owned(plots,sides[1]): inside = false
			if facing_away: component.closed = false
			if inside: component.doors.append(door.id)
	var affected: Dictionary = {}
	for room: Dictionary in world.facts.rooms.values():
		if int(room.floor_id)!=floor_id or not room.get("structure_valid",true): continue
		for cell: Array in BuildGeometry.cells(room):
			if _component_at(visited,Vector2i(int(cell[0]),int(cell[1])))>=0:
				affected[room.id] = room
				break
	var next_rooms: Dictionary = {}
	var room_components: Dictionary = {}
	var requested_shape: Dictionary = requested.get("shape",{})
	for component: Dictionary in components:
		if not component.closed or component.doors.is_empty(): continue
		# The requested outline was already proved and installed as actual walls.
		# Its connected interior is a subset of that outline; equal cardinality
		# proves the same cells without flooding/sorting the shape a second time.
		var matches_requested: bool = not requested_shape.is_empty() and int(component.count)==requested_shape.cells.size() and _component_at(visited,Vector2i(int(requested_shape.cells[0][0]),int(requested_shape.cells[0][1])))==int(component.id)
		var shape: Dictionary = requested_shape if matches_requested else BuildGeometry.shape({"cells":_component_cells(visited,component)})
		if not shape.ok: continue
		var room: Dictionary = {}
		for previous: Dictionary in affected.values():
			if BuildGeometry.cells(previous)==shape.cells:
				room = previous
				break
		if room.is_empty():
			var id: String = str(requested.get("id","")) if matches_requested else ""
			if id.is_empty(): id = world.new_id("room")
			room = {"id":id,"kind":"","floor_id":floor_id,"origin":shape.origin,"size":shape.size,"cells":shape.cells.duplicate(true),"open_intent":true,"paid_cost":0,"used":false,"ownership":"purchased"}
		room.structure_valid = true
		# Boundary edges are derived only for existing geometric consumers; the
		# independent floor wall source alone determines collision and formation.
		room.wall_edges = shape.wall_edges
		next_rooms[room.id] = room
		room_components[int(component.id)] = room.id
	var changed: Array = []
	for id: String in affected:
		if next_rooms.has(id): continue
		var retained: bool = false
		for facility: Dictionary in world.facts.facilities.values():
			if facility.get("room_id","")==id and protected_facilities.has(facility.id): retained = true
		if retained:
			world.facts.rooms[id].structure_valid = false
			world.facts.rooms[id].open_intent = false
			world.facts.rooms[id].kind = ""
		else: world.erase("rooms",id)
		changed.append(id)
	for id: String in next_rooms:
		world.put("rooms",id,next_rooms[id])
		changed.append(id)
	for door: Dictionary in layout.doors:
		var sides: Array[Vector2i] = door_sides(door)
		if _component_at(visited,sides[0])<0 and not affected.has(door.get("room_id","")): continue
		door.room_id = str(room_components.get(_component_at(visited,sides[0]),""))
	for facility: Dictionary in world.facts.facilities.values():
		if int(facility.floor_id)!=floor_id or protected_facilities.has(facility.id): continue
		var room_id: String = str(facility.get("room_id",""))
		if not room_id.is_empty() and not affected.has(room_id): continue
		facility.erase("room_id")
		var containing: String = str(room_components.get(_component_at(visited,Vector2i(int(facility.cell[0]),int(facility.cell[1]))),""))
		if not containing.is_empty() and _facility_inside(facility,next_rooms[containing]): facility.room_id = containing
	return {"ok":true,"changed_ids":changed}

static func _facility_inside(facility: Dictionary, room: Dictionary) -> bool:
	for y: int in range(int(facility.cell[1]),int(facility.cell[1])+int(facility.footprint[1])):
		for x: int in range(int(facility.cell[0]),int(facility.cell[0])+int(facility.footprint[0])):
			if not [x,y] in room.cells: return false
	return true

static func room_error(world: WorldState, room: Dictionary, topology: Dictionary) -> String:
	var floor_id: int = int(room.floor_id)
	var layout: Dictionary = world.facts.floors.overrides[str(floor_id)]
	var owned_doors: int = 0
	for door: Dictionary in layout.doors:
		if door.room_id!=room.id: continue
		owned_doors += 1
		for offset: int in int(door.span):
			var sides: Array[Vector2i] = door_sides(door,offset)
			if not [sides[0].x,sides[0].y] in room.cells or [sides[1].x,sides[1].y] in room.cells: return "房门后侧未指向所属房间"
	if owned_doors==0: return "闭合空间没有合法房门"
	if not topology.get("labels") is PackedInt64Array or topology.labels.size()!=9216: return "房间墙门连通计算未完成"
	var label: int = _component_at(topology.labels,Vector2i(int(room.cells[0][0]),int(room.cells[0][1])))
	if label<0 or label>=topology.components.size(): return "房间内格与实际墙门闭合范围不符"
	var component: Dictionary = topology.components[label]
	if not component.closed or int(component.count)!=room.cells.size(): return "房间内格与实际墙门闭合范围不符"
	for cell: Array in room.cells:
		if _component_at(topology.labels,Vector2i(int(cell[0]),int(cell[1])))!=label: return "房间内格与实际墙门闭合范围不符"
	return ""
