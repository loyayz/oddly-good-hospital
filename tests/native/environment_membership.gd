extends SceneTree

func _initialize() -> void:
	var content: HospitalContent = HospitalContent.new()
	var space: HospitalSpace = HospitalSpace.new(content)
	var world: WorldState = HospitalFactory.create(HospitalSnapshots.uuid(),"覆盖范围",false,content)
	var environment: HospitalEnvironment = HospitalEnvironment.new(content,space)
	for size: Vector2i in [Vector2i.ONE,Vector2i(1,4),Vector2i(2,3),Vector2i(8,8)]:
		for origin: Vector2i in [Vector2i.ZERO,Vector2i(4,5),Vector2i(95,95)]:
			var facility: Dictionary = {"id":"facility","definition_id":"core:FUR09","cell":[origin.x,origin.y],"footprint":[size.x,size.y]}
			world.put("facilities","facility",facility)
			var footprint: Rect2i = Rect2i(origin,size)
			for x: int in range(origin.x-1,footprint.end.x+1):
				for y: int in range(origin.y-1,footprint.end.y+1):
					var cell: Vector2i = Vector2i(x,y)
					var key: Variant = cell if Rect2i(0,0,96,96).has_point(cell) else "%d:%d"%[x,y]
					var actual: bool = environment._facility_in_coverage(world,facility,{key:false})
					if actual!=footprint.has_point(cell):
						push_error("Facility coverage disagrees at "+str(cell))
						quit(1)
						return
	print("Facility footprint coverage passed")
	quit(0)
