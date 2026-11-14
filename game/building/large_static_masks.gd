extends RefCounted

# The existing native mask ABI uses the complete 96 x 96 floor. Rectangles
# below describe forbidden anchor positions, not smaller actors or new facts.
const SIDE: int=96
const GRID: Rect2i=Rect2i(0,0,SIDE,SIDE)

static func build(query: RefCounted) -> Dictionary:
	var base: Dictionary=PlatformArrivalMath.unit_static_masks({"source":query.source,"doors":query._doors})
	if not base.get("ready",false):return base
	var size: int = int(query._size)
	var obstacles: Array[Rect2i] = []
	if size>SIDE:
		obstacles.append(GRID)
	else:
		# An occupied unit cell excludes every anchor that covers it. Expand
		# contiguous runs once, including those outside the owned plots.
		var available: PackedByteArray = base.enabled
		for y: int in SIDE:
			var x: int = 0
			while x<SIDE:
				if available[y*SIDE+x]!=0:
					x+=1
					continue
				var first: int = x
				while x<SIDE and available[y*SIDE+x]==0: x+=1
				_append(obstacles,Rect2i(first,y,x-first,1).grow_individual(size-1,size-1,0,0))
		obstacles.append(Rect2i(SIDE-size+1,0,size-1,SIDE))
		obstacles.append(Rect2i(0,SIDE-size+1,SIDE,size-1))
		var doors: Dictionary = {}
		for door: Dictionary in query._doors:
			if not door.ok: continue
			var line: int = int(door.opening.position.y if door.axis=="x" else door.opening.position.x)
			doors.get_or_add(Vector2i(0 if door.axis=="x" else 1,line),[]).append(door)
		for wall: Dictionary in query._walls:
			var horizontal: bool = wall.axis=="x"
			var openings: Array = doors.get(Vector2i(0 if horizontal else 1,int(wall.line)),[])
			_append_wall_blocks(obstacles,wall,openings,size)
	var records: Dictionary={}
	for index: int in obstacles.size():
		var rectangle: Rect2i=obstacles[index]
		records[str(index)]={"cell":[rectangle.position.x,rectangle.position.y],"footprint":[rectangle.size.x,rectangle.size.y]}
	# The two bodies of an adjacent step overlap by at least one cell.
	# A perpendicular integer wall crosses an endpoint with the same section.
	# Along a wall, sections that both cross share a positive interval, so they
	# must use the same opening. door_quote rejects any widening across the
	# next door's original start, keeping approved openings on a line disjoint.
	var transformed: Dictionary={"layout":{"plots":query.source.layout.plots,"blocked":[],"wall_edges":[],"doors":[]},"rooms":{},"facilities":records,"connectors":{}}
	return PlatformArrivalMath.unit_static_masks({"source":transformed,"doors":[]})

static func _append_wall_blocks(obstacles: Array[Rect2i], wall: Dictionary, openings: Array, size: int) -> void:
	var horizontal: bool = wall.axis=="x"
	var first: int = int(wall.low)-size+1
	var length: int = int(wall.high)-first
	var crossing: int = int(wall.line)-size+1
	var strip := Rect2i(first,crossing,length,size-1) if horizontal else Rect2i(crossing,first,size-1,length)
	strip = strip.intersection(GRID)
	if not strip.has_area(): return
	if openings.is_empty():
		obstacles.append(strip)
		return
	var spans: Array[Vector2i] = [Vector2i(strip.position.x,strip.end.x) if horizontal else Vector2i(strip.position.y,strip.end.y)]
	for door: Dictionary in openings:
		var opening: Rect2 = door.opening
		var a: int = int(opening.position.x if horizontal else opening.position.y)
		var b: int = int(opening.end.x if horizontal else opening.end.y)
		# A single door must cover the whole overlap with the wall segment.
		var low: int = first if a<=int(wall.low) else a
		var high: int = int(wall.high) if b>=int(wall.high) else b-size+1
		if low>=high: continue
		var blocked: Array[Vector2i] = []
		for span: Vector2i in spans:
			if high<=span.x or low>=span.y:
				blocked.append(span)
			else:
				if span.x<low: blocked.append(Vector2i(span.x,low))
				if high<span.y: blocked.append(Vector2i(high,span.y))
		spans = blocked
		if spans.is_empty(): break
	for span: Vector2i in spans:
		obstacles.append(Rect2i(span.x,strip.position.y,span.y-span.x,strip.size.y) if horizontal else Rect2i(strip.position.x,span.x,strip.size.x,span.y-span.x))

static func _append(rectangles: Array[Rect2i], rectangle: Rect2i) -> void:
	rectangle=rectangle.intersection(GRID)
	if rectangle.has_area():rectangles.append(rectangle)
