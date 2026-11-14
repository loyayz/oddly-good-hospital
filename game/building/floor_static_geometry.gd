class_name FloorStaticGeometry
extends RefCounted

# Complete immutable, body-independent geometry for a single floor. Actor door
# fitting, reservations, occupancy and A* graphs are deliberately not in here.
var source: Dictionary
var _plots: Dictionary = {}
var _blocked: Dictionary = {}
var _facilities: Array[Dictionary] = []
var _connectors: Array[Dictionary] = []
var _walls: Array[Dictionary] = []
var _dependencies: Dictionary = {}
var _facility_cells: Dictionary = {}
var _connector_cells: Dictionary = {}
var _horizontal_walls: Dictionary = {}
var _vertical_walls: Dictionary = {}
var doors: Array[Dictionary] = []
var door_order: Dictionary = {}
var horizontal_door_lines: Dictionary = {}
var vertical_door_lines: Dictionary = {}
var door_index: BodyIndex = BodyIndex.new()
var wall_index: BodyIndex = BodyIndex.new()
var facility_index: BodyIndex = BodyIndex.new()
var charge: int = 0

func _init(space: HospitalSpace, floor_id: int, static_source: Dictionary) -> void:
	source = static_source
	var layout: Dictionary = source.layout
	for plot: Array in layout.get("plots",[]):
		var cell: Vector2i = Vector2i(int(plot[0]),int(plot[1]))
		_plots[cell] = true
		_dependencies["plot:"+str(cell)] = {"rect":Rect2i(cell*32,Vector2i(32,32)),"value":true}
	for cell: Array in layout.get("blocked",[]):
		var point: Vector2i = Vector2i(int(cell[0]),int(cell[1]))
		_blocked[point] = true
		_dependencies["blocked:"+str(point)] = {"rect":Rect2i(point,Vector2i.ONE),"value":true}
	for door: Dictionary in layout.get("doors",[]):
		var original: Rect2 = space._door_rect(door,int(door.span))
		if door.axis=="x": horizontal_door_lines.get_or_add(int(door.cell[1]),[]).append(doors.size())
		else: vertical_door_lines.get_or_add(int(door.cell[0]),[]).append(doors.size())
		doors.append({"door":door,"original":original})
		door_order[door.id] = door_order.size()
		door_index.update(door.id,floor_id,original)
	for id: String in source.facilities:
		var facility: Dictionary = source.facilities[id]
		var rect: Rect2i = Rect2i(int(facility.cell[0]),int(facility.cell[1]),int(facility.footprint[0]),int(facility.footprint[1]))
		_facilities.append({"rect":rect,"id":id})
		facility_index.update(id,floor_id,Rect2(rect))
		_index_rectangle(Rect2(rect),_facility_cells,id)
		_dependencies["facility:"+id] = {"rect":rect,"value":facility}
	for id: String in source.connectors:
		var connector: Dictionary = source.connectors[id]
		var rect: Rect2i = Rect2i(int(connector.cell[0]),int(connector.cell[1]),int(connector.footprint[0]),int(connector.footprint[1]))
		_connectors.append({"rect":rect,"id":id})
		_index_rectangle(Rect2(rect),_connector_cells,id)
		_dependencies["connector:"+id] = {"rect":rect,"value":connector}
	for id: String in source.rooms:
		var room: Dictionary = source.rooms[id]
		var rect: Rect2i = Rect2i(int(room.origin[0]),int(room.origin[1]),int(room.size[0]),int(room.size[1]))
		_dependencies["room:"+id] = {"rect":rect.grow(1),"value":room}
	for edge: Dictionary in layout.get("wall_edges",[]):
		_walls.append({"room_id":"","axis":edge.axis,"line":edge.line,"low":edge.low,"high":edge.high})
	for number: int in _walls.size():
		var wall: Dictionary = _walls[number]
		var lines: Dictionary = _horizontal_walls if wall.axis=="x" else _vertical_walls
		var line: int = int(wall.line)
		if not lines.has(line): lines[line] = []
		lines[line].append(wall)
		# One-cell edge strips share the same coordinates as original door
		# rectangles. Exact axis/line tests remain with the local consumer.
		var low: int = int(wall.low)
		var length: int = int(wall.high)-low
		var rect: Rect2 = Rect2(low,line,length,1) if wall.axis=="x" else Rect2(line,low,1,length)
		wall_index.update(str(number),floor_id,rect)
		_dependencies["wall:%s:%d:%d:%d" % [wall.axis,line,low,int(wall.high)]] = {"rect":Rect2i(rect),"value":wall}
	# Conservative ownership allowance, not a measurement of native RSS.
	charge = 16384+var_to_bytes(source).size()*8+(_facility_cells.size()+_connector_cells.size())*128+_walls.size()*1024+(doors.size()+_facilities.size())*512
	charge += (horizontal_door_lines.size()+vertical_door_lines.size())*256+doors.size()*32

func mark_crossings(actual: Array, lines: Dictionary, start: int, end: int, bounds: Rect2) -> void:
	var low: int = mini(start,end)
	var high: int = maxi(start,end)
	# A walking step normally crosses one grid line. Long sweeps need only
	# inspect lines that actually contain doors, regardless of their length.
	var crossed: Array = [high] if high-low==1 else lines.keys()
	for line: int in crossed:
		if line<=low or line>high: continue
		var candidates: Variant = lines.get(line)
		if candidates==null: continue
		for index: int in candidates:
			var door: Dictionary = actual[index]
			if not door.get("used",false) and bounds.intersects(doors[index].original,false): door.used = true

func _index_rectangle(rect: Rect2, cells: Dictionary, value: Variant) -> void:
	for y: int in range(maxi(0,ceili(rect.position.y)),mini(FloorNavigation.SIDE,ceili(rect.end.y))):
		for x: int in range(maxi(0,ceili(rect.position.x)),mini(FloorNavigation.SIDE,ceili(rect.end.x))):
			var cell: Vector2i = Vector2i(x,y)
			if not cells.has(cell): cells[cell] = value

# A built doorway is an expandable cut in the wall. Only the current floor's
# planar obstacles limit its expansion; the door's model and use are irrelevant.
func opening_reason(floor_id: int, door: Dictionary, opening: Rect2, body_cells: int) -> String:
	var horizontal: bool = door.axis=="x"
	var span: int = int(opening.size.x if horizontal else opening.size.y)
	if span>int(door.span):
		var start: int = int(opening.position.x if horizontal else opening.position.y)
		var line: int = int(opening.position.y if horizontal else opening.position.x)
		var walls: Array = (_horizontal_walls if horizontal else _vertical_walls).get(line,[])
		if not walls.any(func(edge: Dictionary) -> bool: return int(edge.low)<=start and int(edge.high)>=start+span):
			return "门展开越过连续墙段或墙角"
	if door_index.intersects(floor_id,opening,str(door.id)):
		return "门展开与另一扇门相交"
	if facility_index.intersects(floor_id,opening,""):
		return "门展开区域有实际设施"
	var side_size: Vector2 = Vector2(span,body_cells) if horizontal else Vector2(body_cells,span)
	var side_offset: Vector2 = Vector2(0,body_cells) if horizontal else Vector2(body_cells,0)
	for side: Rect2 in [Rect2(opening.position-side_offset,side_size),Rect2(opening.position,side_size)]:
		for x: int in range(int(side.position.x),int(side.end.x)):
			for y: int in range(int(side.position.y),int(side.end.y)):
				var cell := Vector2i(x,y)
				if floor_id<1 or not FloorNavigation._inside(cell) or not _plots.has(Vector2i(x/32,y/32)) or _blocked.has(cell):
					return "门两侧没有容纳真实身体的完整空间"
		if facility_index.intersects(floor_id,side,""):
			return "门两侧通路有实际设施"
	return ""
