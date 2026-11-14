class_name BusinessPayload
extends RefCounted

var _record: Dictionary

func _init(record: Dictionary = {}) -> void:
	_record = record.duplicate(true)
	_seal(_record)

func to_record() -> Dictionary:
	return _record.duplicate(true)

# Internal handoffs share this immutable tree; external DTOs remain owned copies.
func record_view() -> Dictionary:
	return _record

static func _seal(value: Variant) -> void:
	if value is Dictionary:
		for child: Variant in value.values(): _seal(child)
		value.make_read_only()
	elif value is Array:
		for child: Variant in value: _seal(child)
		value.make_read_only()
