extends RefCounted

static func set_misses(facts: Dictionary, content: HospitalContent, count: int) -> void:
	var misses: Array = []
	misses.resize(count)
	misses.fill("")
	set_draws(facts,content,misses)

static func set_draws(facts: Dictionary, content: HospitalContent, purposes: Array) -> void:
	var chance: int = int(content.balance.amenity_flow.need_probability_bp)
	var rng := RandomNumberGenerator.new()
	for seed_value: int in range(1,200000):
		rng.seed = seed_value
		var initial: int = rng.state
		var matches: bool = true
		for purpose: String in purposes:
			var roll: int = rng.randi_range(0,19999)
			match purpose:
				"toilet": matches = roll<chance
				"water": matches = roll>=chance and roll<2*chance
				"": matches = roll>=2*chance
			if not matches: break
		if matches:
			facts.rng.amenity = {"algorithm":"godot-pcg32-4.7.2","seed_decimal":str(seed_value),"state_decimal":str(initial)}
			return
	assert(false,"No seed matching the selected amenity outcomes")
