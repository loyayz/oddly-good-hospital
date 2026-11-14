extends SceneTree
const Current = preload("res://game/view/skinned_pose_batch.gd")
const BOUNDS = AABB(Vector3(-10,-10,-10),Vector3(100,100,100))
var failures: Array = []
func _initialize() -> void: call_deferred("_run")
func _check(value: bool, label: String) -> void:
	if not value: failures.append(label)
func _fixture(script: Script, count: int, bones: int) -> Dictionary:
	var holder = Node3D.new()
	root.add_child(holder)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO,Vector3.RIGHT,Vector3.UP])
	arrays[Mesh.ARRAY_BONES] = PackedInt32Array([0,0,0,0,0,0,0,0,0,0,0,0])
	arrays[Mesh.ARRAY_WEIGHTS] = PackedFloat32Array([1,0,0,0,1,0,0,0,1,0,0,0])
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	mesh.surface_set_material(0,StandardMaterial3D.new())
	var skin = Skin.new()
	for bone in bones: skin.add_bind(bone,Transform3D.IDENTITY)
	var sources: Array[MeshInstance3D] = []
	var skeletons: Array[Skeleton3D] = []
	for row in count:
		var wrapper = Node3D.new()
		holder.add_child(wrapper)
		wrapper.position = Vector3(row,0,0)
		var skeleton = Skeleton3D.new()
		skeleton.name = "Skeleton"
		for bone in bones:
			skeleton.add_bone("b"+str(bone))
			skeleton.set_bone_pose_position(bone, Vector3(0,float(bone)*0.01,0))
		wrapper.add_child(skeleton)
		var source = MeshInstance3D.new()
		source.mesh = mesh
		source.skin = skin
		source.skeleton = NodePath("../Skeleton")
		wrapper.add_child(source)
		sources.append(source)
		skeletons.append(skeleton)
	var batch = script.new()
	holder.add_child(batch)
	_check(batch.bind_sources(sources,skeletons).is_empty(),"bind")
	return {"holder":holder,"batch":batch,"sources":sources,"skeletons":skeletons}
func _check_frame(fixture: Dictionary) -> void:
	var batch = fixture.batch
	_check(batch._instances.visible and batch._instances.custom_aabb==BOUNDS,"batch visible within expected bounds")
	for source: MeshInstance3D in fixture.sources:
		_check(not source.visible,"batched source hidden")
	var image: Image = batch._images[batch._current_page]
	_check(image.get_pixel(0,0).is_equal_approx(Color(1,0,0,0)),"actual matrix basis")
	for row: int in image.get_height():
		for column: int in image.get_width():
			if row>=fixture.sources.size() or column>=batch._bone_count*3:
				_check(image.get_pixel(column,row)==Color(0,0,0,0),"zero padding")

func _run() -> void:
	for shape: Array in [[1,1],[3,21],[64,40]]:
		var fixture: Dictionary = _fixture(Current,shape[0],shape[1])
		for iteration: int in 6:
			fixture.batch.position = Vector3(iteration*0.25,iteration*0.1,1)
			fixture.sources[0].get_parent().rotation.y = iteration*0.02
			fixture.skeletons[0].set_bone_pose_position(0,Vector3(0,iteration*0.05,0))
			_check(fixture.batch.publish(BOUNDS),"publish")
			_check_frame(fixture)
		fixture.sources[-1].scale = Vector3(2,1,1)
		_check(not fixture.batch.publish(BOUNDS),"suspend scaled")
		fixture.sources[-1].scale = Vector3.ONE
		_check(fixture.batch.publish(BOUNDS),"recover scaled")
		_check_frame(fixture)
		_check(not fixture.batch.publish(AABB()),"empty bounds")
		_check(fixture.batch.publish(BOUNDS),"recover bounds")
		var meshes: Array[MeshInstance3D] = [fixture.sources[0]]
		var skeletons: Array[Skeleton3D] = [fixture.skeletons[0]]
		_check(fixture.batch.bind_sources(meshes,skeletons).is_empty(),"rebind")
		fixture.sources = meshes
		_check(fixture.batch.publish(BOUNDS),"publish rebound")
		_check_frame(fixture)
		fixture.holder.free()
	print(JSON.stringify({"failures":failures}))
	quit(0 if failures.is_empty() else 1)
