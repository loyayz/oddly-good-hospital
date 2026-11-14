extends SceneTree

const Suite = preload("res://tests/acceptance/space.gd")
const Boundary = preload("res://tests/acceptance/lift_unarrived_head.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var selector: String = ""
	var output: String = ""
	var checkpoint: Dictionary = {"checkpoint":"","sha":"","manifest":""}
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--case="): selector=arg.trim_prefix("--case=")
		if arg.begins_with("--output="): output=arg.trim_prefix("--output=")
		for key: String in ["checkpoint","sha","manifest"]:
			if arg.begins_with("--"+key+"="): checkpoint[key]=arg.trim_prefix("--"+key+"=")
	if not selector in Boundary.SELECTORS or output.is_empty() or FileAccess.file_exists(output): quit(2);return
	var suite = Suite.new()
	suite.content=HospitalContent.new()
	if not suite.content.error.is_empty(): quit(2);return
	var result: Dictionary = Boundary.new().run_case(suite,selector,checkpoint)
	var file: FileAccess = FileAccess.open(output,FileAccess.WRITE)
	if file==null: push_error("WRITE_PERMISSION_INSUFFICIENT: "+output);quit(2);return
	file.store_string(JSON.stringify(result,"\t"));file.close()
	print(JSON.stringify({"ok":result.ok,"selector":selector,"checks":result.get("checks",{}),"errors":result.get("errors",[])}))
	quit(0 if result.ok else 1)
