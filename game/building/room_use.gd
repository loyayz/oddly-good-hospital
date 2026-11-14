class_name HospitalRoomUse
extends RefCounted

var content: HospitalContent
var _world: WeakRef
var _facts: Dictionary = {}
var _revision: int = -1
var _facilities: Dictionary = {}
var _rooms_by_kind: Dictionary = {}
var _room_cells: Dictionary = {}
var _by_cell: Dictionary = {}
var _plots: Dictionary = {}
var _waiting_cells: Dictionary = {}
var _room_bounds: BodyIndex = BodyIndex.new()
var _room_plots: Dictionary = {}
var _room_order: Dictionary = {}
var treatment_definitions: Array = []

func _init(database: HospitalContent) -> void:
	content=database
	for routine: Dictionary in content.catalog.treatment_routines:
		if not routine.equipment_id in treatment_definitions: treatment_definitions.append(routine.equipment_id)

func _ensure(world: WorldState) -> void:
	if _world!=null and _world.get_ref()==world and _revision==world.geometry_revision and is_same(_facts,world.facts): return
	_world=weakref(world); _facts=world.facts; _revision=world.geometry_revision
	_facilities.clear(); _rooms_by_kind.clear(); _room_cells.clear(); _plots.clear(); _waiting_cells.clear()
	_by_cell = {}
	_room_bounds.clear()
	_room_plots.clear()
	_room_order.clear()
	for id: String in world.facts.rooms: _room_order[id] = _room_order.size()
	for id: String in world.ids("rooms"):
		var room: Dictionary=world.facts.rooms[id]
		_room_bounds.update(id,int(room.floor_id),Rect2(float(room.origin[0]),float(room.origin[1]),float(room.size[0]),float(room.size[1])))
		if room.get("structure_valid",true):
			_rooms_by_kind.get_or_add(str(room.get("kind","")),[]).append(id)
			_room_cells[id]=BuildGeometry.cells(room)
			for cell: Array in _room_cells[id]:
				_by_cell.get_or_add(int(room.floor_id),{})[Vector2i(int(cell[0]),int(cell[1]))]=id
				_room_plots.get_or_add(int(room.floor_id),{})[Vector2i(int(cell[0])/32,int(cell[1])/32)] = true
	for cells: Dictionary in _by_cell.values(): cells.make_read_only()
	_by_cell.make_read_only()
	for id: String in world.ids("facilities"):
		var facility: Dictionary=world.facts.facilities[id]
		if facility.get("stored",false): continue
		_facilities.get_or_add(str(facility.get("room_id","")),{}).get_or_add(str(facility.definition_id),[]).append(id)

func rooms(world: WorldState, kind: String) -> Array:
	_ensure(world)
	return _rooms_by_kind.get(kind,[])

func standing_cells(world: WorldState, room_id: String) -> Array:
	_ensure(world)
	return _room_cells.get(room_id,[])

func room_at(world: WorldState, floor_id: int, point: Vector2i) -> String:
	_ensure(world)
	return str(_by_cell.get(floor_id,{}).get(point,""))

func cell_owners(world: WorldState) -> Dictionary:
	_ensure(world)
	return _by_cell

func room_bounds_intersect(world: WorldState, floor_id: int, rectangle: Rect2) -> bool:
	_ensure(world)
	return _room_bounds.intersects(floor_id,rectangle,"")

# Broadphase candidates preserve the source room order used for ownership.
func room_candidates(world: WorldState, floor_id: int, rectangle: Rect2) -> Array[String]:
	_ensure(world)
	var candidates: Array[String] = _room_bounds.candidates(floor_id,rectangle)
	if candidates.size()>1:
		candidates.sort_custom(func(a: String,b: String)->bool: return int(_room_order[a])<int(_room_order[b]))
	return candidates

func intersects_any_room(world: WorldState, floor_id: int, rectangle: Rect2) -> bool:
	for id: String in room_candidates(world,floor_id,rectangle):
		var room: Dictionary = world.facts.rooms.get(id,{})
		if not room.is_empty() and BuildGeometry.intersects_room(rectangle,room): return true
	return false

func has_room_in_plot(world: WorldState, floor_id: int, plot: Array) -> bool:
	_ensure(world)
	return _room_plots.get(floor_id,{}).has(Vector2i(int(plot[0]),int(plot[1])))

func public_point(world: WorldState, floor_id: int, point: Vector2i) -> bool:
	_ensure(world)
	return _public_point(world,floor_id,point)

# One synchronous read-only input sequence. Current room kinds, floor
# ownership and bounds remain checked for every point in the input order.
func public_points(world: WorldState, floor_id: int, points: Array) -> Array:
	var result: Array = []
	if points.is_empty(): return result
	_ensure(world)
	for point: Vector2i in points:
		if _public_point(world,floor_id,point): result.append(point)
	return result

func _public_point(world: WorldState, floor_id: int, point: Vector2i) -> bool:
	if point.x<0 or point.y<0 or point.x>=96 or point.y>=96: return false
	if not _plots.has(floor_id):
		var owned: Dictionary={}
		for plot: Array in HospitalSpace.floor_plots(world,floor_id): owned[Vector2i(int(plot[0]),int(plot[1]))]=true
		_plots[floor_id]=owned
	if not _plots[floor_id].has(Vector2i(point.x/32,point.y/32)): return false
	var room: Dictionary=world.facts.rooms.get(_by_cell.get(floor_id,{}).get(point,""),{})
	return room.is_empty() or room.get("kind","") in ["core:rest","core:toilet"]

func waiting_cells(world: WorldState, room_id: String) -> Array:
	_ensure(world)
	if _waiting_cells.has(room_id): return _waiting_cells[room_id]
	var room: Dictionary=world.facts.rooms.get(room_id,{})
	if room.is_empty(): return []
	var found: Dictionary={}
	for door: Dictionary in HospitalSpace.floor_layout(world,int(room.floor_id)).doors:
		if door.get("room_id","")!=room_id: continue
		var horizontal: bool=door.axis=="x"
		var left: int=int(door.cell[0]); var top: int=int(door.cell[1])
		var right: int=left+(int(door.span) if horizontal else 0)
		var bottom: int=top+(0 if horizontal else int(door.span))
		for x: int in range(left-6,right+7):
			for y: int in range(top-6,bottom+7):
				var point:=Vector2i(x,y)
				var dx: int=maxi(0,maxi(left-x,x-right))
				var dy: int=maxi(0,maxi(top-y,y-bottom))
				if dx+dy>6 or _by_cell.get(int(room.floor_id),{}).get(point,"")==room_id or not public_point(world,int(room.floor_id),point): continue
				found[point]=true
	var result: Array=found.keys()
	result.sort_custom(func(a:Vector2i,b:Vector2i)->bool:return a.y<b.y if a.y!=b.y else a.x<b.x)
	_waiting_cells[room_id]=result
	return result

func facilities(world: WorldState, room_id: String, definitions: Array) -> Array:
	_ensure(world)
	var installed: Dictionary = _facilities.get(room_id,{})
	var result: Array=[]
	for definition: String in definitions: result.append_array(installed.get(definition,[]))
	# The index stores each definition's members in facility ID order.
	if definitions.size()>1: result.sort()
	return result

func reason(world: WorldState, room_id: String) -> String:
	_ensure(world)
	var room: Dictionary=world.facts.rooms.get(room_id,{})
	if room.is_empty() or not room.get("structure_valid",true): return "缺少合法房间结构"
	if not room.get("open_intent",true): return "房间已关闭"
	var kind: String=str(room.get("kind",""))
	var required: Array=[]
	match kind:
		"core:gp": required=["core:FUR02"]
		"core:treatment": required=treatment_definitions
		"core:operating_room": required=["core:EQ01"]
		"core:ward": required=["core:EQ05"]
		"core:doctor_office": required=["core:SE05"]
		"core:research": required=["core:FUR05"]
		"core:dormitory": required=["core:SE04"]
		"core:toilet": required=["core:FUR07","core:AE03"]
		"core:rest":
			# Tea uses an actual safe standing position without dedicated furniture.
			# Each seated-rest/recreation task still checks its own real equipment.
			return ""
		_: return "空房间尚未选择用途"
	var installed: Dictionary = _facilities.get(room_id,{})
	for definition: String in required:
		if not installed.has(definition): continue
		if kind=="core:operating_room" and installed[definition].size()!=1: return "手术室只能有一张手术台"
		return ""
	return "缺少房间用途所需设施"

func facility_reason(world: WorldState, facility: Dictionary) -> String:
	var room_id: String=str(facility.get("room_id",""))
	var blocked: String=reason(world,room_id)
	if not blocked.is_empty(): return blocked
	var kind: String=str(world.facts.rooms[room_id].kind)
	var definition: String=str(facility.definition_id)
	if definition=="core:FUR02": return "诊断桌不适合当前房间用途" if not kind in ["core:gp","core:treatment"] else ""
	if definition in treatment_definitions: return "治疗设备不适合当前房间用途" if not kind in ["core:gp","core:treatment"] else ""
	var usages: Dictionary={"core:EQ01":"core:operating_room","core:EQ05":"core:ward","core:SE05":"core:doctor_office","core:FUR05":"core:research","core:SE04":"core:dormitory","core:FUR07":"core:toilet","core:AE03":"core:toilet"}
	if usages.has(definition) and kind!=usages[definition]: return "设施不适合当前房间用途"
	return ""
