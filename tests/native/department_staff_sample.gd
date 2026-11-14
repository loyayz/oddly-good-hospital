extends SceneTree

func _initialize() -> void:
	var content: HospitalContent = HospitalContent.new()
	var world: WorldState = HospitalFactory.create(HospitalSnapshots.uuid(),"每日采样",true,content)
	var experience: HospitalExperience = HospitalExperience.new(content)
	experience.ensure(world)
	var id: String = "starter_nurse"
	var nurse: Dictionary = world.facts.staff[id]
	nurse.energy = 35.0
	nurse.on_shift = true
	nurse.life_task = {"phase":"rest"}
	world.facts.sim_tick = WorldState.TICKS_PER_DAY-1
	experience.sample(world)
	var yesterday: Dictionary = world.facts.patient_experience.staff_days["0"][id]
	var resting: Dictionary = {"ticks":1,"rest_ticks":1,"required_rest_ticks":1,"energy_total":35.0}
	world.facts.sim_tick += 1
	nurse.energy = 35.5
	nurse.life_task.phase = "working"
	experience.sample(world)
	nurse.on_shift = false
	experience.sample(world)
	var today: Dictionary = world.facts.patient_experience.staff_days["1"][id]
	var working: Dictionary = {"ticks":2,"rest_ticks":0,"required_rest_ticks":1,"energy_total":71.0}
	var ok: bool = yesterday==resting and today==working
	print(JSON.stringify({"passed":ok,"yesterday":yesterday,"today":today}))
	quit(0 if ok else 1)
