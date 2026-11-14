extends RefCounted
func run(content: HospitalContent, world: WorldState) -> Dictionary:
	var space:=HospitalSpace.new(content)
	var public:=space.public_areas
	public._ensure(world)
	var checks: Array=[]
	var actor: Dictionary = {}
	for candidate: Dictionary in world.facts.actors.values():
		if candidate.location.kind=="floor": actor=candidate;break
	if actor.is_empty() or public._regions.is_empty(): return {"passed":false,"reason":"Expected a legal floor actor and public region"}
	var area: Dictionary = public._regions.front().duplicate(true)
	var original: Dictionary = area.duplicate(true)
	var geometry: Dictionary = public._entry_geometry_view(world,actor,area)
	checks.append(is_same(geometry,public._entry_geometry_view(world,actor,original)))
	# Changing a borrowed container cannot rewrite the key held by the cache.
	area.ref.anchor[0] += 1
	checks.append(not is_same(geometry,public._entry_geometry_view(world,actor,area)))
	checks.append(is_same(geometry,public._entry_geometry_view(world,actor,original)))
	var constraints: Dictionary=public._wait_constraints(world)
	for floor_id: int in constraints.doors:
		var first: BodyIndex = public._current_wait_doors(world,floor_id)
		checks.append(first._records.size()==constraints.doors[floor_id].size())
		checks.append(is_same(first,public._current_wait_doors(world,floor_id)))
	public.invalidate()
	checks.append(public._revision==-1) # invalidate is intentionally lazy.
	return {"passed":not false in checks,"checks":checks.size()}
