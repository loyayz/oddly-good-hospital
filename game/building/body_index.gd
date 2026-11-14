class_name BodyIndex
extends RefCounted

class Record:
	extends RefCounted
	var id: String
	var floor_id: int
	var rect: Rect2
	# Scratch geometry; movement marks which records were actually accepted.
	var sweep_from: Rect2
	var sweep_to: Rect2
	var sweep_bounds: Rect2
	var indexed_bounds: Rect2
	var regions: Array[Rect2] = []
	var boundary: int
	var clear_walk: Rect2

# Boost.Geometry owns broadphase insertion/removal/intersection. This adapter
# retains boundary lifetime, stable identities and strict edge-touch semantics.
var bucket_cells: Vector2
var _tree: PlatformSpatialIndex = PlatformSpatialIndex.new()
var _records: Dictionary = {}
var _sweeps: Dictionary = {}
var sensing_directions: Dictionary = {}
var _boundary: int = 0
var _clear_walks: int = 0
var revision: int = 0
# Empty generations have no valid result even though the tree retains reusable
# records from earlier movement boundaries. Avoid crossing the native bridge.
var _has_current_records: bool = false

func _init(cells: Vector2 = Vector2(8,8)) -> void:
	bucket_cells = cells

func clear(keep_sweeps: bool = false) -> void:
	revision += 1
	_tree.clear()
	_records.clear()
	_boundary = 0
	_clear_walks = 0
	_has_current_records = false
	if keep_sweeps:
		for sweep: Record in _sweeps.values(): _write_bounds(sweep.id,sweep.floor_id,sweep.sweep_bounds)
	else:
		_sweeps.clear()

func begin_boundary(active: Dictionary) -> void:
	expire_boundary()
	for id: String in _records.keys():
		if not active.has(id): remove(id)

func expire_boundary() -> void:
	revision += 1
	_boundary += 1
	_clear_walks = 0
	_has_current_records = false

func update(id: String, floor_id: int, rect: Rect2) -> void:
	_has_current_records = true
	var bounds: Rect2 = rect
	var sweep: Record = _sweeps.get(id)
	if sweep!=null:
		# A landing sweep and any still-grounded body share the serviced floor.
		assert(sweep.floor_id==floor_id)
		bounds = bounds.merge(sweep.sweep_bounds)
	var record: Record = _records.get(id)
	if record!=null:
		# The tree still owns this exact body/sweep envelope from the prior
		# boundary. With no current clear walks there is nothing to interrupt.
		if record.boundary!=_boundary and _clear_walks==0 and record.floor_id==floor_id and record.indexed_bounds==bounds:
			record.boundary = _boundary
			record.clear_walk = Rect2()
			record.regions.clear()
			record.rect = rect
			revision += 1
			return
		var changed: bool = record.boundary!=_boundary or not record.regions.is_empty()
		if not changed and record.floor_id==floor_id and record.rect==rect and walk_is_clear(record,bounds): return
		if changed or record.floor_id!=floor_id or record.rect!=rect or record.clear_walk.has_area():
			_release_walk(record)
			_interrupt_walks(id,floor_id,bounds)
		record.boundary = _boundary
		record.regions.clear()
		if record.floor_id==floor_id and record.indexed_bounds==bounds:
			if changed or record.rect!=rect: revision += 1
			record.rect = rect
			return
	else:
		_interrupt_walks(id,floor_id,bounds)
		record = Record.new()
		record.id = id
		_records[id] = record
	record.floor_id = floor_id
	record.rect = rect
	record.indexed_bounds = bounds
	record.boundary = _boundary
	revision += 1
	_write_bounds(id,floor_id,bounds)

func _write_bounds(id: String, floor_id: int, bounds: Rect2) -> void:
	var forward: Vector2 = sensing_directions.get(id,Vector2.ZERO)
	if forward!=Vector2.ZERO:
		# The front cell travels with the body inside its existing indexed range.
		# Only the tree uses this envelope. Body and sensing hits use their own geometry.
		bounds = bounds.merge(forward_cell(bounds,forward))
	_tree.update_rect(id,floor_id,bounds)

func sensing_direction_changed(id: String) -> void:
	var body: Record = _records.get(id)
	if body!=null: _write_bounds(id,body.floor_id,body.indexed_bounds)

static func forward_cell(body: Rect2, forward: Vector2) -> Rect2:
	var cell: Rect2 = body
	if forward.x!=0.0:
		cell.position.x = body.end.x if forward.x>0.0 else body.position.x-1.0
		cell.size.x = 1.0
	else:
		cell.position.y = body.end.y if forward.y>0.0 else body.position.y-1.0
		cell.size.y = 1.0
	return cell

func sensing_overlaps(id: String, floor_id: int, sensor: Rect2, opposing: Vector2) -> bool:
	if sensing_directions.get(id,Vector2.ZERO)!=opposing: return false
	var body: Record = _records.get(id)
	return (body!=null and body.boundary==_boundary and body.floor_id==floor_id
		and sensor.intersects(forward_cell(body.rect,opposing),false))

func commit_step(record: Record, bounds: Rect2, nearby: Variant = null) -> void:
	record.sweep_bounds = bounds
	_sweeps[record.id] = record
	if record.rect!=record.sweep_to or record.indexed_bounds!=bounds: revision += 1
	record.rect = record.sweep_to
	# The tree already includes the complete empty stretch. Keep the real body
	# and accepted sweep current as it moves within that stretch.
	if walk_is_clear(record,bounds): return
	_release_walk(record)
	_interrupt_walks(record.id,record.floor_id,bounds,nearby)
	if record.indexed_bounds==bounds: return
	record.indexed_bounds = bounds
	_write_bounds(record.id,record.floor_id,bounds)

func commit_sweep(sweep: Record, floor_id: int) -> void:
	sweep.floor_id = floor_id
	var bounds: Rect2 = sweep.sweep_from.merge(sweep.sweep_to)
	if not sweep.regions.is_empty():
		bounds = sweep.regions[0]
		for region: Rect2 in sweep.regions: bounds = bounds.merge(region)
	sweep.sweep_bounds = bounds
	_interrupt_walks(sweep.id,floor_id,bounds)
	_sweeps[sweep.id] = sweep
	var body: Record = _records.get(sweep.id)
	if body!=null:
		assert(body.floor_id==floor_id)
		_release_walk(body)
		bounds = bounds.merge(body.rect)
		if body.indexed_bounds==bounds: return
		body.indexed_bounds = bounds
	_write_bounds(sweep.id,floor_id,bounds)

func expire_sweeps() -> void:
	# A stale enclosing box may remain in the tree. Only the live body and
	# current accepted sweeps can pass the exact filters below.
	for id: String in _sweeps:
		if not _records.has(id): _tree.remove(id)
	_sweeps.clear()

func update_compound(id: String, floor_id: int, regions: Array[Rect2]) -> void:
	if regions.is_empty():
		remove(id)
		return
	var broad: Rect2 = regions[0]
	var previous: Record = _records.get(id)
	var changed: bool = previous==null or previous.regions!=regions
	for region: Rect2 in regions: broad = broad.merge(region)
	if not changed and previous.floor_id==floor_id and previous.rect==broad:
		_has_current_records = true
		if previous.boundary!=_boundary: revision += 1
		previous.boundary = _boundary
		return
	update(id,floor_id,broad)
	(_records[id] as Record).regions = regions.duplicate()
	if changed: revision += 1

func _overlap(record: Record, rect: Rect2) -> bool:
	if record.regions.is_empty(): return rect.intersects(record.rect,false)
	for region: Rect2 in record.regions:
		if rect.intersects(region,false): return true
	return false

func remove(id: String) -> void:
	var record: Record = _records.get(id)
	if not _records.erase(id): return
	_release_walk(record)
	revision += 1
	var sweep: Record = _sweeps.get(id)
	if sweep!=null: _write_bounds(id,sweep.floor_id,sweep.sweep_bounds)
	else: _tree.remove(id)

func intersects(floor_id: int, rect: Rect2, ignored_id: String, ignored_ids: Array = []) -> bool:
	return not first_overlap(floor_id,rect,ignored_id,ignored_ids).is_empty()

func first_overlap(floor_id: int, rect: Rect2, ignored_id: String, ignored_ids: Array = [], nearby: Variant = null) -> String:
	for id: String in (_query(floor_id,rect) if nearby==null else nearby):
		var record: Record = _records.get(id)
		if record!=null and record.boundary==_boundary and id!=ignored_id and not id in ignored_ids and _overlap(record,rect): return id
	return ""

func candidates(floor_id: int, rect: Rect2, ignored_ids: Array = []) -> Array[String]:
	var result: Array[String] = []
	for id: String in _query(floor_id,rect):
		var record: Record = _records.get(id)
		if record!=null and record.boundary==_boundary and not id in ignored_ids and _overlap(record,rect): result.append(id)
	result.sort()
	return result

func candidates_in_regions(floor_id: int, regions: Array[Rect2], ignored_ids: Array = [], swept: bool = false) -> Array[String]:
	var result: Array[String] = []
	if regions.is_empty() or (swept and _sweeps.is_empty()) or (not swept and not _has_current_records): return result
	var rectangles: Array = []
	for rect: Rect2 in regions: rectangles.append([rect.position.x,rect.position.y,rect.size.x,rect.size.y])
	# Boost queries every original box; the standard-library set only removes
	# repeated broadphase identities. Exact engine geometry still decides below.
	for id: String in _tree.query_many(floor_id,rectangles).ids:
		if id in ignored_ids: continue
		for rect: Rect2 in regions:
			if sweep_overlaps(id,floor_id,rect) if swept else overlaps(id,floor_id,rect):
				result.append(id)
				break
	result.sort()
	return result

func contact_candidates(floor_id: int, rect: Rect2, ignored_ids: Array = []) -> Array[String]:
	var result: Array[String]=[]
	for id: String in _query(floor_id,rect):
		if not id in ignored_ids and contact_overlaps(id,floor_id,rect): result.append(id)
	result.sort()
	return result

func contact_overlaps(id: String, floor_id: int, rect: Rect2) -> bool:
	return overlaps(id,floor_id,rect) or sweep_overlaps(id,floor_id,rect)

func walk_is_clear(record: Record, bounds: Rect2) -> bool:
	return record.clear_walk.has_area() and record.boundary==_boundary and record.clear_walk.encloses(bounds)

func walk_range_overlaps(id: String, floor_id: int, bounds: Rect2) -> bool:
	var record: Record = _records.get(id)
	return record!=null and record.boundary==_boundary and record.floor_id==floor_id and record.clear_walk.intersects(bounds,false)

# A possible contact farther down a stretch only cuts off that part of it.
# These envelopes bound the next query; only an exact sweep produces a hit.
func clip_walk(id: String, floor_id: int, stretch: Rect2, direction: Vector2) -> Rect2:
	var body: Record = _records.get(id)
	if body!=null and body.boundary==_boundary and body.floor_id==floor_id:
		stretch = _before_contact(stretch,body.rect,direction)
		stretch = _before_contact(stretch,body.clear_walk,direction)
	var sweep: Record = _sweeps.get(id)
	if sweep!=null and sweep.floor_id==floor_id:
		stretch = _before_contact(stretch,sweep.sweep_bounds,direction)
	return stretch

static func _before_contact(stretch: Rect2, obstacle: Rect2, direction: Vector2) -> Rect2:
	if not stretch.has_area() or not obstacle.has_area() or not stretch.intersects(obstacle,false): return stretch
	var start: Vector2 = stretch.position
	var finish: Vector2 = stretch.end
	if direction.x>0.0: finish.x = obstacle.position.x
	elif direction.x<0.0: start.x = obstacle.end.x
	elif direction.y>0.0: finish.y = obstacle.position.y
	else: start.y = obstacle.end.y
	var prefix := Rect2(start,finish-start)
	if not prefix.has_area() or not stretch.encloses(prefix) or prefix.intersects(obstacle,false): return Rect2()
	return prefix

func follow_clear_walk(record: Record, bounds: Rect2) -> void:
	_release_walk(record)
	record.clear_walk = bounds
	_clear_walks += 1
	if record.indexed_bounds==bounds: return
	record.indexed_bounds = bounds
	_write_bounds(record.id,record.floor_id,bounds)

func end_clear_walk(id: String) -> void:
	var record: Record = _records.get(id)
	if record!=null: _release_walk(record)

func _release_walk(record: Record) -> void:
	if not record.clear_walk.has_area(): return
	if record.boundary==_boundary: _clear_walks -= 1
	record.clear_walk = Rect2()

func _interrupt_walks(id: String, floor_id: int, bounds: Rect2, nearby: Variant = null) -> void:
	if _clear_walks==0: return
	var ids: Array = _query(floor_id,bounds) if nearby==null else nearby
	for other: String in ids:
		if other!=id and walk_range_overlaps(other,floor_id,bounds): _release_walk(_records[other])

# An admitted candidate supplies its current body or its accepted sweep.
# Compound bodies keep their individual occupied parts.
func hits_sweep(id: String, proposed: Record, shoulder_axis: Vector2 = Vector2.ZERO, allow_parting: bool = false) -> bool:
	var accepted: Record = _sweeps.get(id)
	var current: Record = _records.get(id)
	var compound: Array[Rect2] = accepted.regions if accepted!=null else current.regions
	if compound.is_empty() and current!=null: compound = current.regions
	if not compound.is_empty():
		for region: Rect2 in compound:
			if BodySweep.intersects(proposed.sweep_from,proposed.sweep_to,region,region): return true
		return false
	var before: Rect2 = current.rect if accepted==null else accepted.sweep_from
	var after: Rect2 = before if accepted==null else accepted.sweep_to
	if allow_parting and BodySweep.parting_shoulders(proposed.sweep_from,proposed.sweep_to,before,after): return false
	if shoulder_axis!=Vector2.ZERO:
		var inset := shoulder_axis*BodySweep.EDGE_BRUSH
		var first: Rect2 = proposed.sweep_from.grow_individual(-inset.x,-inset.y,-inset.x,-inset.y)
		var last: Rect2 = proposed.sweep_to.grow_individual(-inset.x,-inset.y,-inset.x,-inset.y)
		return BodySweep.intersects(first,last,before,after)
	return BodySweep.intersects(proposed.sweep_from,proposed.sweep_to,before,after)

func sweep_overlaps(id: String, floor_id: int, rect: Rect2) -> bool:
	var sweep: Record = _sweeps.get(id)
	if sweep==null or sweep.floor_id!=floor_id: return false
	if sweep.regions.is_empty(): return rect.intersects(sweep.sweep_bounds,false)
	return _overlap(sweep,rect)

func sweep_intersects(floor_id: int, rect: Rect2, ignored_id: String, ignored_ids: Array = [], nearby: Variant = null) -> bool:
	if _sweeps.is_empty(): return false
	for id: String in (_query(floor_id,rect) if nearby==null else nearby):
		if id!=ignored_id and not id in ignored_ids and sweep_overlaps(id,floor_id,rect): return true
	return false

func overlaps(id: String, floor_id: int, rect: Rect2) -> bool:
	var entry: Record=_records.get(id)
	return entry!=null and entry.boundary==_boundary and entry.floor_id==floor_id and _overlap(entry,rect)

func _query(floor_id: int, rect: Rect2) -> Array:
	if not _has_current_records and _sweeps.is_empty(): return []
	var hits: Variant = _tree.query_rect_ids(floor_id,rect)
	if hits is Array: return hits
	push_error("空间查询失败：" + str(hits))
	return _tree.query_rect(floor_id,rect).ids

func rectangle(id: String) -> Rect2:
	return (_records[id] as Record).rect

func record(id: String) -> Record:
	return _records.get(id) as Record
