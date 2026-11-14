extends "res://tests/acceptance/directional_elevator_contract.gd"

# Select the existing requirement-derived actual-arrival FIFO scenario without
# running the other directional scenarios or copying its implementation.
func run() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size()!=1:
		push_error("Expected absolute FIFO result path")
		quit(2)
		return
	suite.content = HospitalContent.new()
	var result: Dictionary = journey("arrival_fifo",[{"id":"early_request","floor":1,"cell":[60,92]},{"id":"late_request","floor":1,"cell":[41,77]}],4,{"early_request":2,"late_request":2})
	var file: FileAccess = FileAccess.open(args[0],FileAccess.WRITE)
	if file==null:
		push_error("Cannot write FIFO result")
		quit(2)
		return
	file.store_string(JSON.stringify(result,"  "))
	file.close()
	print(JSON.stringify(result))
	quit(0 if result.ok else 1)
