extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args: PackedStringArray=OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Expected absolute result path followed by optional current-desk selectors")
		quit(2)
		return
	var selected: Array=[]
	for index: int in range(1,args.size()):selected.append(args[index])
	var result: Dictionary=preload("res://tests/acceptance/guidance_desk_queue_current.gd").new().run_current_desk_queue(HospitalContent.new(),selected)
	var file: FileAccess=FileAccess.open(args[0],FileAccess.WRITE)
	if file==null:
		push_error("Cannot write current desk queue result")
		quit(2)
		return
	file.store_string(JSON.stringify(result,"  "))
	file.close()
	print(JSON.stringify(result))
	quit(0 if result.ok else 1)
