extends SceneTree
var count: int = 0
func _initialize() -> void:
	var u: Rect2 = Rect2(0,0,1,1)
	for case: Array in [
		[u,u,Rect2(1,0,1,1),Rect2(1,0,1,1),false],
		[u,u,Rect2(0.5,0.5,1,1),Rect2(0.5,0.5,1,1),true],
		[u,Rect2(2,0,1,1),Rect2(2,0,1,1),u,true],
		[u,Rect2(1,0,1,1),Rect2(2,0,1,1),Rect2(2,0,1,1),false],
		[u,Rect2(2,2,1,1),Rect2(0,2,1,1),Rect2(0,2,1,1),false],
		[u,Rect2(2,2,1,1),Rect2(1,1,1,1),Rect2(1,1,1,1),true],
		[u,Rect2(-1,0,1,1),Rect2(1,0,1,1),Rect2(1,0,1,1),false],
		[u,Rect2(0,0,2,1),Rect2(1.5,0,1,1),Rect2(1.5,0,1,1),true],
		[u,Rect2(0,0,0.5,1),Rect2(0.75,0,1,1),Rect2(0.75,0,1,1),true]
	]:
		if BodySweep.intersects(case[0],case[1],case[2],case[3])!=case[4]:
			push_error("Explicit boundary expectation failed "+str(case)); quit(1); return
		count+=1
	# A stationary pair must agree with Godot's independently implemented
	# strict rectangle predicate, including float32-adjacent edge positions.
	for delta: float in [-0.000001,-0.0000001,0.0,0.0000001,0.000001]:
		for x: int in 96:
			var a: Rect2 = Rect2(x,0,1,1)
			var b: Rect2 = Rect2(x+1.0+delta,0,1,1)
			if BodySweep.intersects(a,a,b,b)!=a.intersects(b,false): quit(3); return
			count+=1
	print("Body sweep boundaries: ",count)
	quit(0)
