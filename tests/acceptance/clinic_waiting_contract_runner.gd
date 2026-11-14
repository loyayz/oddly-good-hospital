extends SceneTree

const Contract = preload("res://tests/acceptance/clinic_waiting_contract.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size()<1 or args.size()>2:
		push_error("Expected absolute result path and optional comma-separated waiting selectors")
		quit(2)
		return
	var selectors: Array = Array(args[1].split(",")) if args.size()==2 else Contract.SELECTORS.duplicate()
	var result: Dictionary = Contract.new().run(HospitalContent.new(),selectors)
	var output: FileAccess = FileAccess.open(args[0],FileAccess.WRITE)
	if output==null:
		push_error("Cannot write waiting result: "+args[0])
		quit(2)
		return
	output.store_string(JSON.stringify(result,"  "))
	output.close()
	print(JSON.stringify(result))
	quit(0 if result.ok else 1)
