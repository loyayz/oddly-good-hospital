class_name ContentRegistry
extends RefCounted

const FACILITY_COLLECTIONS: Array[String] = ["machines", "clinical_equipment", "furniture_equipment", "service_equipment", "accessibility_equipment", "staff_recreation_equipment", "vertical_connectors", "doors"]

var _data: Dictionary = {}
var _indexes: Dictionary = {}
var _bindings: Dictionary = {}
var _plans_by_disease: Dictionary = {}
var _facilities: Dictionary = {}
var _equipment_effects: Dictionary = {}

var fingerprint: String:
	get:
		return str(_data.get("fingerprint", ""))

func _init(data: Dictionary = {}) -> void:
	_data = data
	_indexes = _data.get("indexes", {})
	for binding: Dictionary in _indexes.get("treatment_bindings", {}).values():
		var pair: String = str(binding.species_id) + "|" + str(binding.disease_id)
		if not _bindings.has(pair):
			_bindings[pair] = []
		_bindings[pair].append(binding)
	for pair: String in _bindings:
		_bindings[pair].sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.id) < str(b.id))
	for plan: Dictionary in catalog().get("treatment_plans",[]):
		_plans_by_disease.get_or_add(plan.disease_id,[]).append(plan)
	for collection: String in FACILITY_COLLECTIONS:
		var facilities: Dictionary = _indexes.get(collection,{})
		for identifier: String in facilities:
			if not _facilities.has(identifier): _facilities[identifier] = facilities[identifier]
	for profile: Dictionary in catalog().get("medical_equipment_profiles",[]):
		_equipment_effects[str(profile.definition_id)] = str(profile.effect_kind)
	_freeze(_equipment_effects)
	_freeze(_data)
	_freeze(_bindings)
	_freeze(_plans_by_disease)
	_freeze(_facilities)

func definition(collection: String, identifier: String) -> Dictionary:
	var index: Variant = _indexes.get(collection)
	if index==null: return {}
	var found: Variant = index.get(identifier)
	return found if found!=null else {}

func equipment_effect_kind(identifier: String) -> String:
	return str(_equipment_effects.get(identifier,""))

func equipment_effects() -> Dictionary:
	return _equipment_effects

func catalog() -> Dictionary:
	return _data.get("catalog", {})

func rules() -> Dictionary:
	return _data.get("rules", {})

func layouts() -> Dictionary:
	return _data.get("layouts", {})

func starter_layout() -> Dictionary:
	return _data.get("starter_layout", {})

func assets() -> Dictionary:
	return _data.get("asset_index", {})

func packs() -> Array:
	return _data.get("packs", [])

func snapshot_identity() -> Array[Dictionary]:
	var identity: Array[Dictionary] = []
	for pack: Dictionary in packs():
		identity.append(pack.duplicate(true))
	return identity

func facility_definition(identifier: String) -> Dictionary:
	var found: Variant = _facilities.get(identifier)
	return found if found!=null else {}

func resolve_bindings(species_id: String, disease_id: String) -> Array:
	return _bindings.get(species_id + "|" + disease_id, [])

func treatment_plans(disease_id: String) -> Array:
	return _plans_by_disease.get(disease_id, [])

func effective_case_body(species_id: String, disease_id: String) -> Dictionary:
	return _data.get("envelopes", {}).get(species_id + "|" + disease_id, {})

static func _freeze(value: Variant) -> void:
	if value is Dictionary:
		for child: Variant in value.values():
			_freeze(child)
		value.make_read_only()
	elif value is Array:
		for child: Variant in value:
			_freeze(child)
		value.make_read_only()
