class_name BodySweep
extends RefCounted

# Edge contact during ordinary walking and when separating after a brush.
const EDGE_BRUSH: float = 0.1

# After a legal brush, a change of heading can separate the shoulders.
# Each signed edge gap varies linearly throughout the accepted sweeps.
static func parting_shoulders(a0: Rect2, a1: Rect2, b0: Rect2, b1: Rect2) -> bool:
	if not a0.intersects(b0,false): return false
	for axis: Vector2 in [Vector2.RIGHT,Vector2.DOWN]:
		var depth := (a0.end-b0.position).dot(axis)
		if depth<=EDGE_BRUSH and (a1.end-b1.position).dot(axis)<depth: return true
		depth = (b0.end-a0.position).dot(axis)
		if depth<=EDGE_BRUSH and (b1.end-a1.position).dot(axis)<depth: return true
	return false

# Exact overlap interval for two linearly moving axis-aligned envelopes.
# Broadphase rectangles only identify candidates; touching edges remain legal.
static func intersects(a0: Rect2, a1: Rect2, b0: Rect2, b1: Rect2) -> bool:
	# Each edge difference is linear. Only a change between overlap and
	# separation needs a crossing time. Zero is strict edge contact.
	var enter: float = 0.0
	var leave: float = 1.0
	var initial: float
	var final: float
	initial = a0.position.x-b0.end.x
	final = a1.position.x-b1.end.x
	if final>=0.0:
		if initial>=0.0: return false
		leave = minf(leave,-initial/(final-initial))
	elif initial>=0.0: enter = maxf(enter,-initial/(final-initial))
	if enter>=leave: return false
	initial = b0.position.x-a0.end.x
	final = b1.position.x-a1.end.x
	if final>=0.0:
		if initial>=0.0: return false
		leave = minf(leave,-initial/(final-initial))
	elif initial>=0.0: enter = maxf(enter,-initial/(final-initial))
	if enter>=leave: return false
	initial = a0.position.y-b0.end.y
	final = a1.position.y-b1.end.y
	if final>=0.0:
		if initial>=0.0: return false
		leave = minf(leave,-initial/(final-initial))
	elif initial>=0.0: enter = maxf(enter,-initial/(final-initial))
	if enter>=leave: return false
	initial = b0.position.y-a0.end.y
	final = b1.position.y-a1.end.y
	if final>=0.0:
		if initial>=0.0: return false
		leave = minf(leave,-initial/(final-initial))
	elif initial>=0.0: enter = maxf(enter,-initial/(final-initial))
	return enter<leave
