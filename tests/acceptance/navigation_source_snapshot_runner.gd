extends SceneTree

func _initialize() -> void:call_deferred("_run")

func _run() -> void:
	var args: PackedStringArray=OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Expected absolute source-snapshot result path and optional selectors")
		quit(2)
		return
	var selected: Array=[]
	for value: String in args.slice(1):selected.append(value.trim_prefix("--case="))
	var result: Dictionary=preload("res://tests/acceptance/navigation_source_snapshot.gd").new().run(HospitalContent.new(),selected)
	var file: FileAccess=FileAccess.open(args[0],FileAccess.WRITE)
	if file==null:
		push_error("Cannot write source-snapshot result")
		quit(2)
		return
	file.store_string(JSON.stringify(result,"  "))
	file.close()
	print(JSON.stringify(result))
	quit(0 if result.ok else 1)
