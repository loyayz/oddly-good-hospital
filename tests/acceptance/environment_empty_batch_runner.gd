extends SceneTree
func _initialize()->void:call_deferred("run")
func run()->void:
 var args:PackedStringArray=OS.get_cmdline_user_args()
 if args.size()<2:push_error("Expected output and ENV-EMPTY selectors");quit(2);return
 var content := HospitalContent.new()
 if not content.error.is_empty():push_error(content.error);quit(2);return
 var result:Dictionary=preload("res://tests/acceptance/environment_empty_batch.gd").new().run_selected(content,Array(args.slice(1)))
 FileAccess.open(args[0],FileAccess.WRITE).store_string(JSON.stringify(result,"\t"));print(JSON.stringify(result));quit(0 if result.ok else 1)
