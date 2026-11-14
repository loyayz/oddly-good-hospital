class_name ConvoyPortal
extends RefCounted

# An exterior straight approach gives the convoy room to reach the door in order.
static func plan(space: HospitalSpace, _world: WorldState, connection: Dictionary, _primary: String, members: Array, convoy: Dictionary) -> Dictionary:
	var definition: Dictionary = space.content.definition("vertical_connectors",connection.definition_id)
	if definition.kind!="lift": return {"ok":false,"reason":"楼梯一次只通行一人"}
	var inward := -Vector2(LiftLandingQueue._normal(connection))
	var shift := Vector2.ONE*float(convoy.shift)
	var entry: Vector2 = LiftLandingQueue.entry_point(connection,int(definition.max_clearance_cells),float(convoy.size),0)-shift
	var span: float = float(convoy.spacing)*(members.size()-1)
	var approach: Vector2 = entry-inward*span
	var exit: Vector2 = approach-inward*LiftLandingQueue.BOARDING_LANE
	return {"ok":true,"reason":"","entry":[entry.x,entry.y],"egress":[approach.x,approach.y],"exit":[exit.x,exit.y],"inward":[inward.x,inward.y]}

static func predict(convoy: Dictionary, plan: Dictionary, floor_id: int) -> Dictionary:
	var result: Dictionary = convoy.duplicate()
	var head: Vector2 = ConvoyTrail.point(plan.exit)
	var tail: Vector2 = head+ConvoyTrail.point(plan.inward)*float(convoy.spacing)*(convoy.centers.size()-1)
	result.points = [[tail.x,tail.y],[head.x,head.y]] if convoy.centers.size()>1 else [[head.x,head.y]]
	result.floor_id = floor_id
	return result
