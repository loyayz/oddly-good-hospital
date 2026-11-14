extends RefCounted

# The desk calls this once for the patient it finishes serving. The caller
# supplies the currently available destinations and owns the resulting handoff.
static func choose(world: WorldState, kind: String, destinations: Array) -> String:
	if destinations.is_empty(): return ""
	if kind=="surgery": return str(destinations[world.draw("registration",destinations.size())])
	var first_in_room: Dictionary = {}
	for id: String in destinations:
		first_in_room.get_or_add(str(world.facts.facilities[id].get("room_id","")),id)
	var rooms: Array = first_in_room.keys()
	rooms.sort()
	return str(first_in_room[rooms[world.draw("registration",rooms.size())]])
