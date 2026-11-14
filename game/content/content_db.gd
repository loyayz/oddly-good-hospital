class_name HospitalContent
extends RefCounted

const EMPTY_IDS: Array = []

var _published_rules: Dictionary = {}
var registry: ContentRegistry:
	set(value):
		registry = value
		_published_rules = value.rules() if value!=null else {}
var error: String = ""
var max_body_width_or_depth_m: float = 0.0
var _facility_fees: Dictionary = {}
var _doctor_fees: Dictionary = {}
var _diagnostic_mode_ids: Dictionary = {}
var _amenity_service_ids: Dictionary = {}
var _amenity_scenes: Dictionary = {}
var _mechanic_rigs: Dictionary = {}
var _treatment_supply_upper_bound: int = 0

var catalog: Dictionary:
	get:
		return registry.catalog() if registry != null else {}
var balance: Dictionary:
	get:
		return _published_rules if registry!=null else {}
var layouts: Dictionary:
	get:
		return registry.layouts() if registry != null else {}
var starter_layout: Dictionary:
	get:
		return registry.starter_layout() if registry != null else {}
var assets: Dictionary:
	get:
		return registry.assets() if registry != null else {}
var _assets: Dictionary:
	get:
		return assets
var content_fingerprint: String:
	get:
		return registry.fingerprint if registry != null else ""
var packs: Array:
	get:
		return registry.packs() if registry != null else []

func _init(paths: PackedStringArray = PackedStringArray(["res://content/core"])) -> void:
	load_packs(paths)

func load_packs(paths: PackedStringArray) -> bool:
	var candidate: ContentLoadResult = ContentLoader.new().load_packs(paths)
	if not candidate.accepted:
		error = "；".join(candidate.errors)
		return false
	registry = candidate.registry
	_facility_fees.clear()
	_doctor_fees.clear()
	_diagnostic_mode_ids.clear()
	_amenity_service_ids.clear()
	_amenity_scenes.clear()
	_mechanic_rigs.clear()
	_treatment_supply_upper_bound = 0
	max_body_width_or_depth_m = 0.0
	for species: Dictionary in catalog.species:
		max_body_width_or_depth_m = maxf(max_body_width_or_depth_m,maxf(float(species.body.width_m),float(species.body.depth_m)))
	for binding: Dictionary in catalog.treatment_bindings:
		var envelope: Dictionary = binding.get("symptom_envelope",{})
		max_body_width_or_depth_m = maxf(max_body_width_or_depth_m,maxf(float(envelope.get("width_m",0)),float(envelope.get("depth_m",0))))
	for fee: Dictionary in balance.get("billing",{}).get("facility_fees",[]):
		var fees: Dictionary = _facility_fees.get_or_add(str(fee.equipment_id),{})
		if not fees.has(fee.service_kind): fees[fee.service_kind] = int(fee.amount)
	for fee: Dictionary in balance.get("billing",{}).get("doctor_consultation_fees",[]):
		if not _doctor_fees.has(fee.title_id): _doctor_fees[fee.title_id] = int(fee.amount)
	for mode: Dictionary in catalog.diagnostic_modes:
		_diagnostic_mode_ids.get_or_add(str(mode.service),[]).append(str(mode.id))
	for ids: Array in _diagnostic_mode_ids.values(): ids.make_read_only()
	for service: Dictionary in catalog.amenity_services:
		if not _amenity_service_ids.has(service.purpose): _amenity_service_ids[service.purpose] = str(service.id)
	for scene: Dictionary in catalog.amenity_scenes:
		var group: Dictionary = _amenity_scenes.get_or_add(str(scene.purpose),{"personalities":{},"fallback":""})
		var personality: Variant = scene.get("personality_id")
		if personality==null: group.fallback = str(scene.id)
		elif not group.personalities.has(personality): group.personalities[personality] = str(scene.id)
	for adapter: Dictionary in catalog.staff_rig_adapters:
		if "mechanic" in adapter.roles and "repair" in adapter.actions and "tool" in adapter.anchors:
			_mechanic_rigs[str(adapter.rig)] = true
	var disease_profile_supplies: int = 0
	for profile: Dictionary in catalog.profiles.values():
		disease_profile_supplies = maxi(disease_profile_supplies,int(profile.supply_units))
	for protocol: Dictionary in catalog.treatment_protocols:
		if protocol.kind=="surgery":
			_treatment_supply_upper_bound = maxi(_treatment_supply_upper_bound,int(protocol.supply_units))
		elif protocol.uses_disease_profile:
			_treatment_supply_upper_bound = maxi(_treatment_supply_upper_bound,disease_profile_supplies)
		else:
			for profile: Dictionary in protocol.clinical_profiles.values():
				_treatment_supply_upper_bound = maxi(_treatment_supply_upper_bound,int(profile.supply_units))
	error = ""
	return true

func snapshot_identity() -> Array[Dictionary]:
	return registry.snapshot_identity() if registry != null else []

func definition(collection: String, id: String) -> Dictionary:
	return registry.definition(collection, id) if registry != null else {}

func diagnostic_mode_ids(service: String) -> Array:
	return _diagnostic_mode_ids.get(service,EMPTY_IDS)

func amenity_service(purpose: String) -> Dictionary:
	return definition("amenity_services",str(_amenity_service_ids.get(purpose,"")))

func amenity_scene(purpose: String, personality_id: String) -> String:
	var group: Variant = _amenity_scenes.get(purpose)
	return str(group.personalities.get(personality_id,group.fallback)) if group!=null else ""

func mechanic_has_tools(rig: String) -> bool:
	return _mechanic_rigs.has(rig)

func treatment_supply_upper_bound() -> int:
	return _treatment_supply_upper_bound

func facility_definition(id: String) -> Dictionary:
	return registry.facility_definition(id) if registry != null else {}

func resolve_bindings(species_id: String, disease_id: String) -> Array:
	return registry.resolve_bindings(species_id, disease_id) if registry != null else []

func common_plan_id(disease_id: String) -> String:
	for plan: Dictionary in registry.treatment_plans(disease_id):
		if plan.protocol_id=="core:TP_COMMON": return plan.id
	return ""

func asset_anchor(id: String, slot: String, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	var asset: Dictionary = assets.get(id, {})
	var point: Variant = asset.get("anchors_engine_local_m", {}).get(slot)
	if not point is Array or point.size() != 3:
		return fallback
	return Vector3(float(point[0]), float(point[1]), float(point[2]))

func actor_body(actor: Dictionary) -> Dictionary:
	var species: Dictionary = definition("species", actor.species_id)
	if species.is_empty():
		return {}
	var dimensions: Dictionary = species.body.duplicate()
	var binding: Dictionary = definition("treatment_bindings",actor.get("body_binding_id",""))
	var symptom: Dictionary = binding.get("symptom_envelope",{})
	for axis: String in ["width_m","depth_m","height_m"]:
		dimensions[axis] = maxf(float(dimensions[axis]),float(symptom.get(axis,0)))
	return dimensions

func facility_fee(definition_id: String, kind: String) -> int:
	var fees: Variant = _facility_fees.get(definition_id)
	return int(fees.get(kind,0)) if fees!=null else 0

func doctor_fee(title_id: String) -> int:
	return int(_doctor_fees.get(title_id,0))
