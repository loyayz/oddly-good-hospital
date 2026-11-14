extends RefCounted

var stages: Dictionary = {}

func finish(stage: String, started: int) -> void:
	var elapsed: int = Time.get_ticks_usec()-started
	stages[stage] = elapsed
	print("CASE_STAGE "+JSON.stringify({"stage":stage,"elapsed_us":elapsed}))

func report() -> Dictionary:
	return {"stages_us":stages.duplicate()}
