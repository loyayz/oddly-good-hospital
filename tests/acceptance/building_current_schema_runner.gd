extends SceneTree

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var output: String = ""
	var selected: Array = []
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--case="): selected.append(arg.trim_prefix("--case="))
		elif arg.begins_with("--output="): output = arg.trim_prefix("--output=")
	var result: Dictionary = preload("res://tests/acceptance/building_current_schema.gd").new().run(HospitalContent.new(),selected)
	if not output.is_empty():
		var file: FileAccess = FileAccess.open(output,FileAccess.WRITE)
		if file==null:
			push_error("Cannot write current-building-schema result")
			quit(2)
			return
		file.store_string(JSON.stringify(result,"  "))
		file.close()
	print("BUILDING_CURRENT_SCHEMA "+JSON.stringify(result))
	quit(0 if result.ok else 1)
