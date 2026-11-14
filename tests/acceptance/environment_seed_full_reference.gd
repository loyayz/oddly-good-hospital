extends "res://tests/acceptance/environment_seed_inspection.gd"

func _prepare_coverage_seed(source: HospitalEnvironment, _requests: Array) -> Dictionary:
	var seed: Dictionary = {}
	for floor_id: int in source._coverage_cache:
		seed[floor_id] = {"retained":source._coverage_cache[floor_id].coverage.duplicate(),"current":{}}
	for floor_id: int in source._query.coverage:
		var entry: Dictionary = seed.get_or_add(floor_id,{"retained":{}})
		entry.current = source._query.coverage[floor_id].duplicate()
	for entry: Dictionary in seed.values():
		entry.retained.make_read_only()
		entry.current.make_read_only()
		entry.make_read_only()
	seed.make_read_only()
	remember(seed)
	return seed
