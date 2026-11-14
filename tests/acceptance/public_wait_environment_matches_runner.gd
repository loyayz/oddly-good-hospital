extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size()!=1:
		push_error("Expected absolute public-wait environment result path")
		quit(2)
		return
	var result: Dictionary = preload("res://tests/acceptance/public_wait_environment_matches.gd").new().run_case(HospitalContent.new())
	var output: FileAccess = FileAccess.open(args[0],FileAccess.WRITE)
	if output==null:
		push_error("Cannot write public-wait environment result")
		quit(2)
		return
	output.store_string(JSON.stringify(result,"  "))
	output.close()
	print(JSON.stringify(result))
	quit(0 if result.get("ok",false) else 1)
