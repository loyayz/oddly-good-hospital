extends SceneTree

func empty_mask() -> PackedByteArray:
	var mask: PackedByteArray = PackedByteArray()
	mask.resize(9216)
	mask.fill(0)
	return mask

func expected(size: int, offset: Vector2, reservations: Array, original: PackedByteArray) -> PackedByteArray:
	var mask: PackedByteArray = original.duplicate()
	for y: int in 96:
		for x: int in 96:
			var body: Rect2 = Rect2(Vector2(x,y)+offset,Vector2.ONE*size)
			for reservation: Dictionary in reservations:
				for region: Rect2 in reservation.regions:
					if body.intersects(region,false): mask[y*96+x] = 1
	return mask

func _initialize() -> void:
	var content: HospitalContent = HospitalContent.new()
	var world: WorldState = HospitalFactory.create(HospitalSnapshots.uuid(),"通行几何",true,content)
	var space: HospitalSpace = HospitalSpace.new(content)
	var clearance: RouteClearance = RouteClearance.new(space,world,world.facts.actors.starter_nurse,1)
	var regions: Array = [[],[Rect2(0,0,1,1)],[Rect2(5.25,7.75,2.5,3.5)],[Rect2(-4,-3,8,8)],[Rect2(95,95,3,3)],[Rect2(1,1,8,8),Rect2(3,3,4,4)],[Rect2(7,7,0,0)]]
	var checks: int = 0
	for size: int in [1,2,3,8]:
		clearance._size = size
		for offset: Vector2 in [Vector2.ZERO,Vector2(0.25,-0.5),Vector2(-1,2),Vector2(95.5,95.5)]:
			for values: Array in regions:
				var reservations: Array[Dictionary] = [{"regions":values}]
				clearance._reservations = reservations
				for filled: bool in [false,true]:
					var original: PackedByteArray = empty_mask()
					if filled:
						for id: int in range(0,9216,17): original[id] = 1
					var want: PackedByteArray = expected(size,offset,reservations,original)
					if clearance._mark_reservation_mask(original.duplicate(),offset)!=want:
						push_error("Incorrect reservation mask")
						quit(1)
						return
					checks += 9216
	print("Reservation cells checked: ",checks)
	quit(0)
