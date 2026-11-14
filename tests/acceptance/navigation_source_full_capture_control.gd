extends RefCounted

func capture_source(space: HospitalSpace, world: WorldState, floor_id: int) -> Dictionary:
	var layout: Dictionary = HospitalSpace.floor_layout(world,floor_id)
	var source_layout: Dictionary = {"plots":layout.get("plots",[]).duplicate(true),"blocked":layout.get("blocked",[]).duplicate(true),
		"wall_edges":layout.get("wall_edges",[]).duplicate(true),"doors":[]}
	for door: Dictionary in layout.get("doors",[]):
		var shape: Dictionary = {}
		for field: String in ["id","cell","span","axis","room_id"]:
			shape[field] = door[field].duplicate() if door[field] is Array else door[field]
		source_layout.doors.append(shape)
	var result: Dictionary = {"layout":source_layout,"rooms":{},"facilities":{},"connectors":{},"occupancy":[]}
	for id: String in world.ids("rooms"):
		var room: Dictionary = world.facts.rooms[id]
		if int(room.floor_id)==floor_id and room.get("structure_valid",true):
			result.rooms[id] = {"origin":room.origin.duplicate(),"size":room.size.duplicate()}
			for field: String in ["cells","wall_edges"]:
				if room.has(field):
					result.rooms[id][field] = room[field].duplicate(true)
	for id: String in world.ids("facilities"):
		var facility: Dictionary = world.facts.facilities[id]
		if int(facility.floor_id)==floor_id and space.content.facility_definition(facility.definition_id).get("blocks_movement",true):
			var footprint: Array = world.facts.adaptations.get(id,{}).get("footprint",facility.footprint)
			result.facilities[id] = {"cell":facility.cell.duplicate(),"footprint":footprint.duplicate()}
	for id: String in world.ids("connectors"):
		var connector: Dictionary = world.facts.connectors[id]
		if HospitalTransit.has_stop(connector,floor_id):
			result.connectors[id] = {"cell":connector.cell.duplicate(),"footprint":connector.footprint.duplicate()}
	result.occupancy = capture_occupancy(world,floor_id)
	return result

func capture_occupancy(world: WorldState, floor_id: int) -> Array:
	var result: Array = []
	for id: String in world.ids("adaptations"):
		var reservation: Dictionary = world.facts.adaptations[id]
		if reservation.kind=="facility" and int(reservation.floor_id)==floor_id:
			result.append([id,reservation.actor_id,reservation.get("staff_ids",[]).duplicate(),reservation.regions.duplicate(true)])
	return result
