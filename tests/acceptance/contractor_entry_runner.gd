extends SceneTree

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size()!=1:
		push_error("Expected output JSON for contractor entry handoff")
		quit(2)
		return
	var result: Dictionary = preload("res://tests/acceptance/contractor_entry.gd").new().run(HospitalContent.new())
	FileAccess.open(args[0],FileAccess.WRITE).store_string(JSON.stringify(result,"\t"))
	print(JSON.stringify(result))
	quit(0 if result.ok else 1)
