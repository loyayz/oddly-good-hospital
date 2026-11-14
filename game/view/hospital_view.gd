class_name HospitalView
extends Node3D

const Palette = preload("res://game/view/hospital_palette.gd")
const SharedResources = preload("res://game/view/view_resources.gd")
const WALL_DEPTH_M: float = 0.12
const DOOR_FRAME_M: float = 0.12
const DOOR_DEPTH_M: float = 0.15

var world: WorldState
var content: HospitalContent
var observed_floor: int = 1
var low_motion: bool = false
var camera: Camera3D
var _actors: Dictionary = {}
var _actor_models: Dictionary = {}
var _facilities: Dictionary = {}
var _decorations: Node3D
var _selected: String = "patient"
var _geometry: HospitalSpace
var _skin_batches: Array[SkinnedPoseBatch] = []
var _skin_actor_ids: Dictionary = {}
var bind_error: String = ""
var work_budget: ViewWorkBudget
var follow_actor: String = ""
var _case_props: Dictionary = {}
var _machine_props: Dictionary = {}
var _wall_nodes: Dictionary = {}
var _door_frames: Dictionary = {}
var _extension_nodes: Dictionary = {}
var _labels: Array[Label3D] = []
var _actor_labels: Dictionary = {}
var hospital_session: String = ""
var view_generation: int = 0
var walls_cut: bool = false
var _resources: RefCounted = SharedResources.new()
var _bindings: Dictionary = {}
var _binding_next: int = 0
var _pending_resources: Array[Dictionary] = []
var _geometry_signature: String = ""
var _decoration_nodes: Dictionary = {}
var _floor_facilities: Array[String] = []
var _facility_signatures: Dictionary = {}
var _camera_target: Vector3 = Vector3(24,0,24)
var _retiring: Array[WeakRef] = []
var _selection_outline: Node3D
var _environment_marks: Node3D
var _environment_marks_signature: String = ""
var _environment_heatmap: MultiMeshInstance3D
var _heatmap_stamp: String = ""
var _heatmap_subjects: Array[String] = []
var _equipment_marks: Dictionary = {}
var _entity_frustum: Array[Plane] = []
var _visual_sources: Dictionary = {}
var _presentation_basis: Array = []
var _presentation: Dictionary = {}
var _current_heatmap_stamp: String = ""
var _publishing_resources: bool = false
var _publishing_visits: Dictionary = {}
var _skin_bindings_dirty: bool = false
var _upgradable_content: String = ""
var _upgradable_definitions: Dictionary = {}
var _near_wall_material: StandardMaterial3D

func _init(database: HospitalContent) -> void:
	content = database
	_geometry = HospitalSpace.new(database)
	_near_wall_material = StandardMaterial3D.new()
	_near_wall_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_near_wall_material.albedo_color = Color(Palette.WALL,0.28)
	_near_wall_material.roughness = 0.9

func bind(state: WorldState, floor_id: int = 1, session_id: String = "") -> void:
	bind_error = ""
	view_generation += 1
	hospital_session = session_id if not session_id.is_empty() else str(state.get_instance_id())+":"+str(view_generation)
	world = state
	observed_floor = floor_id
	_pending_resources.clear()
	_clear_batches()
	for child: Node in get_children():
		_retire(child)
	_actors.clear()
	_actor_models.clear()
	_facilities.clear()
	_skin_batches.clear()
	_case_props.clear()
	_machine_props.clear()
	_wall_nodes.clear()
	_door_frames.clear()
	_extension_nodes.clear()
	_labels.clear()
	_actor_labels.clear()
	_bindings.clear()
	_geometry_signature = ""
	_decoration_nodes.clear()
	_floor_facilities.clear()
	_facility_signatures.clear()
	_environment_marks_signature = ""
	_environment_heatmap = null
	_heatmap_stamp = ""
	_heatmap_subjects.clear()
	_equipment_marks.clear()
	_visual_sources.clear()
	_presentation_basis.clear()
	_presentation.clear()
	_current_heatmap_stamp = ""
	_publishing_resources = false
	_publishing_visits = {}
	_skin_bindings_dirty = false
	var environment: WorldEnvironment = WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Palette.BACKDROP
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color("f0f2f7")
	environment.environment.ambient_light_energy = 0.32
	add_child(environment)
	var light: DirectionalLight3D = DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55,-32,0)
	light.light_color = Color("fff9f1")
	light.light_energy = 0.38
	light.shadow_enabled = true
	add_child(light)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.size = float(content.balance.camera_view.default_size_m)
	camera.position = Vector3(74.0,50.0,74.0)
	camera.look_at_from_position(camera.position,Vector3(24,0,24))
	camera.far = 180.0
	add_child(camera)
	_decorations = Node3D.new()
	add_child(_decorations)
	_selection_outline = Node3D.new()
	add_child(_selection_outline)
	_environment_marks = Node3D.new()
	add_child(_environment_marks)
	update_facts()

func set_floor(floor_id: int) -> void:
	if world!=null and floor_id!=observed_floor:
		bind(world,floor_id,hospital_session)

func _sync_geometry() -> void:
	if _same_visual_sources("geometry",[world,observed_floor,world.geometry_revision]): return
	var doors: Array = []
	var floor: FloorStaticGeometry = _geometry._navigation.floor_geometry(_geometry,world,observed_floor)
	for shape: Dictionary in floor.doors:
		var door: Dictionary = shape.door
		var span: int = int(door.span)
		while floor.opening_reason(observed_floor,door,_geometry._door_rect(door,span+1),1).is_empty():
			span += 1
		doors.append({"id":door.id,"cell":door.cell,"axis":door.axis,"span":span})
	_floor_facilities.clear()
	_facility_signatures.clear()
	for id: String in world.ids("facilities"):
		var facility: Dictionary = world.facts.facilities[id]
		if int(facility.floor_id)!=observed_floor: continue
		_floor_facilities.append(id)
		_facility_signatures[id] = str(facility.definition_id)+":"+JSON.stringify(facility.footprint)+":"+str(facility.get("rotation",0))
	var connectors: Array = []
	for connector: Dictionary in world.facts.connectors.values():
		if HospitalTransit.has_stop(connector,observed_floor):
			var definition: Dictionary = content.definition("vertical_connectors",connector.definition_id)
			connectors.append({"id":connector.id,"cell":connector.cell,"anchor":connector.anchor,"footprint":connector.footprint,
				"rotation":connector.get("rotation",0),"cabin_size":definition.cabin_size,
				"clear_width_m":definition.clear_width_m,"clear_height_m":definition.clear_height_m,"max_clearance_cells":definition.max_clearance_cells,"name":definition.name})
	var plots: Array = HospitalSpace.floor_plots(world,observed_floor)
	var blocked: Array = world.facts.floors.overrides.get(str(observed_floor),{}).get("blocked",[])
	var walls: Array = world.facts.floors.overrides.get(str(observed_floor),{}).get("wall_edges",[])
	var signature: String = JSON.stringify([plots,blocked,walls,doors,connectors],"",true,true)
	if signature==_geometry_signature: return
	var started: int = Time.get_ticks_usec()
	_geometry_signature = signature
	var wanted: Dictionary = {}
	for plot: Array in plots: wanted["plot:"+str(plot)] = {"kind":"plot","value":plot}
	for cell: Array in blocked: wanted["blocked:"+str(cell)] = {"kind":"blocked","value":cell}
	for door: Dictionary in doors: wanted["door:"+JSON.stringify(door,"",true)] = {"kind":"door","value":door}
	for edge: Dictionary in walls:
		for along: int in range(int(edge.low),int(edge.high)):
			var opening: bool = false
			for door: Dictionary in doors:
				var coordinate: int = int(door.cell[0] if door.axis=="x" else door.cell[1])
				var line: int = int(door.cell[1] if door.axis=="x" else door.cell[0])
				if door.axis==edge.axis and line==int(edge.line) and along>=coordinate and along<coordinate+int(door.span): opening = true
			if not opening:
				var unit: Dictionary = {"axis":edge.axis,"line":int(edge.line),"along":along}
				wanted["wall:"+str([edge.axis,edge.line,along])] = {"kind":"wall","value":unit}
	for connector: Dictionary in connectors: wanted["connector:"+JSON.stringify(connector,"",true)] = {"kind":"connector","value":connector}
	for key: String in _decoration_nodes.keys():
		if not wanted.has(key):
			_retire(_decoration_nodes[key])
			_decoration_nodes.erase(key)
	_wall_nodes.clear()
	_door_frames.clear()
	for key: String in wanted:
		if not _decoration_nodes.has(key):
			var node: Node3D = _make_decoration(wanted[key].kind,wanted[key].value)
			_decorations.add_child(node)
			_decoration_nodes[key] = node
		var node: Node3D = _decoration_nodes[key]
		if wanted[key].kind=="blocked":
			var cell: Array = wanted[key].value
			_wall_nodes[Vector2i(int(cell[0]),int(cell[1]))] = node
		elif wanted[key].kind=="door": _door_frames[wanted[key].value.id] = node
	if work_budget!=null: work_budget.spend(Time.get_ticks_usec()-started)

func _make_decoration(kind: String, value: Variant) -> Node3D:
	match kind:
		"plot":
			var mesh: MeshInstance3D = _box(Vector3(48,0.15,48),Palette.FLOOR)
			mesh.position = _cell_position([int(value[0])*32,int(value[1])*32],24)+Vector3(0,-0.075,0)
			return mesh
		"blocked":
			var mesh: MeshInstance3D = _box(Vector3(1.5,0.7,1.5),Palette.WALL)
			mesh.position = _cell_position(value,0.75)+Vector3(0,0.35,0)
			return mesh
		"door":
			var frame: Node3D = Node3D.new()
			frame.set_meta("span",value.span)
			frame.position = _cell_position(value.cell,0)
			if value.axis=="y": frame.rotation.y = -PI/2
			for _index: int in 3: frame.add_child(_box(Vector3.ONE,Palette.OAK))
			for _index: int in 3:
				var fill: MeshInstance3D = _box(Vector3.ONE,Palette.WALL)
				if _near_wall(value.axis,Vector2i(int(value.cell[0]),int(value.cell[1]))):
					fill.material_override = _near_wall_material
				frame.add_child(fill)
			return frame
		"wall":
			var height: float = float(content.balance.floors.height_m)
			var horizontal: bool = value.axis=="x"
			var mesh: MeshInstance3D = _box(Vector3(1.5,height,WALL_DEPTH_M) if horizontal else Vector3(WALL_DEPTH_M,height,1.5),Palette.WALL)
			var cell: Array = [value.along,value.line] if horizontal else [value.line,value.along]
			mesh.position = _cell_position(cell,0)+(Vector3(0.75,height*0.5,0) if horizontal else Vector3(0,height*0.5,0.75))
			if _near_wall(value.axis,Vector2i(int(cell[0]),int(cell[1]))): mesh.material_override = _near_wall_material
			mesh.set_meta("wall_edge",value)
			return mesh
	# Each connector owns its small platform/frame subtree, so only a changed
	# connector retires it; unrelated floor and wall nodes retain their identity.
	var root: Node3D = Node3D.new()
	var base: Vector3 = _cell_position(value.cell,0)
	var w: float = float(value.footprint[0])*HospitalSpace.CELL_METERS
	var d: float = float(value.footprint[1])*HospitalSpace.CELL_METERS
	var platform: MeshInstance3D = _box(Vector3(w,0.16,d),Palette.PLATFORM)
	platform.position = base+Vector3(w*0.5,0.08,d*0.5)
	root.add_child(platform)
	var entrance := Node3D.new()
	var doorway: Vector2 = LiftLandingQueue.door_origin(value,int(value.max_clearance_cells))
	entrance.position = _cell_position([doorway.x,doorway.y],0)
	entrance.rotation.y = -float(value.rotation)*PI/2
	root.add_child(entrance)
	var net_width: float = float(value.clear_width_m)
	var net_height: float = float(value.clear_height_m)
	for side: float in [-0.1,net_width+0.1]:
		var post: MeshInstance3D = _box(Vector3(0.2,net_height,0.2),Palette.STRUCTURE)
		post.position = Vector3(side,net_height*0.5,0)
		entrance.add_child(post)
	var header: MeshInstance3D = _box(Vector3(net_width+0.4,0.2,0.2),Palette.STRUCTURE)
	header.position = Vector3(net_width*0.5,net_height+0.1,0)
	entrance.add_child(header)
	if value.cabin_size!=null:
		var cabin_x: float = float(value.cabin_size[0])*HospitalSpace.CELL_METERS
		var cabin_z: float = float(value.cabin_size[1])*HospitalSpace.CELL_METERS
		var cabin: MeshInstance3D = _box(Vector3(cabin_x,0.16,cabin_z),Palette.SURFACE)
		cabin.position = Vector3(cabin_x*0.5,0.09,-cabin_z*0.5)
		entrance.add_child(cabin)
		var back: MeshInstance3D = _box(Vector3(cabin_x,net_height,WALL_DEPTH_M),Palette.STRUCTURE)
		back.position = Vector3(cabin_x*0.5,net_height*0.5,-cabin_z)
		entrance.add_child(back)
	_label(header,str(value.name),Vector3(0,0.5,0))
	return root

func _near_wall(axis: String, cell: Vector2i) -> bool:
	var facing: Vector3 = camera.transform.basis.z
	var along_x: bool = axis=="x"
	var near_side: Vector2i = Vector2i.DOWN if along_x else Vector2i.RIGHT
	var negative: Vector2i = cell-near_side
	var near_is_positive: bool = (facing.z if along_x else facing.x)>0.0
	var near_cell: Vector2i = cell if near_is_positive else negative
	var far_cell: Vector2i = negative if near_is_positive else cell
	return not _geometry.room_use.room_at(world,observed_floor,far_cell).is_empty() or _geometry.room_use.room_at(world,observed_floor,near_cell).is_empty()

func update_facts(interpolation_alpha: float = 1.0) -> void:
	if world == null:
		return
	_sync_geometry()
	var actor_samples: Dictionary = _sync_entities()
	_sync_environment_marks()
	var presentation: Dictionary = _presentation_index()
	_complete_resources(presentation.visits_by_actor)
	_labels = _labels.filter(func(label: Variant) -> bool: return is_instance_valid(label) and not label.is_queued_for_deletion())
	_retiring = _retiring.filter(func(reference: WeakRef) -> bool: return reference.get_ref()!=null)
	for actor_id: String in _actors:
		var actor: Dictionary = world.facts.actors[actor_id]
		var wrapper: Node3D = _actors[actor_id]
		var projected: Dictionary = actor_samples[actor_id]
		wrapper.visible = projected.visible
		if not wrapper.visible:
			continue
		var binding: Dictionary = _bindings["actor:"+actor_id]
		var current: Vector3 = projected.position
		if binding.sample_tick!=world.sim_tick or not (binding.sample_position as Vector3).is_equal_approx(current):
			var previous: Vector3 = binding.sample_position
			var delta: Vector3 = current-previous
			# Interpolate only one observed cardinal step. A skipped boundary may
			# contain a turn or transit handoff and must not cut through its wall.
			var cardinal: bool = is_zero_approx(delta.x) or is_zero_approx(delta.z)
			binding.previous_position = previous if world.sim_tick-int(binding.sample_tick)==1 and cardinal else current
			binding.sample_position = current
			binding.sample_tick = world.sim_tick
		wrapper.position = (binding.previous_position as Vector3).lerp(current,clampf(interpolation_alpha,0,1))
		var model: Node3D = _actor_models[actor_id]
		var lying: bool = actor.get("posture","standing")=="lying"
		model.rotation = Vector3(-PI/2 if lying else 0.0,float(actor.facing),0)
		model.scale.z = _reclined_thickness(actor)/float(projected.dimensions.depth_m) if lying else 1.0
		var pose: Dictionary = _pose(actor_id,presentation)
		wrapper.set_meta("business_pose",pose.name)
		if world.facts.staff.has(actor_id):
			var staff_status: Dictionary = _staff_status(actor_id)
			(_actor_labels[actor_id] as Label3D).text = str(actor.name)+"\n"+str(staff_status.text)
			wrapper.set_meta("life_attention",staff_status.attention)
		var player: AnimationPlayer = _animation_player(model)
		if player != null:
			var animation_name: StringName = _animation_name(player,pose.name)
			if animation_name.is_empty() and pose.name in ["sleep","rest","recreation"]:
				animation_name = _animation_name(player,"sit" if pose.name=="rest" else "pause")
			if not animation_name.is_empty():
				if player.current_animation != animation_name:
					player.play(animation_name)
				player.seek(float(pose.time),true)
		if _case_props.has(actor_id):
			if not world.facts.visits.has(_case_props[actor_id].visit_id):
				_retire(_case_props[actor_id].node)
				_case_props.erase(actor_id)
		if not _case_props.has(actor_id) and not bool(wrapper.get_meta("resource_proxy",true)):
			_bind_case_props(actor_id,presentation.visits_by_actor.get(actor_id,[]))
		if _case_props.has(actor_id):
			_update_case_props(actor_id,presentation.sessions_by_visit)
	var upgrades: Dictionary = _upgrade_states()
	for facility_id: String in _facilities:
		(_facilities[facility_id] as Node3D).position = _cell_position(world.facts.facilities[facility_id].cell,0)
		_update_equipment_mark(facility_id,upgrades)
		var player: AnimationPlayer = _animation_player(_facilities[facility_id])
		if player == null:
			continue
		var requested: String = "idle"
		var local_time: float = 0.0
		for session: Dictionary in presentation.sessions_by_facility.get(facility_id,[]):
			if session.kind in ["outpatient","surgery"]:
				var completed: int = int(session.total_ticks)-int(session.remaining_ticks)
				var cumulative: int = 0
				var previous: int = 0
				var names: Array[String] = ["prepare","process","climax","safe_finish"]
				for index: int in 4:
					cumulative += int(content.balance.treatment_presentation.beat_basis_points[index])
					var boundary: int = ceili(float(session.total_ticks)*cumulative/10000.0)
					if completed<boundary:
						requested = names[index]
						local_time = float(completed-previous)/maxi(1,boundary-previous)*2.0
						break
					previous = boundary
			else:
				requested = "work"
				local_time = fmod(float(world.facts.sim_tick)*0.1,2.0)
		if world.facts.facilities[facility_id].get("failed",false):
			requested = "pause"
			local_time = 0.5
		if low_motion:
			requested = "low_motion"
			local_time = 0.5
		var animation_name: StringName = _animation_name(player,requested)
		if not animation_name.is_empty():
			if player.current_animation!=animation_name:
				player.play(animation_name)
			player.seek(local_time,true)
		if _machine_props.has(facility_id):
			_seek_prop(_machine_props[facility_id],"low_motion" if low_motion else ("paused" if requested in ["idle","pause"] else "work"),local_time)
	_update_space_geometry(actor_samples)
	if not follow_actor.is_empty() and _actors.has(follow_actor) and (_actors[follow_actor] as Node3D).visible:
		var target: Vector3 = (_actors[follow_actor] as Node3D).position+Vector3.UP*1.5
		camera.look_at_from_position(target+Vector3(50,50,50),target)
	var viewport_height: float = maxf(1.0,get_viewport().get_visible_rect().size.y)
	for label: Label3D in _labels:
		label.pixel_size = camera.size*18.0/(float(label.font_size)*viewport_height)
		var logical_id: String = str(label.get_parent().get_meta("logical_entity_id",""))
		if logical_id.begins_with("facility:"):
			var facility_id: String = logical_id.trim_prefix("facility:")
			label.visible = facility_id==_selected or bool(world.facts.facilities.get(facility_id,{}).get("failed",false))
	for actor_id: String in _actor_labels:
		(_actor_labels[actor_id] as Label3D).visible = actor_id==_selected or actor_id==follow_actor or bool(_actors[actor_id].get_meta("life_attention",false))
	_update_selection()
	if not _skin_batches.is_empty():
		var body_bounds: AABB = _visible_body_bounds(actor_samples)
		for batch: SkinnedPoseBatch in _skin_batches: batch.publish(body_bounds)

func _sync_entities() -> Dictionary:
	_entity_frustum = camera.get_frustum() if camera!=null and is_inside_tree() else []
	var visible_actors: Dictionary = {}
	for actor_id: String in world.ids("actors"):
		var actor: Dictionary = world.facts.actors[actor_id]
		var projection: Dictionary = _project_location(actor)
		if not projection.visible:
			continue
		var dimensions: Dictionary = _geometry.body(actor)
		var bounds: AABB = AABB(projection.position-Vector3(float(dimensions.width_m)*0.5,0,float(dimensions.depth_m)*0.5),Vector3(float(dimensions.width_m),float(dimensions.height_m),float(dimensions.depth_m)))
		if not _in_view(bounds):
			continue
		# Reuse only inside this synchronous update; paused commands are
		# observed afresh by the next call, without a revision/tick cache.
		projection.dimensions = dimensions
		visible_actors[actor_id] = projection
		var signature: String = str(actor.species_id)+":"+str(actor.get("body_binding_id",""))
		var key: String = "actor:"+actor_id
		if _bindings.has(key) and _bindings[key].signature!=signature:
			_remove_actor(actor_id)
		if not _actors.has(actor_id):
			var started: int = Time.get_ticks_usec()
			var wrapper: Node3D = Node3D.new()
			wrapper.position = projection.position
			add_child(wrapper)
			_actors[actor_id] = wrapper
			var model: Node3D = _body_proxy(dimensions)
			wrapper.add_child(model)
			_actor_models[actor_id] = model
			_actor_labels[actor_id] = _label(wrapper,str(actor.name),Vector3(0,float(dimensions.height_m)+0.35,0))
			var asset: Dictionary = content._assets.get(actor.species_id,{})
			var path: String = "" if asset.is_empty() else "res://"+str(asset.asset_path)
			_bind_entity(key,signature,wrapper,path)
			if work_budget!=null: work_budget.spend(Time.get_ticks_usec()-started)
	for actor_id: String in _actors.keys():
		if not visible_actors.has(actor_id):
			_remove_actor(actor_id)
	var visible_facilities: Dictionary = {}
	for facility_id: String in _floor_facilities:
		var facility: Dictionary = world.facts.facilities[facility_id]
		var footprint: Array = world.facts.adaptations.get(facility_id,{}).get("footprint",facility.footprint)
		var size: Vector3 = Vector3(float(footprint[0])*1.5,3.0,float(footprint[1])*1.5)
		if not _in_view(AABB(_cell_position(facility.cell,0),size)):
			continue
		visible_facilities[facility_id] = true
		var key: String = "facility:"+facility_id
		var signature: String = _facility_signatures[facility_id]
		if _bindings.has(key) and _bindings[key].signature!=signature:
			_remove_facility(facility_id)
		if not _facilities.has(facility_id):
			var started: int = Time.get_ticks_usec()
			var wrapper: Node3D = Node3D.new()
			wrapper.position = _cell_position(facility.cell,0)
			_facilities[facility_id] = wrapper
			add_child(wrapper)
			var proxy: MeshInstance3D = _box(Vector3(float(facility.footprint[0])*1.5,1.0,float(facility.footprint[1])*1.5),Palette.FURNITURE)
			proxy.position = Vector3(float(facility.footprint[0])*0.75,0.5,float(facility.footprint[1])*0.75)
			proxy.name = "ResourceProxy"
			wrapper.add_child(proxy)
			_label(wrapper,str(content.facility_definition(facility.definition_id).get("name",facility.definition_id)),Vector3(1.5,3.0,1.5))
			var asset: Dictionary = content._assets.get(facility.definition_id,{})
			_bind_entity(key,signature,wrapper,"" if asset.is_empty() else "res://"+str(asset.asset_path))
			if work_budget!=null: work_budget.spend(Time.get_ticks_usec()-started)
	for facility_id: String in _facilities.keys():
		if not visible_facilities.has(facility_id):
			_remove_facility(facility_id)
	_entity_frustum = []
	return visible_actors

func _bind_entity(key: String, signature: String, wrapper: Node3D, path: String) -> void:
	_binding_next += 1
	_bindings[key] = {"generation":_binding_next,"signature":signature,"node":wrapper,"path":path,"sample_tick":world.sim_tick,"sample_position":wrapper.position,"previous_position":wrapper.position}
	wrapper.set_meta("logical_entity_id",key)
	wrapper.set_meta("part_role","body" if key.begins_with("actor:") else "facility")
	wrapper.set_meta("binding_generation",_binding_next)
	wrapper.set_meta("resource_proxy",true)
	if not path.is_empty() and ResourceLoader.exists(path):
		_pending_resources.append(resource_ticket(key))

func resource_ticket(key: String) -> Dictionary:
	if not _bindings.has(key):
		return {}
	return {"hospital_session":hospital_session,"hospital_id":world.hospital_id,"world_instance":world.get_instance_id(),"content_fingerprint":content.content_fingerprint,"view_id":get_instance_id(),"view_generation":view_generation,"floor_id":observed_floor,"entity_key":key,"generation":_bindings[key].generation,"path":_bindings[key].path}

func accepts_resource(ticket: Dictionary) -> bool:
	var key: String = str(ticket.get("entity_key",""))
	if world==null or ticket.get("hospital_session")!=hospital_session or ticket.get("hospital_id")!=world.hospital_id or ticket.get("world_instance")!=world.get_instance_id() or ticket.get("content_fingerprint")!=content.content_fingerprint or ticket.get("view_id")!=get_instance_id() or ticket.get("view_generation")!=view_generation or ticket.get("floor_id")!=observed_floor or not _bindings.has(key) or ticket.get("generation")!=_bindings[key].generation or ticket.get("path")!=_bindings[key].path:
		return false
	var id: String = key.substr(key.find(":")+1)
	if key.begins_with("actor:"):
		if not world.facts.actors.has(id):
			return false
		var actor: Dictionary = world.facts.actors[id]
		var current: Dictionary = _project_location(actor)
		var body: Dictionary = _geometry.body(actor)
		var signature: String = str(actor.species_id)+":"+str(actor.get("body_binding_id",""))
		return current.visible and signature==_bindings[key].signature and _in_view(AABB(current.position-Vector3(float(body.width_m)*0.5,0,float(body.depth_m)*0.5),Vector3(float(body.width_m),float(body.height_m),float(body.depth_m))))
	if not world.facts.facilities.has(id):
		return false
	var facility: Dictionary = world.facts.facilities[id]
	var signature: String = str(facility.definition_id)+":"+JSON.stringify(facility.footprint)+":"+str(facility.get("rotation",0))
	return int(facility.floor_id)==observed_floor and signature==_bindings[key].signature and _in_view(AABB(_cell_position(facility.cell,0),Vector3(float(facility.footprint[0])*1.5,3,float(facility.footprint[1])*1.5)))

func _complete_resources(visits_by_actor: Variant = null) -> void:
	var started: int = Time.get_ticks_usec()
	var count: int = 0
	var budget: int = int(content.balance.spatial_view.view_build_budget_ms_per_frame)*1000
	if work_budget!=null: budget = work_budget.remaining_usec()
	var limit: int = int(content.balance.spatial_view.view_chunk_starts_per_frame)
	_publishing_resources = true
	_publishing_visits = {}
	if visits_by_actor is Dictionary:
		_publishing_visits = visits_by_actor
	else:
		for visit: Dictionary in world.facts.visits.values():
			if not _publishing_visits.has(visit.actor_id): _publishing_visits[visit.actor_id] = []
			_publishing_visits[visit.actor_id].append(visit)
	while not _pending_resources.is_empty() and count<limit and Time.get_ticks_usec()-started<budget:
		var ticket: Dictionary = _pending_resources.pop_front()
		if not accepts_resource(ticket):
			continue
		var model: Node3D = _resources.acquire(ticket.path)
		if model!=null:
			publish_resource(ticket,model)
		count += 1
	_publishing_resources = false
	_publishing_visits = {}
	if _skin_bindings_dirty:
		_bind_skin_batches()
		_skin_bindings_dirty = false
	if work_budget!=null: work_budget.spend(Time.get_ticks_usec()-started)

func publish_resource(ticket: Dictionary, model: Node3D) -> bool:
	if not accepts_resource(ticket):
		_resources.release_tree(model)
		model.queue_free()
		return false
	var key: String = ticket.entity_key
	var id: String = key.substr(key.find(":")+1)
	var wrapper: Node3D = _bindings[key].node
	if key.begins_with("actor:"):
		if world.facts.staff.has(id) or _skin_actor_ids.has(id):
			_clear_batches()
			_skin_bindings_dirty = true
		_retire(_actor_models[id])
		wrapper.add_child(model)
		var actor: Dictionary = world.facts.actors[id]
		var asset: Dictionary = content._assets.get(actor.species_id,{})
		if not asset.is_empty():
			var bounds: Dictionary = asset.rest_mesh_bounds_engine_m
			var authored_height: float = float(bounds.maximum_m[1])-float(bounds.minimum_m[1])
			model.scale.y = float(_geometry.body(actor).height_m)/authored_height
		_actor_models[id] = model
		(_actor_labels[id] as Label3D).text = str(world.facts.actors[id].name)
		var visits: Array = _publishing_visits.get(id,[]) if _publishing_resources else world.facts.visits.values().filter(func(visit: Dictionary) -> bool: return visit.actor_id==id)
		_bind_case_props(id,visits)
	else:
		var proxy: Node = wrapper.get_node_or_null("ResourceProxy")
		if proxy!=null:
			_retire(proxy)
		wrapper.add_child(model)
		# A proxy wrapper may already have cached the absence of a player.
		if wrapper.has_meta("_hospital_animation_player"): wrapper.remove_meta("_hospital_animation_player")
		_orient_facility_part(model,world.facts.facilities[id])
		for child: Node in wrapper.get_children():
			if child is Label3D:
				child.text = str(content.facility_definition(world.facts.facilities[id].definition_id).get("name",world.facts.facilities[id].definition_id))
		if world.facts.facilities[id].definition_id=="core:M37":
			var props: Node3D = _load_scene("res://assets/gags/device_m37_filter.glb")
			if props!=null:
				props.position = Vector3(1.5,1.3,1.5)
				_orient_facility_part(props,world.facts.facilities[id])
				wrapper.add_child(props)
				_machine_props[id] = props
	wrapper.set_meta("resource_proxy",false)
	if _skin_bindings_dirty and not _publishing_resources:
		_bind_skin_batches()
		_skin_bindings_dirty = false
	return true

func _orient_facility_part(node: Node3D, facility: Dictionary) -> void:
	var turns: int = posmod(int(facility.get("rotation",0)),4)
	var definition: Dictionary = content.facility_definition(facility.definition_id)
	var size: Array = definition.get("footprint",facility.footprint)
	var offset: Vector3 = Vector3.ZERO
	match turns:
		1: offset.x = float(size[1])*1.5
		2: offset = Vector3(float(size[0])*1.5,0,float(size[1])*1.5)
		3: offset.z = float(size[0])*1.5
	var basis: Basis = Basis(Vector3.UP,-float(turns)*PI*0.5)
	node.position = offset+basis*node.position
	node.rotation.y = -float(turns)*PI*0.5

func _bind_case_props(actor_id: String, visits: Array) -> void:
	var model: Node3D = _actor_models[actor_id]
	for visit: Dictionary in visits:
		var filename: String = {"core:B_S49_D37_M37":"case_d37_tissue.glb","core:B_S49_D23_M23":"case_d23_dream.glb"}.get(visit.binding_id,"")
		if filename.is_empty():
			continue
		var skeleton: Skeleton3D = _skeleton(model)
		var slot: String = "hand_l" if visit.binding_id=="core:B_S49_D37_M37" else "head"
		if skeleton==null or _bone_index(skeleton,slot)<0:
			continue
		var props: Node3D = _load_scene("res://assets/gags/"+filename)
		if props!=null:
			_actors[actor_id].add_child(props)
			_case_props[actor_id] = {"node":props,"visit_id":visit.id,"slot":slot}

func _remove_actor(id: String) -> void:
	var started: int = Time.get_ticks_usec()
	if _skin_actor_ids.has(id):
		_clear_batches()
		# Coalesce removals with resource publications in _complete_resources.
		_skin_bindings_dirty = true
	_retire(_actors[id])
	_actors.erase(id)
	_actor_models.erase(id)
	_actor_labels.erase(id)
	_case_props.erase(id)
	_bindings.erase("actor:"+id)
	if _selected==id:
		_selected = ""
	if follow_actor==id:
		follow_actor = ""
	if work_budget!=null: work_budget.spend(Time.get_ticks_usec()-started)

func _remove_facility(id: String) -> void:
	var started: int = Time.get_ticks_usec()
	_equipment_marks.erase(id)
	_retire(_facilities[id])
	_facilities.erase(id)
	_extension_nodes.erase(id)
	_machine_props.erase(id)
	_bindings.erase("facility:"+id)
	if work_budget!=null: work_budget.spend(Time.get_ticks_usec()-started)

func _clear_batches() -> void:
	for batch: SkinnedPoseBatch in _skin_batches:
		batch.clear_sources()
		_retire(batch)
	_skin_batches.clear()
	_skin_actor_ids.clear()

func _retire(node: Node) -> void:
	_resources.release_tree(node)
	if node.get_parent()!=null:
		node.get_parent().remove_child(node)
	_retiring.append(weakref(node))
	node.queue_free()

func resource_usage() -> Dictionary:
	var result: Dictionary = _resources.usage()
	result.pending_bindings = _pending_resources.size()
	result.active_bindings = _bindings.size()
	result.retiring_nodes = _retiring.size()
	if work_budget!=null: result.view_work_budget = work_budget.observation()
	return result

func _body_proxy(dimensions: Dictionary) -> Node3D:
	var model: Node3D = Node3D.new()
	var size: Vector3 = Vector3(float(dimensions.width_m),float(dimensions.height_m),float(dimensions.depth_m))
	var box: MeshInstance3D = _box(size,Palette.ACTION)
	box.position.y = size.y*0.5
	model.add_child(box)
	return model

func _in_view(bounds: AABB) -> bool:
	if camera==null or not is_inside_tree():
		return true
	var center: Vector3 = bounds.get_center()
	var half: Vector3 = bounds.size*0.5
	for plane: Plane in (_entity_frustum if not _entity_frustum.is_empty() else camera.get_frustum()):
		if plane.distance_to(center)>absf(plane.normal.x)*half.x+absf(plane.normal.y)*half.y+absf(plane.normal.z)*half.z:
			return false
	return true

func _visible_body_bounds(actor_samples: Dictionary = {}) -> AABB:
	var combined: AABB = AABB()
	var first: bool = true
	for actor_id: String in _actors:
		var wrapper: Node3D = _actors[actor_id]
		if not wrapper.visible:
			continue
		var actor: Dictionary = world.facts.actors[actor_id]
		var dimensions: Dictionary = actor_samples[actor_id].dimensions if actor_samples.has(actor_id) else content.actor_body(actor)
		var bounds: AABB = AABB(wrapper.position-Vector3(float(dimensions.width_m)*0.5,0,float(dimensions.depth_m)*0.5),Vector3(float(dimensions.width_m),float(dimensions.height_m),float(dimensions.depth_m)))
		combined = bounds if first else combined.merge(bounds)
		first = false
	return combined.grow(0.05)

func _project_location(actor: Dictionary) -> Dictionary:
	var k: int = _geometry.clearance(actor)
	if actor.location.kind=="floor":
		var position: Vector3 = _cell_position(actor.location.cell,float(k)*0.75)
		position.y = float(actor.location.get("height_m",0))
		return {"visible":int(actor.location.floor_id)==observed_floor,"position":position}
	if actor.location.kind=="transit" and world.facts.connectors.has(actor.location.connector_id):
		var connector: Dictionary = world.facts.connectors[actor.location.connector_id]
		var definition: Dictionary = content.definition("vertical_connectors",connector.definition_id)
		if definition.kind=="lift":
			var floor_id: int = int(connector.floor_id)
			var floor_position: float = float(floor_id)
			if connector.phase=="riding":
				var travel: float = absf(float(connector.to)-float(connector.from))*float(definition.travel_seconds_per_floor)/WorldState.TICK_SECONDS
				var progress: float = 1.0-float(connector.remaining_ticks)/maxf(1.0,travel)
				floor_position = lerpf(float(connector.from),float(connector.to),progress)
			var position: Vector3
			if actor.location.has("crossing_cell"):
				position = _cell_position(actor.location.crossing_cell,float(k)*HospitalSpace.CELL_METERS*0.5)
			else:
				var inward: Vector2 = Vector2.UP.rotated(float(connector.get("rotation",0))*PI*0.5).round()
				var side := Vector2(-inward.y,inward.x)
				var count: int = int(definition.max_passengers)
				var ordinal: int = connector.riders.find(actor.id)
				var columns: int = mini(3,count)
				var rows: int = ceili(float(count)/columns)
				var slot := Vector2((float(ordinal%columns)+0.5)*float(definition.cabin_size[0])/columns,
					(float(floori(float(ordinal)/columns))+0.5)*float(definition.cabin_size[1])/rows)
				var cell: Vector2 = LiftLandingQueue.door_origin(connector,int(definition.max_clearance_cells))+side*slot.x+inward*slot.y
				position = _cell_position([cell.x,cell.y],0)
			position.y = (floor_position-float(observed_floor))*float(content.balance.floors.height_m)
			return {"visible":floor_id==observed_floor or connector.phase=="riding" and int(connector.to)==observed_floor,"position":position}
		var progress: float = 0.0
		if connector.phase in ["riding","alighting"]:
			progress = 1.0 if connector.phase=="alighting" else 1.0-float(connector.remaining_ticks)/maxf(1.0,abs(int(connector.to)-int(connector.from))*float(definition.travel_seconds_per_floor)*10)
		var floor_position: float = lerpf(float(connector.from),float(connector.to),progress)
		var position: Vector3 = _cell_position(connector.anchor,float(k)*0.75)
		var entry: Vector3 = position
		var inside: Vector3 = _cell_position(connector.cell,0)+Vector3(0.75+float(definition.clear_width_m)*0.5,0,float(connector.footprint[1])*0.75)
		if connector.phase=="boarding":
			var boarding: float = 1.0-float(connector.remaining_ticks)/maxf(1.0,float(definition.boarding_seconds)*10)
			position = entry.lerp(inside,boarding)
		elif connector.phase=="alighting":
			var alighting: float = 1.0-float(connector.remaining_ticks)/maxf(1.0,float(definition.alighting_seconds)*10)
			position = inside.lerp(entry,alighting)
		else:
			position = inside
		position.y = (floor_position-float(observed_floor))*float(content.balance.floors.height_m)
		return {"visible":observed_floor in [int(connector.from),int(connector.to)],"position":position}
	return {"visible":false,"position":Vector3.ZERO}

func pick(screen: Vector2) -> String:
	if camera==null:
		return ""
	var origin: Vector3 = camera.project_ray_origin(screen)
	var direction: Vector3 = camera.project_ray_normal(screen)
	var nearest: float = INF
	var selected: String = ""
	for actor_id: String in _actors:
		var wrapper: Node3D = _actors[actor_id]
		if not wrapper.visible:
			continue
		var hit: Variant = _actor_pick_bounds(actor_id).intersects_ray(origin,direction)
		if hit is Vector3:
			var distance: float = origin.distance_to(hit)
			if distance < nearest:
				nearest = distance
				selected = actor_id
	_selected = selected
	return selected

func _actor_pick_bounds(id: String) -> AABB:
	var actor: Dictionary = world.facts.actors[id]
	var body: Dictionary = content.actor_body(actor)
	var position: Vector3 = _project_location(actor).position
	var box: AABB = AABB(position-Vector3(float(body.width_m)*0.5,0,float(body.depth_m)*0.5),Vector3(float(body.width_m),float(body.height_m),float(body.depth_m)))
	if actor.location.kind=="floor":
		var rect: Rect2 = _geometry.body_rectangle(actor)
		var lying: bool = actor.get("posture","standing")=="lying"
		var height: float = _reclined_thickness(actor) if lying else float(body.height_m)
		box = AABB(Vector3((rect.position.x-32)*1.5,position.y-(height*0.5 if lying else 0.0),(rect.position.y-64)*1.5),Vector3(rect.size.x*1.5,height,rect.size.y*1.5))
	return box

func pick_entity(screen: Vector2) -> Dictionary:
	if camera==null:
		return {}
	var actor_id: String = pick(screen)
	if not actor_id.is_empty():
		return {"kind":"actor","id":actor_id}
	var origin: Vector3 = camera.project_ray_origin(screen)
	var direction: Vector3 = camera.project_ray_normal(screen)
	var nearest: float = INF
	var selected: Dictionary = {}
	for id: String in _facilities:
		var facility: Dictionary = _geometry.facility_layout(world,id)
		var bounds: AABB = AABB(_cell_position(facility.cell,0),Vector3(float(facility.footprint[0])*1.5,3,float(facility.footprint[1])*1.5))
		var hit: Variant = bounds.intersects_ray(origin,direction)
		if hit is Vector3 and origin.distance_to(hit)<nearest:
			nearest = origin.distance_to(hit)
			selected = {"kind":"facility","id":id}
	if selected.is_empty():
		var cell: Array = cell_at_screen(screen)
		if not cell.is_empty():
			for room: Dictionary in world.facts.rooms.values():
				if int(room.floor_id)==observed_floor and BuildGeometry.contains(room,cell):
					selected = {"kind":"room","id":room.id}
					break
	_selected = str(selected.get("id",""))
	return selected

func cell_at_screen(screen: Vector2) -> Array:
	if camera==null:
		return []
	var hit: Variant = Plane(Vector3.UP,0).intersects_ray(camera.project_ray_origin(screen),camera.project_ray_normal(screen))
	if not hit is Vector3:
		return []
	return [floori(hit.x/1.5)+32,floori(hit.z/1.5)+64]

func pan_camera(pixels: Vector2) -> void:
	if camera==null:
		return
	follow_actor = ""
	var scale: float = camera.size/maxf(1,get_viewport().get_visible_rect().size.y)
	var offset: Vector3 = -camera.basis.x*pixels.x*scale+camera.basis.y*pixels.y*scale
	offset.y = 0
	camera.position += offset
	_camera_target += offset

func focus_cell(cell: Array) -> void:
	if camera==null or cell.size()!=2:
		return
	follow_actor = ""
	var target: Vector3 = Vector3((float(cell[0])+0.5-32.0)*1.5,0,(float(cell[1])+0.5-64.0)*1.5)
	camera.position += target-_camera_target
	_camera_target = target

func zoom_camera(factor: float) -> void:
	if camera!=null and factor>0 and is_finite(factor):
		camera.size = clampf(camera.size*factor,float(content.balance.camera_view.minimum_size_m),maxf(float(content.balance.camera_view.original_max_size_m),_overview_size()))

func overview() -> void:
	if camera==null:
		return
	var bounds: AABB = _floor_bounds()
	if bounds.size==Vector3.ZERO:
		return
	follow_actor = ""
	_camera_target = bounds.get_center()
	camera.look_at_from_position(_camera_target+Vector3(50,50,50),_camera_target)
	camera.size = _overview_size()

func _floor_bounds() -> AABB:
	var bounds: AABB = AABB()
	var first: bool = true
	for plot: Array in HospitalSpace.floor_plots(world,observed_floor):
		var tile: AABB = AABB(_cell_position([int(plot[0])*32,int(plot[1])*32],0),Vector3(48,0,48))
		bounds = tile if first else bounds.merge(tile)
		first = false
	for actor: Dictionary in world.facts.actors.values():
		var projected: Dictionary = _project_location(actor)
		if not projected.visible:
			continue
		var body: Dictionary = content.actor_body(actor)
		var box: AABB = AABB(projected.position-Vector3(float(body.width_m)*0.5,0,float(body.depth_m)*0.5),Vector3(float(body.width_m),float(body.height_m),float(body.depth_m)))
		bounds = box if first else bounds.merge(box)
		first = false
	return bounds

func _overview_size() -> float:
	var bounds: AABB = _floor_bounds()
	if bounds.size==Vector3.ZERO:
		return float(content.balance.camera_view.default_size_m)
	var width: float = 0
	var height: float = 0
	var low: Vector2 = Vector2(INF,INF)
	var high: Vector2 = Vector2(-INF,-INF)
	for index: int in 8:
		var corner: Vector3 = bounds.get_endpoint(index)
		var point: Vector2 = Vector2(camera.basis.x.dot(corner),camera.basis.y.dot(corner))
		low = low.min(point)
		high = high.max(point)
	width = high.x-low.x
	height = high.y-low.y
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	var aspect: float = maxf(0.01,viewport_size.x/maxf(1,viewport_size.y))
	return maxf(float(content.balance.camera_view.minimum_size_m),float(content.balance.camera_view.overview_padding_bp)/10000.0*maxf(width/aspect,height))

func _update_selection() -> void:
	var target: Node3D = _actors.get(_selected,_facilities.get(_selected))
	_selection_outline.visible = target!=null
	if target==null:
		return
	while _selection_outline.get_child_count()<4:
		_selection_outline.add_child(_box(Vector3.ONE,Palette.ACTION))
	var size: Vector2 = Vector2.ONE*1.5
	var center: Vector3 = target.position
	if _actors.has(_selected):
		var body: Dictionary = content.actor_body(world.facts.actors[_selected])
		size = Vector2(float(body.width_m),float(body.depth_m))
	else:
		var facility: Dictionary = _geometry.facility_layout(world,_selected)
		size = Vector2(float(facility.footprint[0])*1.5,float(facility.footprint[1])*1.5)
		center += Vector3(size.x*0.5,0,size.y*0.5)
	_selection_outline.position = center+Vector3.UP*0.04
	for index: int in 2:
		var side: float = -1.0 if index==0 else 1.0
		var horizontal: MeshInstance3D = _selection_outline.get_child(index*2)
		(horizontal.mesh as BoxMesh).size = Vector3(size.x+0.12,0.03,0.06)
		horizontal.position.z = side*(size.y*0.5+0.03)
		var vertical: MeshInstance3D = _selection_outline.get_child(index*2+1)
		(vertical.mesh as BoxMesh).size = Vector3(0.06,0.03,size.y+0.12)
		vertical.position.x = side*(size.x*0.5+0.03)

func _presentation_index() -> Dictionary:
	var basis: Array = [world,world.revision,world.geometry_revision,world.safety_revision]
	if basis==_presentation_basis: return _presentation
	_presentation_basis = basis
	var result: Dictionary = {"moving":{},"paused":{},"working":{},"visits_by_actor":{},"sessions_by_facility":{},"sessions_by_visit":{},"upgrades":{}}
	for actor_id: String in world.facts.moves:
		result.moving[actor_id] = true
		for member: String in world.facts.moves[actor_id].get("members",[]):
			result.moving[member] = true
	for id: String in world.active_visit_ids(false):
		var visit: Dictionary = world.facts.visits[id]
		if not result.visits_by_actor.has(visit.actor_id):
			result.visits_by_actor[visit.actor_id] = []
		result.visits_by_actor[visit.actor_id].append(visit)
	for session: Dictionary in world.facts.sessions.values():
		if not result.sessions_by_facility.has(session.facility_id):
			result.sessions_by_facility[session.facility_id] = []
		result.sessions_by_facility[session.facility_id].append(session)
		if not result.sessions_by_visit.has(session.visit_id):
			result.sessions_by_visit[session.visit_id] = []
		result.sessions_by_visit[session.visit_id].append(session)
		for staff_id: String in session.staff_ids:
			result.working[staff_id] = true
		if session.kind!="wake" and world.facts.facilities.get(session.facility_id,{}).get("failed",false):
			var patient_id: String = str(world.facts.visits.get(session.visit_id,{}).get("actor_id",""))
			result.paused[patient_id] = true
			for staff_id: String in session.staff_ids:
				result.paused[staff_id] = true
	for patch: Dictionary in world.facts.get("environment",{}).get("dirt",{}).values():
		if patch.get("phase","")=="working":
			result.working[patch.get("worker_id","")] = true
	for id: String in world.active_operation_ids("environment","orders",["completed","cancelled"]):
		var order: Dictionary = world.facts.environment.orders[id]
		for unit: Dictionary in order.units:
			if unit.phase=="working":
				result.working[unit.get("worker_id","")] = true
	for collection: String in ["jobs","upgrades"]:
		for id: String in world.active_operation_ids("maintenance",collection,["completed","cancelled"]):
			var job: Dictionary = world.facts.maintenance[collection][id]
			if collection=="upgrades": result.upgrades[job.facility_id] = "升级施工中" if job.phase=="working" else ("升级暂停" if job.paused else "等待升级施工")
			if job.phase=="working":
				result.working[job.get("worker_id","")] = true
	_presentation = result
	return result

func _pose(actor_id: String, presentation: Dictionary = {}) -> Dictionary:
	if low_motion:
		return {"name":"low_motion","time":0.5}
	if presentation.is_empty():
		presentation = _presentation_index()
	if presentation.moving.has(actor_id):
		return {"name":"walk","time":fmod(float(world.facts.sim_tick)*0.1,1.0)}
	if presentation.paused.has(actor_id):
		return {"name":"pause","time":0.5}
	if world.facts.staff.has(actor_id):
		var phase: String = str(world.facts.staff[actor_id].get("life_task",{}).get("phase","idle"))
		if phase in ["sleep","rest","recreation"]:
			return {"name":phase,"time":0.5 if phase!="recreation" else fmod(float(world.sim_tick)*0.1,1.0)}
	if world.facts.actors[actor_id].get("posture","standing") == "seated":
		return {"name":"sit","time":0.5}
	for visit: Dictionary in presentation.visits_by_actor.get(actor_id,[]):
		if visit.final_result == "cured":
			return {"name":"recover","time":fmod(float(world.facts.sim_tick)*0.1,1.0)}
		if visit.phase in ["outpatient","surgery"]:
			return {"name":"work","time":fmod(float(world.facts.sim_tick)*0.1,1.0)}
		if visit.phase in ["wake","transfer","recovery"]:
			return {"name":"pause","time":0.5}
		return {"name":"symptom","time":fmod(float(world.facts.sim_tick)*0.1,1.0)}
	if presentation.working.has(actor_id):
		return {"name":"work","time":fmod(float(world.sim_tick)*0.1,1.0)}
	return {"name":"idle","time":fmod(float(world.facts.sim_tick)*0.1,1.0)}

func _sync_environment_marks() -> void:
	var facts: Dictionary = world.facts.get("environment",{})
	var sources: Array = _environment_mark_sources(facts)
	var inputs: Array = [world,observed_floor,sources]
	if not _same_visual_sources("environment",inputs):
		_build_environment_marks(sources)
	if not _heatmap_stamp.is_empty() and _environment_heatmap!=null and is_instance_valid(_environment_heatmap) and _heatmap_stamp!=_environment_read_stamp():
		_environment_heatmap.visible = false
		# Invalidated colors remain hidden until an explicit new publication.
		# They cannot become current again merely because the old inputs return.
		_heatmap_stamp = ""

func _environment_mark_sources(facts: Dictionary) -> Array:
	var dirt: Array = []
	var surfaces: Array = []
	var units: Array = []
	for patch: Dictionary in facts.get("dirt",{}).values():
		if int(patch.floor_id)==observed_floor:
			dirt.append([patch.id,patch.cell,patch.source_kind,patch.bin_id,patch.phase])
	for surface: Dictionary in facts.get("surfaces",{}).values():
		if int(surface.floor_id)==observed_floor:
			surfaces.append([surface.cell,surface.surface,surface.edge,surface.material_id])
	for order: Dictionary in facts.get("orders",{}).values():
		if int(order.floor_id)!=observed_floor:
			continue
		for unit: Dictionary in order.units:
			if unit.phase not in ["completed","cancelled"]:
				units.append([unit.cell,order.surface,unit.edge,unit.phase,unit.started,order.paused])
	return [dirt,surfaces,units]

func _build_environment_marks(sources: Array) -> void:
	var dirt: Array = sources[0]
	var surfaces: Array = sources[1]
	var units: Array = sources[2]
	var signature: String = JSON.stringify([observed_floor,dirt,surfaces,units],"",true,true)
	if signature!=_environment_marks_signature:
		var started: int = Time.get_ticks_usec()
		_environment_marks_signature = signature
		for child: Node in _environment_marks.get_children():
			_retire(child)
		for surface: Array in surfaces:
			var mark: MeshInstance3D = _surface_mark(surface[0],str(surface[1]),str(surface[2]),_finish_color(str(surface[3])))
			mark.set_meta("completed_material_id",surface[3])
			_environment_marks.add_child(mark)
		for patch: Array in dirt:
			var mark: Node3D = Node3D.new()
			mark.position = _cell_position(patch[1],0.75)+Vector3.UP*(0.9 if not str(patch[3]).is_empty() else 0.07)
			mark.set_meta("dirt_id",patch[0])
			var color: Color = Palette.ACTION if str(patch[4])=="working" else Palette.OAK
			var scrap: MeshInstance3D = _box(Vector3(0.65,0.025,0.43),color if patch[2]!="core:CL03" else Palette.FURNITURE)
			scrap.rotation.y = 0.28
			mark.add_child(scrap)
			var fold: MeshInstance3D = _box(Vector3(0.22,0.11,0.18),Palette.SURFACE)
			fold.position = Vector3(0.19,0.04,-0.08)
			mark.add_child(fold)
			_environment_marks.add_child(mark)
			if str(patch[4])=="working":
				_label(mark,"清扫中",Vector3(0,0.65,0))
		for unit: Array in units:
			var working: bool = str(unit[3])=="working" and not bool(unit[5])
			var mark: MeshInstance3D = _surface_mark(unit[0],str(unit[1]),str(unit[2]),Palette.ACTION if working else Palette.STRUCTURE)
			mark.scale *= 0.82
			mark.set_meta("construction_state","working" if working else "waiting")
			_environment_marks.add_child(mark)
			_label(mark,"施工中" if working else ("施工暂停" if unit[5] else "待施工"),Vector3(0,0.8,0))
		if work_budget!=null: work_budget.spend(Time.get_ticks_usec()-started)

func _surface_mark(cell: Array, surface: String, edge: String, color: Color) -> MeshInstance3D:
	var mark: MeshInstance3D
	var origin: Vector3 = _cell_position(cell,0)
	if surface=="wall":
		mark = _box(Vector3(1.48,0.61,0.035) if edge in ["north","south"] else Vector3(0.035,0.61,1.48),color)
		mark.position = origin+Vector3(0.75 if edge in ["north","south"] else (0.02 if edge=="west" else 1.48),0.36,0.75 if edge in ["west","east"] else (0.02 if edge=="north" else 1.48))
	else:
		mark = _box(Vector3(1.48,0.025,1.48),color)
		mark.position = origin+Vector3(0.75,0.065,0.75)
	return mark

func _finish_color(material_id: String) -> Color:
	return {"core:MAT01":Palette.SURFACE.lerp(Palette.OAK,0.24),"core:MAT02":Palette.FLOOR.lerp(Palette.FURNITURE,0.35),
		"core:MAT03":Color("aabdad"),"core:MAT04":Palette.WARD_FLOOR,"core:MAT05":Palette.SURFACE,
		"core:MAT06":Color("b4c9b7"),"core:MAT07":Palette.STRUCTURE,"core:MAT08":Palette.FURNITURE}.get(material_id,Palette.WALL)

func show_environment_heatmap(heatmap: Array) -> void:
	var started: int = Time.get_ticks_usec()
	if _environment_heatmap!=null and is_instance_valid(_environment_heatmap):
		_retire(_environment_heatmap)
	_environment_heatmap = null
	_heatmap_subjects.clear()
	if world==null or heatmap.is_empty():
		_heatmap_stamp = ""
		if work_budget!=null: work_budget.spend(Time.get_ticks_usec()-started)
		return
	var samples: Array = []
	for raw: Variant in heatmap:
		if not raw is Dictionary or not raw.get("environment") is Dictionary:
			continue
		if raw.get("cell") is Array and raw.cell.size()==2 and int(raw.get("floor_id",observed_floor))==observed_floor and raw.environment.get("status","")=="current":
			samples.append(raw)
	if samples.is_empty():
		_heatmap_stamp = ""
		if work_budget!=null: work_budget.spend(Time.get_ticks_usec()-started)
		return
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = Vector3(1.42,0.015,1.42)
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(1,1,1,0.65)
	mesh.material = material
	var instances: MultiMesh = MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_colors = true
	instances.mesh = mesh
	instances.instance_count = samples.size()
	for index: int in samples.size():
		var sample: Dictionary = samples[index]
		var observation: Dictionary = sample.get("environment",{})
		var value: float = clampf(float(observation.get("value",0))/100.0,0,1)
		var color: Color = Palette.OAK.lerp(Palette.SURFACE,value/0.6) if value<0.6 else Palette.SURFACE.lerp(Palette.SUCCESS,(value-0.6)/0.4)
		instances.set_instance_transform(index,Transform3D(Basis.IDENTITY,_cell_position(sample.cell,0.75)+Vector3.UP*0.11))
		instances.set_instance_color(index,color)
		var subject: String = str(observation.get("subject_id",""))
		if not subject.is_empty() and not subject in _heatmap_subjects:
			_heatmap_subjects.append(subject)
	_environment_heatmap = MultiMeshInstance3D.new()
	_environment_heatmap.multimesh = instances
	_environment_heatmap.set_meta("observed_floor",observed_floor)
	add_child(_environment_heatmap)
	_heatmap_stamp = _environment_read_stamp()
	if work_budget!=null: work_budget.spend(Time.get_ticks_usec()-started)

func _environment_read_stamp() -> String:
	var upgrades: Dictionary = world.facts.get("maintenance",{}).get("upgrades",{})
	var active: Array = []
	for session: Dictionary in world.facts.sessions.values():
		active.append([session.facility_id,session.kind])
	for item: Dictionary in upgrades.values():
		active.append([item.facility_id,item.phase])
	var bodies: Array = []
	if not _heatmap_subjects.is_empty():
		for actor: Dictionary in world.facts.actors.values():
			bodies.append([actor.id,actor.location,actor.get("posture","standing"),actor.get("body_binding_id","")])
	var facilities: Array = []
	for facility: Dictionary in world.facts.facilities.values():
		if int(facility.floor_id)==observed_floor:
			facilities.append([facility.id,facility.cell,facility.get("rotation",0),facility.get("failed",false)])
	var inputs: Array = [world,observed_floor,_geometry_signature,_environment_marks_signature,_heatmap_subjects,active,bodies,facilities,world.facts.research]
	if _same_visual_sources("heatmap",inputs): return _current_heatmap_stamp
	_current_heatmap_stamp = JSON.stringify([_geometry_signature,_environment_marks_signature,active,bodies,facilities,world.facts.research],"",true,true)
	return _current_heatmap_stamp

func _same_visual_sources(name: String, inputs: Array) -> bool:
	# Exact values and collection order remain observable even for direct writes
	# without touch(). Only projection/allocation/serialization is reused.
	if _visual_sources.has(name) and _visual_sources[name]==inputs: return true
	_visual_sources[name] = inputs.duplicate(true)
	return false

func _upgrade_states() -> Dictionary:
	return _presentation_index().upgrades

func _update_equipment_mark(facility_id: String, upgrade_states: Variant = null) -> void:
	var item: Dictionary = world.facts.facilities[facility_id]
	if not item.definition_id in content.balance.equipment.maintained_definition_ids:
		return
	var wrapper: Node3D = _facilities[facility_id]
	var grade: int = int(item.get("upgrade_level",item.get("grade",0)))
	if _upgradable_content!=content.content_fingerprint:
		_upgradable_definitions = {}
		for profile: Dictionary in content.catalog.get("medical_equipment_profiles",[]): _upgradable_definitions[profile.definition_id] = true
		_upgradable_content = content.content_fingerprint
	var upgradable: bool = _upgradable_definitions.has(item.definition_id)
	var state: String = "可用"
	var accent: Color = Palette.SUCCESS
	if item.get("upgrading_block",false):
		state = "已付材料，等待升级"
		accent = Palette.ACTION
		var states: Dictionary = upgrade_states if upgrade_states is Dictionary else _upgrade_states()
		state = states.get(facility_id,state)
	if item.get("maintenance_block",false):
		state = "维护暂停"
		accent = Palette.ACTION
	var job: Dictionary = world.facts.get("maintenance",{}).get("jobs",{}).get(str(item.get("maintenance_order_id","")),{})
	if not job.is_empty() and job.phase=="working":
		state = "维修中" if job.kind=="repair" else "保养中"
		accent = Palette.ACTION
	elif item.get("failed",false):
		state = "设备故障，等待维修"
		accent = Palette.OAK
	elif item.get("pending_failure",false):
		state = "安全完成当前服务后停机"
		accent = Palette.OAK
	elif float(item.get("condition",100))<=float(content.balance.equipment.stop_new_service_threshold):
		state = "状态过低，暂停新预约"
		accent = Palette.OAK
	var title: String = str(content.facility_definition(item.definition_id).get("name",item.definition_id))
	var tier: String = str(["基础型","精修型","奇想型"][clampi(grade,0,2)]) if upgradable else ""
	for child: Node in wrapper.get_children():
		if child is Label3D:
			child.text = title+(" · "+tier if not tier.is_empty() else "")+"\n"+state+" · 状态%d" % roundi(float(item.get("condition",100)))
	wrapper.set_meta("completed_upgrade_level",grade)
	wrapper.set_meta("equipment_status",state)
	var signature: String = str(grade)+":"+accent.to_html()
	if not _equipment_marks.has(facility_id) or _equipment_marks[facility_id].signature!=signature:
		if _equipment_marks.has(facility_id):
			_retire(_equipment_marks[facility_id].node)
		var marks: Node3D = Node3D.new()
		var w: float = float(item.footprint[0])*HospitalSpace.CELL_METERS
		var d: float = float(item.footprint[1])*HospitalSpace.CELL_METERS
		var rail: MeshInstance3D = _box(Vector3(maxf(0.25,w-0.35),0.055,0.12),Palette.STRUCTURE)
		rail.position = Vector3(w*0.5,0.22,d*0.5)
		marks.add_child(rail)
		var condition: MeshInstance3D = _box(Vector3(maxf(0.25,w-0.35),0.07,0.13),accent)
		condition.position = rail.position+Vector3.UP*0.015
		marks.add_child(condition)
		if upgradable and grade>=1:
			for z: float in [0.14,d-0.14]:
				var trim: MeshInstance3D = _box(Vector3(maxf(0.2,w-0.28),0.09,0.09),Palette.SURFACE)
				trim.position = Vector3(w*0.5,1.12,z)
				marks.add_child(trim)
			for x: float in [0.14,w-0.14]:
				var trim: MeshInstance3D = _box(Vector3(0.09,0.09,maxf(0.2,d-0.28)),Palette.SURFACE)
				trim.position = Vector3(x,1.12,d*0.5)
				marks.add_child(trim)
		if upgradable and grade>=2:
			for side: float in [-1.0,1.0]:
				var calibration: MeshInstance3D = _box(Vector3(0.13,0.42,0.13),Palette.FURNITURE)
				calibration.position = Vector3(w*0.5+side*minf(0.5,w*0.2),1.42,d*0.5)
				marks.add_child(calibration)
		wrapper.add_child(marks)
		_equipment_marks[facility_id] = {"node":marks,"condition":condition,"signature":signature}
	var meter: MeshInstance3D = _equipment_marks[facility_id].condition
	meter.scale.x = maxf(0.01,clampf(float(item.get("condition",100))/100.0,0,1))

func _staff_status(actor_id: String) -> Dictionary:
	var staff: Dictionary = world.facts.staff[actor_id]
	var task: Dictionary = staff.get("life_task",{})
	var phase: String = str(task.get("phase","idle"))
	var status: String = str({"sleep":"睡眠中","rest":"休息中","recreation":"放松中","wait_bed":"等可用睡眠床",
		"wait_safe":"等安全交接后休息","travel":"前往休息点","exiting":"前往院外休整","offsite":"院外休整",
		"returning":"返回岗位","release":"离开休息设施"}.get(phase,"当班" if staff.get("on_shift",false) else "休班"))
	var attention: bool = phase not in ["idle","offsite"]
	var need: String = ""
	if int(staff.get("sleep_remaining_ticks",0))>0 or int(staff.get("awake_ticks",0))>=ceili(float(content.balance.staff_sleep.awake_limit_seconds)/WorldState.TICK_SECONDS):
		need = "需要睡眠" if phase!="sleep" else "保留睡眠余量"
	elif float(staff.get("energy",100))<=float(content.balance.wellbeing.recreation_max_energy_priority):
		need = "需要休息"
	elif staff.get("rest_obligation",false) or int(staff.get("rest_debt_ticks",0))>0:
		need = "需要补休"
	if not need.is_empty():
		attention = true
	return {"text":"%s · 能量%d%s" % [status,roundi(float(staff.get("energy",100)))," · "+need if not need.is_empty() else ""],"attention":attention}

func _cell_position(cell: Array, center: float) -> Vector3:
	return Vector3((float(cell[0])-32)*1.5+center,0,(float(cell[1])-64)*1.5+center)

func _load_model(filename: String) -> Node3D:
	var path: String = "res://assets/models/"+filename
	return _load_scene(path)

func _load_scene(path: String) -> Node3D:
	return _resources.acquire(path)

func _update_case_props(actor_id: String, sessions_by_visit: Dictionary) -> void:
	var binding: Dictionary = _case_props[actor_id]
	var props: Node3D = binding.node
	var skeleton: Skeleton3D = _skeleton(_actor_models[actor_id])
	if skeleton==null:
		return
	var bone: int = _bone_index(skeleton,binding.slot)
	if bone<0:
		return
	var attachment: Transform3D = skeleton.global_transform*skeleton.get_bone_global_pose(bone)
	if binding.slot=="head":
		var toward_camera: Vector3 = camera.global_basis.z
		toward_camera.y = 0.0
		props.global_transform = Transform3D(Basis.looking_at(toward_camera.normalized(),Vector3.UP,true),attachment.origin)
	else:
		props.global_transform = attachment
	var visit: Dictionary = world.facts.visits[binding.visit_id]
	var pose: String = "symptom"
	var time: float = fmod(float(world.facts.sim_tick)*0.1,2.0)
	if visit.final_result=="cured":
		pose = "recovery_hold"
		time = 0.5
	elif visit.phase in ["wake","transfer","recovery"]:
		pose = "awaiting_result" if visit.binding_id=="core:B_S49_D23_M23" else "paused"
	elif visit.phase in ["outpatient","surgery"]:
		pose = "work"
		for session: Dictionary in sessions_by_visit.get(visit.id,[]):
			time = float(session.total_ticks-session.remaining_ticks)/maxi(1,int(session.total_ticks))*2.0
			if world.facts.facilities[session.facility_id].failed:
				pose = "paused"
	if low_motion:
		pose = "low_motion_recovery" if visit.final_result=="cured" else ("low_motion_work" if visit.phase in ["outpatient","surgery"] else "low_motion")
		var player: AnimationPlayer = _animation_player(props)
		if player==null or _animation_name(player,pose).is_empty():
			pose = "recovery_hold" if visit.final_result=="cured" else "low_motion"
		time = 0.5
	_seek_prop(props,pose,time)

func _seek_prop(node: Node, name: String, time: float) -> void:
	var player: AnimationPlayer = _animation_player(node)
	if player==null:
		return
	var animation: StringName = _animation_name(player,name)
	if not animation.is_empty():
		if player.current_animation!=animation:
			player.play(animation)
		player.seek(time,true)

func _skeleton(node: Node) -> Skeleton3D:
	if node.has_meta("_hospital_skeleton"):
		return node.get_meta("_hospital_skeleton").value as Skeleton3D
	var found: Skeleton3D = _find_skeleton(node)
	node.set_meta("_hospital_skeleton",{"value":found})
	return found

func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for child: Node in node.get_children():
		var found: Skeleton3D = _find_skeleton(child)
		if found!=null:
			return found
	return null

func _bone_index(skeleton: Skeleton3D, name: String) -> int:
	var bones: Dictionary = skeleton.get_meta("_hospital_bone_indices",{})
	var version: int = skeleton.get_version()
	# Renaming changes the version without emitting bone_list_changed.
	if int(skeleton.get_meta("_hospital_bone_version",-1))!=version:
		bones = {}
		skeleton.set_meta("_hospital_bone_version",version)
	if not bones.has(name):
		bones[name] = skeleton.find_bone(name)
		skeleton.set_meta("_hospital_bone_indices",bones)
		if not skeleton.bone_list_changed.is_connected(_forget_bone_indices.bind(skeleton)):
			skeleton.bone_list_changed.connect(_forget_bone_indices.bind(skeleton))
	return int(bones[name])

func _forget_bone_indices(skeleton: Skeleton3D) -> void:
	if skeleton.has_meta("_hospital_bone_indices"): skeleton.remove_meta("_hospital_bone_indices")

func _reclined_thickness(actor: Dictionary) -> float:
	var support: Vector3 = _geometry.support_anchor(world,str(actor.support_facility_id))
	return _geometry.reclined_thickness(actor,support.y)

func _update_space_geometry(actor_samples: Dictionary) -> void:
	for cell: Vector2i in _wall_nodes:
		(_wall_nodes[cell] as Node3D).visible = not walls_cut
	for child: Node in _decorations.get_children():
		if child is Node3D and child.has_meta("wall_edge"):
			child.visible = not walls_cut
	var doors: Array = world.facts.floors.overrides.get(str(observed_floor),{}).get("doors",[])
	var floor_height: float = float(content.balance.floors.height_m)
	var margin_m: float = float(content.balance.door_safety_margin_m)
	var passing_bodies: Array[Dictionary] = []
	for id: String in actor_samples:
		if doors.is_empty(): break
		var actor: Dictionary = world.facts.actors[id]
		var wrapper: Node3D = _actors[id]
		if actor.location.kind=="transit" and (not actor.location.has("crossing_cell") or not is_zero_approx(wrapper.position.y)): continue
		var top: float = wrapper.position.y+float(actor_samples[id].dimensions.height_m)
		if actor.get("posture","standing")=="lying":
			top = wrapper.position.y+_reclined_thickness(actor)*0.5
		var center: float = float(_geometry.clearance(actor))*0.5
		var origin := Vector2(wrapper.position.x,wrapper.position.z)/HospitalSpace.CELL_METERS+Vector2(32,64)-Vector2.ONE*center
		passing_bodies.append({"rect":_geometry._actor_rect(actor,origin),"opening_height":top+margin_m})
	for door: Dictionary in doors:
		var frame: Node3D = _door_frames[door.id]
		var definition: Dictionary = content.definition("doors",door.definition_id)
		var span: int = int(frame.get_meta("span"))
		var width: float = float(definition.clear_width_m)
		var height: float = float(definition.clear_height_m)
		var span_m: float = float(span)*HospitalSpace.CELL_METERS
		var margin: float = (float(door.span)*HospitalSpace.CELL_METERS-width)*0.5
		var opening_start: float = margin
		var opening_end: float = margin+width
		var depth: float = DOOR_DEPTH_M/HospitalSpace.CELL_METERS
		var point := Vector2(float(door.cell[0]),float(door.cell[1]))
		var horizontal: bool = door.axis=="x"
		var wall_span: Rect2 = Rect2(point+Vector2(0,-depth*0.5),Vector2(span,depth)) if horizontal else Rect2(point+Vector2(-depth*0.5,0),Vector2(depth,span))
		for body: Dictionary in passing_bodies:
			var rect: Rect2 = body.rect
			if not wall_span.intersects(rect,false): continue
			var low: float = (rect.position.x-point.x if horizontal else rect.position.y-point.y)*HospitalSpace.CELL_METERS
			var high: float = (rect.end.x-point.x if horizontal else rect.end.y-point.y)*HospitalSpace.CELL_METERS
			opening_start = minf(opening_start,maxf(0.0,minf(margin,low)-margin_m*0.5))
			opening_end = maxf(opening_end,minf(span_m,maxf(margin+width,high)+margin_m*0.5))
			height = maxf(height,float(body.opening_height))
		height = minf(height,floor_height-float(content.balance.floors.door_structure_m))
		frame.visible = not walls_cut
		var side_margins: Array[float] = [opening_start,span_m-opening_end]
		for index: int in 2:
			var post: MeshInstance3D = frame.get_child(index) as MeshInstance3D
			var post_width: float = minf(DOOR_FRAME_M,side_margins[index])
			post.visible = post_width>0.0
			if post.visible:
				(post.mesh as BoxMesh).size = Vector3(post_width,height,DOOR_DEPTH_M)
				var x: float = opening_start-post_width*0.5 if index==0 else opening_end+post_width*0.5
				post.position = Vector3(x,height*0.5,0)
		var lintel: MeshInstance3D = frame.get_child(2) as MeshInstance3D
		var lintel_start: float = maxf(0.0,opening_start-DOOR_FRAME_M)
		var lintel_end: float = minf(span_m,opening_end+DOOR_FRAME_M)
		(lintel.mesh as BoxMesh).size = Vector3(lintel_end-lintel_start,DOOR_FRAME_M,DOOR_DEPTH_M)
		lintel.position = Vector3((lintel_start+lintel_end)*0.5,height+DOOR_FRAME_M*0.5,0)
		var cap: MeshInstance3D = frame.get_child(3) as MeshInstance3D
		var cap_height: float = floor_height-height-DOOR_FRAME_M
		(cap.mesh as BoxMesh).size = Vector3(span_m,cap_height,WALL_DEPTH_M)
		cap.position = Vector3(span_m*0.5,floor_height-cap_height*0.5,0)
		for index: int in 2:
			var fill: MeshInstance3D = frame.get_child(4+index) as MeshInstance3D
			var side_width: float = maxf(0.0,side_margins[index]-DOOR_FRAME_M)
			fill.visible = side_width>0.0
			if fill.visible:
				(fill.mesh as BoxMesh).size = Vector3(side_width,height+DOOR_FRAME_M,WALL_DEPTH_M)
				fill.position = Vector3(side_width*0.5 if index==0 else span_m-side_width*0.5,(height+DOOR_FRAME_M)*0.5,0)
		for offset: int in span:
			var cell: Vector2i = Vector2i(int(door.cell[0]),int(door.cell[1]))+(Vector2i(offset,0) if door.axis=="x" else Vector2i(0,offset))
			if _wall_nodes.has(cell):
				(_wall_nodes[cell] as Node3D).visible = false
	for id: String in _extension_nodes:
		(_extension_nodes[id] as Node3D).visible = world.facts.adaptations.has(id)
	for id: String in world.facts.adaptations:
		var reservation: Dictionary = world.facts.adaptations[id]
		if reservation.kind!="facility" or int(reservation.floor_id)!=observed_floor or not _facilities.has(id) or not world.facts.actors.has(reservation.actor_id):
			continue
		var facility: Dictionary = world.facts.facilities[id]
		if not _extension_nodes.has(id):
			var pad: MeshInstance3D = _box(Vector3.ONE,Palette.SUPPORT)
			_facilities[id].add_child(pad)
			_extension_nodes[id] = pad
		var pad: MeshInstance3D = _extension_nodes[id]
		var dimensions: Dictionary = content.actor_body(world.facts.actors[reservation.actor_id])
		var reclined: bool = facility.definition_id in ["core:EQ01","core:EQ05"]
		(pad.mesh as BoxMesh).size = Vector3(float(dimensions.width_m),0.16,maxf(float(dimensions.depth_m),float(dimensions.height_m)) if reclined else float(dimensions.depth_m))
		pad.position = _geometry.support_anchor(world,id)-Vector3.UP*0.08
		pad.visible = true

func _animation_player(node: Node) -> AnimationPlayer:
	if node.has_meta("_hospital_animation_player"):
		return node.get_meta("_hospital_animation_player").value as AnimationPlayer
	var found: AnimationPlayer = _find_animation_player(node)
	node.set_meta("_hospital_animation_player",{"value":found})
	return found

func _find_animation_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		(node as AnimationPlayer).callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		return node as AnimationPlayer
	for child: Node in node.get_children():
		var found: AnimationPlayer = _find_animation_player(child)
		if found != null:
			return found
	return null

func _bind_skin_batches() -> void:
	var groups: Dictionary = {}
	for actor_id: String in _actor_models:
		if not world.facts.staff.has(actor_id) or not (_actors[actor_id] as Node3D).visible:
			continue
		var mesh: MeshInstance3D = _mesh_instance(_actor_models[actor_id])
		if mesh==null or mesh.skin==null:
			continue
		var skeleton: Skeleton3D = mesh.get_node_or_null(mesh.skeleton) as Skeleton3D
		if skeleton==null:
			continue
		var key: String = str(mesh.mesh.get_instance_id())+":"+str(mesh.get_active_material(0).get_instance_id())
		if not groups.has(key):
			groups[key] = {"meshes":[],"skeletons":[],"actor_ids":[]}
		groups[key].meshes.append(mesh)
		groups[key].skeletons.append(skeleton)
		groups[key].actor_ids.append(actor_id)
	for group: Dictionary in groups.values():
		if group.meshes.size()<2:
			continue
		# MAX_ROWS bounds a texture page, not the number of visible employees.
		# Keep the original group order and validate every page independently.
		for first: int in range(0,group.meshes.size(),SkinnedPoseBatch.MAX_ROWS):
			var stop: int = mini(first+SkinnedPoseBatch.MAX_ROWS,group.meshes.size())
			var meshes: Array[MeshInstance3D] = []
			var skeletons: Array[Skeleton3D] = []
			meshes.assign(group.meshes.slice(first,stop))
			skeletons.assign(group.skeletons.slice(first,stop))
			var batch: SkinnedPoseBatch = SkinnedPoseBatch.new()
			add_child(batch)
			var reason: String = batch.bind_sources(meshes,skeletons)
			if reason.is_empty():
				_skin_batches.append(batch)
				for index: int in range(first,stop): _skin_actor_ids[group.actor_ids[index]] = true
			else:
				remove_child(batch)
				batch.free()

func _mesh_instance(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D:
		return node as MeshInstance3D
	for child: Node in node.get_children():
		var found: MeshInstance3D = _mesh_instance(child)
		if found!=null:
			return found
	return null

func _animation_name(player: AnimationPlayer, requested: String) -> StringName:
	if not player.has_meta("_hospital_animation_names"):
		var names: Dictionary = {}
		# Record every suffix, preserving the original first matching list entry.
		for name: StringName in player.get_animation_list():
			var suffix: String = str(name)
			while true:
				if not names.has(suffix): names[suffix] = name
				var slash: int = suffix.find("/")
				if slash<0: break
				suffix = suffix.substr(slash+1)
		player.set_meta("_hospital_animation_names",names)
		if not player.animation_list_changed.is_connected(_forget_animation_names.bind(player)):
			player.animation_list_changed.connect(_forget_animation_names.bind(player))
	return player.get_meta("_hospital_animation_names").get(requested,&"")

func _forget_animation_names(player: AnimationPlayer) -> void:
	if player.has_meta("_hospital_animation_names"): player.remove_meta("_hospital_animation_names")

func _label(parent: Node3D, text: String, position: Vector3) -> Label3D:
	var label: Label3D = Label3D.new()
	label.text = text
	label.position = position
	label.font = load("res://assets/fonts/NotoSansCJKsc-Medium.otf")
	label.font_size = 48
	label.pixel_size = 0.009
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.modulate = Palette.INK
	label.outline_modulate = Palette.SURFACE
	label.outline_size = 3
	parent.add_child(label)
	_labels.append(label)
	return label

static func _box(dimensions: Vector3, color: Color) -> MeshInstance3D:
	var instance: MeshInstance3D = MeshInstance3D.new()
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = dimensions
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.9
	mesh.material = material
	instance.mesh = mesh
	return instance
