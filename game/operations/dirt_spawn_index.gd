extends RefCounted

# Rebuildable current-state lookups, never saved. Only the active world's
# layout is retained, with one occupancy bit per cell on each queried floor.
# Geometry edits use the building owner's existing revision boundary.
var _layout: Dictionary = {}
var _dirt: Dictionary = {}

func layout(world: WorldState, space: HospitalSpace, floor_id: int) -> Dictionary:
	var facilities: Dictionary = world.facts.facilities
	var overrides: Dictionary = world.facts.floors.overrides
	if _layout.is_empty() or _layout.world.get_ref()!=world or _layout.revision!=world.geometry_revision or not is_same(_layout.facilities,facilities) or _layout.count!=facilities.size() or not is_same(_layout.overrides,overrides):
		_layout = {"world":weakref(world),"revision":world.geometry_revision,"facilities":facilities,"count":facilities.size(),"overrides":overrides,"empty_floor":{},"floors":{}}
	var floor_data: Dictionary = overrides.get(str(floor_id),_layout.empty_floor)
	var view: Dictionary = _layout.floors.get(floor_id,{})
	var bin_definition: String = space.content.balance.cleanup.bin_definition_id
	if view.is_empty() or not is_same(view.floor_data,floor_data) or view.bin_definition!=bin_definition:
		view = {"floor_data":floor_data,"points":{},"occupied":BitMap.new(),"bins":{},"bin_definition":bin_definition}
		view.occupied.create(Vector2i(FloorNavigation.SIDE,FloorNavigation.SIDE))
		for cell: Array in floor_data.get("blocked",[]): view.points[_point(cell)] = true
		for door: Dictionary in floor_data.get("doors",[]): view.points[_point(door.cell)] = true
		var floor_ids: Array = world.facility_ids_on_floor(floor_id)
		_count(space,"facility_visits",floor_ids.size())
		for id: String in floor_ids:
			var facility: Dictionary = facilities[id]
			if facility.get("location","floor")=="inventory": continue
			var cell := Vector2i(int(facility.cell[0]),int(facility.cell[1]))
			var size: Array = facility.get("footprint",[1,1])
			view.occupied.set_bit_rect(Rect2i(cell,Vector2i(int(size[0]),int(size[1]))),true)
			if facility.definition_id==bin_definition:
				# Floor IDs are sorted. Bins at one anchor share reachability.
				var row: Dictionary = view.bins.get_or_add(cell.y,{})
				row.get_or_add(cell.x,id)
			# SE01's current/frozen nurse determines its live operating region.
			# Keep that projection out of this stable built-layout index.
			if facility.definition_id!="core:SE01":
				for operator_cell: Array in facility.get("operator_cells",[]): view.points[_point(operator_cell)] = true
			for field: String in ["patient_cell","repair_cell"]:
				if not facility.get(field,[]).is_empty(): view.points[_point(facility[field])] = true
		_count(space,"layout_builds")
		_layout.floors[floor_id] = view
	return view

func dirt(world: WorldState, space: HospitalSpace) -> Dictionary:
	if not _dirt_current(world):
		_dirt = {"world":weakref(world),"revision":world.geometry_revision,"records":world.facts.environment.dirt,"count":world.facts.environment.dirt.size(),"sources":{},"bins":{},"points":{},"plots":{}}
		_count(space,"dirt_visits",world.facts.environment.dirt.size())
		for patch: Dictionary in world.facts.environment.dirt.values():
			_add(patch)
		_count(space,"dirt_builds")
	return _dirt

func inserted(world: WorldState, patch: Dictionary) -> void:
	# spawn_dirt already acquired the view before committing this one record.
	_add(patch)
	_dirt.count = world.facts.environment.dirt.size()

func removing(world: WorldState, patch: Dictionary) -> void:
	# Cleanup may finish without any spawn having prepared this owner's view.
	if not _dirt_current(world):
		_dirt = {}
		return
	var kinds: Dictionary = _dirt.sources[str(patch.source_kind)]
	var ids: Array = kinds[str(patch.source_id)]
	ids.erase(str(patch.id))
	if ids.is_empty(): kinds.erase(str(patch.source_id))
	if kinds.is_empty(): _dirt.sources.erase(str(patch.source_kind))
	if str(patch.bin_id).is_empty():
		_decrement(_dirt.points,int(patch.floor_id),_point(patch.cell))
	else:
		var bins: Array = _dirt.bins[str(patch.bin_id)]
		bins.erase(str(patch.id))
		if bins.is_empty(): _dirt.bins.erase(str(patch.bin_id))
	_decrement(_dirt.plots,int(patch.floor_id),plot_key(patch.cell))
	_dirt.count -= 1

func _dirt_current(world: WorldState) -> bool:
	return not _dirt.is_empty() and _dirt.world.get_ref()==world and _dirt.revision==world.geometry_revision and is_same(_dirt.records,world.facts.environment.dirt) and _dirt.count==world.facts.environment.dirt.size()

func _add(patch: Dictionary) -> void:
	# Restored inputs can contain several tasks with the same source. Keep
	# their original first-ID choice, even after its actual cleanup removes it.
	var kinds: Dictionary = _dirt.sources.get_or_add(str(patch.source_kind),{})
	kinds.get_or_add(str(patch.source_id),[]).append(str(patch.id))
	if str(patch.bin_id).is_empty():
		_increment(_dirt.points,int(patch.floor_id),_point(patch.cell))
	else:
		_dirt.bins.get_or_add(str(patch.bin_id),[]).append(str(patch.id))
	_increment(_dirt.plots,int(patch.floor_id),plot_key(patch.cell))

func _increment(floors: Dictionary, floor_id: int, key: Variant) -> void:
	var cells: Dictionary = floors.get_or_add(floor_id,{})
	cells[key] = int(cells.get(key,0))+1

func _decrement(floors: Dictionary, floor_id: int, key: Variant) -> void:
	var cells: Dictionary = floors[floor_id]
	cells[key] -= 1
	if cells[key]==0: cells.erase(key)
	if cells.is_empty(): floors.erase(floor_id)

func plot_key(cell: Array) -> String:
	# Preserve the original integer division and complete integer coordinates.
	return "%d:%d" % [int(cell[0])/32,int(cell[1])/32]

func _point(cell: Array) -> Vector2:
	return Vector2(float(cell[0]),float(cell[1]))

func _count(space: HospitalSpace, name: String, visits: int = 1) -> void:
	var key: String = "dirt_spawn_"+name
	space.query_counts[key] = int(space.query_counts.get(key,0))+visits
