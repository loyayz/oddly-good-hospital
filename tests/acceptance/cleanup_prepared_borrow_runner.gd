extends SceneTree

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size()<2:
		push_error("Expected output JSON and explicit navigation field case selectors")
		quit(2)
		return
	var content: HospitalContent = HospitalContent.new()
	var result: Dictionary
	if not content.error.is_empty():
		result = {"ok":false,"reason":content.error}
	else:
		result = preload("res://tests/acceptance/cleanup_prepared_borrow.gd").new().run(content,Array(args.slice(1)))
		result.ok = not result.checks.values().has(false)
	var writer: FileAccess = FileAccess.open(args[0],FileAccess.WRITE)
	if writer==null:
		quit(3)
		return
	writer.store_string(JSON.stringify(result,"\t"))
	writer.close()
	print(JSON.stringify(result))
	quit(0 if result.ok else 1)
