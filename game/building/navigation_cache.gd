class_name NavigationCache
extends RefCounted

# Explicit floor-source invalidation can change adapted solids without a
# world geometry edit. Borrowers must observe that boundary as well.
var invalidation_revision: int=0

var _body_entries: Dictionary={}
var _body_charged: int=0
var body_stats: Dictionary={"builds":0,"hits":0,"evictions":0,"source_replacements":0,"retired_graph_duplicates":0}
var _single_envelopes: Dictionary = {}
var _single_graph_keys: Dictionary = {}
const HELD_FIELDS: Array[String]=["source","_plots","_blocked","_doors","_facilities","_connectors","_reservations","_members","_walls","_dependencies","_facility_cells","_connector_cells","_open_door_cells","_closed_door_cells","_horizontal_walls","_vertical_walls"]

func _static_body(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, record: Dictionary, key: String) -> RouteClearance:
	var source: Dictionary=record.static_source
	var entry: Dictionary=_body_entries.get(key,{})
	if not entry.is_empty() and not is_same(entry.source,source) and entry.source!=source:
		_body_charged-=int(entry.charge);_body_entries.erase(key);entry={};body_stats.source_replacements+=1
	if entry.is_empty():
		var geometry: RouteClearance=RouteClearance.new(space,world,actor,floor_id,[],{},false,source)
		body_stats.builds+=1
		# Capacity is unlimited. Account only when explicitly observed, rather
		# than serializing the complete floor during a clinical point check.
		entry={"source":source,"geometry":geometry,"graph_key":key,"charge":0}
		_body_entries[key]=entry
	else:
		body_stats.hits+=1
	return entry.geometry

func _held_charge(value: Variant) -> int:
	if value is Dictionary:
		var charge: int=128+value.size()*128
		for key: Variant in value:charge+=_held_charge(key)+_held_charge(value[key])
		return charge
	if value is Array:
		var charge: int=128+value.size()*64
		for child: Variant in value:charge+=_held_charge(child)
		return charge
	if value is String or value is StringName:return 128+str(value).to_utf8_buffer().size()*4
	# Scalars and fixed-size vector/rectangle values; no strong Object is retained.
	assert(not value is Object)
	return 128


func total_charge() -> int:
	# Accounting is observation-only now. Encode a new snapshot only when
	# reporting, rather than serializing it during every source replacement.
	_prune_sources()
	for entry: Dictionary in _entries.values():
		if int(entry.charge)!=0: continue
		entry.charge = entry.graph.get_point_count()*1024+var_to_bytes(entry.source).size()*8+16384+FloorNavigation.LIMIT
		_charged += int(entry.charge)
	for entry: Dictionary in _sources.values():
		if entry.has("payload_charge"): continue
		entry.payload_charge=_measure_source_payloads(entry.source,entry.static_source)
		entry.charge+=int(entry.payload_charge)
		_source_charged+=int(entry.payload_charge)
	for entry: Dictionary in _body_entries.values():
		if int(entry.charge)>0: continue
		# Preserve the same conservative estimate, including aliases, without
		# retaining another copy of any geometry payload.
		var payload: Array=[entry.graph_key,entry.source]
		for field: String in HELD_FIELDS:payload.append(entry.geometry.get(field))
		entry.charge=16384+maxi(_held_charge(payload),var_to_bytes(payload).size()*8)
		_body_charged+=int(entry.charge)
	return _charged+_query_charged+_source_charged+_floor_charged+_body_charged

var _entries: Dictionary = {}
var _sources: Dictionary = {}
# Only the lookup text is memoized. No source payload or world is retained
# after eviction, and every lookup still checks the original weak owner.
var _source_key_world_id: int = 0
var _source_key_floor_id: int = 0
var _source_key: String = ""
var _charged: int = 0
var _query_charged: int = 0
var _source_charged: int = 0

# Complete floors and body-dependent graphs are retained without a capacity
# ceiling. Current source identity still validates every reusable result.
var _floor_geometries: Dictionary = {}
var _floor_charged: int = 0

func prepare_floor(space: HospitalSpace, world: WorldState, floor_id: int) -> Dictionary:
	var started: int = Time.get_ticks_usec()
	var source: Dictionary = floor_source(space,world,floor_id)
	var version: String = _source_record(space,world,floor_id).static_version
	var hit: bool = _floor_geometries.has(version)
	var geometry: FloorStaticGeometry = floor_geometry(space,world,floor_id,source)
	return {"complete":true,"floor_id":floor_id,"resident_hit":hit,"retained":_floor_geometries.has(version),"elapsed_usec":Time.get_ticks_usec()-started,"plots":geometry._plots.size(),"walls":geometry._walls.size(),"doors":geometry.doors.size(),"blocking_facilities":geometry._facilities.size(),"connectors":geometry._connectors.size(),"charge_bytes":geometry.charge}

func floor_geometry(space: HospitalSpace, world: WorldState, floor_id: int, supplied: Dictionary = {}) -> FloorStaticGeometry:
	var record: Dictionary = _source_record(space,world,floor_id)
	var current: Dictionary = record.source
	# Explicit hypothetical sources must not borrow a current world's geometry.
	if not supplied.is_empty() and not is_same(supplied,current) and not is_same(supplied,record.static_source):
		var static_supplied: Dictionary = supplied.duplicate()
		static_supplied.erase("occupancy")
		if static_supplied!=record.static_source: return FloorStaticGeometry.new(space,floor_id,static_supplied)
	var version: String = record.static_version
	var resident: Variant = _floor_geometries.get(version)
	var entry: Dictionary = {} if resident==null else resident
	if entry.is_empty():
		var built: FloorStaticGeometry = FloorStaticGeometry.new(space,floor_id,record.static_source)
		entry = {"geometry":built,"charge":built.charge}
		_floor_charged += built.charge
		_floor_geometries[version] = entry
	var result: FloorStaticGeometry = entry.geometry
	return result

func invalidate(world: WorldState, floor_id: int) -> void:
	invalidation_revision+=1
	var key: String = str(world.get_instance_id())+":"+str(floor_id)
	if _sources.has(key): _sources[key].revision = -1

# A facility reservation can change access without changing any floor solids.
func facility_reservation_changed(space: HospitalSpace, world: WorldState, facility: Dictionary) -> void:
	var floor_id: int = int(facility.floor_id)
	var key: String = str(world.get_instance_id())+":"+str(floor_id)
	var entry: Dictionary = _sources.get(key,{})
	if entry.is_empty() or entry.world.get_ref()!=world or entry.revision!=world.geometry_revision: return
	var id: String = str(facility.id)
	var solid: Dictionary = entry.static_source.facilities.get(id,{})
	var footprint: Array = world.facts.adaptations.get(id,{}).get("footprint",facility.footprint)
	if not solid.is_empty() and solid.footprint!=footprint:
		invalidate(world,floor_id)
		return
	var occupancy: Array = RouteClearance.capture_occupancy(world,floor_id,space)
	if occupancy==entry.source.occupancy: return
	var source: Dictionary = entry.static_source.duplicate()
	source.occupancy = occupancy
	var updated: Dictionary = entry.duplicate()
	updated.source = source
	updated.version = _source_identity(floor_id,entry.static_version,occupancy)
	updated.erase("payload_charge")
	_store_source(key,updated)

# The caller has proved all navigation facts equal. Refresh current owners
# before sharing: raw build inputs may have changed without a revision notice.
func inherit_unchanged(space: HospitalSpace, world: WorldState, projected: WorldState) -> void:
	var floors: Dictionary = {}
	for key: String in world.facts.floors.overrides: floors[int(key)] = true
	for source: Dictionary in _sources.values():
		if source.world.get_ref()==world: floors[int(source.floor_id)] = true
	for floor_id: int in floors:
		invalidate(world,floor_id)
		floor_source(space,world,floor_id)
	if projected!=world: inherit_projection(world,projected)

# A synchronous projection changes only actors and the listed adaptations.
# Built floors, rooms, facilities and connectors retain their original owners.
# Copy the exact footprint delta and current permission records; never inherit
# actor indices, transport prefixes, exit witnesses or route results.
func inherit_projection(world: WorldState, projected: WorldState, facility_ids: Array = []) -> void:
	_prune_sources()
	for original: Dictionary in _sources.values():
		if original.world.get_ref()!=world or original.revision!=world.geometry_revision: continue
		var floor_id: int = int(original.floor_id)
		var current: Dictionary = original.source.duplicate()
		for id: String in facility_ids:
			if not current.facilities.has(id): continue
			var facility: Dictionary = projected.facts.facilities[id]
			var footprint: Array = projected.facts.adaptations.get(id,{}).get("footprint",facility.footprint)
			if current.facilities[id].footprint==footprint: continue
			if is_same(current.facilities,original.source.facilities): current.facilities = current.facilities.duplicate()
			current.facilities[id] = {"cell":facility.cell.duplicate(),"footprint":footprint.duplicate()}
		# This snapshot needs only ordered reservation records, not a spatial index.
		current.occupancy = RouteClearance.capture_occupancy(projected,floor_id)
		var same_facilities: bool = is_same(current.facilities,original.source.facilities)
		var identical: bool = same_facilities and current.occupancy==original.source.occupancy
		var identity: Dictionary = {"source":original.static_source,"version":original.static_version} if same_facilities else _static_identity(projected,floor_id,current)
		var same_static: bool = identity.version==original.static_version
		var entry: Dictionary = {"source":original.source if identical else current,"world":weakref(projected),"floor_id":floor_id,"revision":projected.geometry_revision,"version":original.version if identical else _source_identity(floor_id,identity.version,current.occupancy),"static_source":identity.source,"static_version":identity.version,"graphs":original.graphs.duplicate() if same_static else {}}
		# These exact sealed payload owners already have a measured encoding charge.
		if is_same(entry.source,original.source) and is_same(entry.static_source,original.static_source) and original.has("payload_charge"):
			entry.payload_charge = original.payload_charge
		_store_source(str(projected.get_instance_id())+":"+str(floor_id),entry)

# Source payloads are cache-owned immutable snapshots. A caller that needs a
# hypothetical source must duplicate every container it changes. World facts,
# entry metadata and graph proof maps are not frozen.
# A returned record is a synchronous borrower even when the target cannot
# retain it. No caller may require a resident _sources entry after trimming.
func floor_source(space: HospitalSpace, world: WorldState, floor_id: int) -> Dictionary:
	return _source_record(space,world,floor_id).source

func _source_record(space: HospitalSpace, world: WorldState, floor_id: int) -> Dictionary:
	var world_id: int = world.get_instance_id()
	if world_id!=_source_key_world_id or floor_id!=_source_key_floor_id:
		_source_key_world_id = world_id
		_source_key_floor_id = floor_id
		_source_key = str(world_id)+":"+str(floor_id)
	var key: String = _source_key
	var resident: Variant = _sources.get(key)
	var entry: Dictionary = {} if resident==null else resident
	if not entry.is_empty() and entry.world.get_ref()!=world: entry = {}
	if not entry.is_empty() and entry.revision==world.geometry_revision:
		return entry
	if entry.is_empty() or entry.revision!=world.geometry_revision:
		var current: Dictionary = RouteClearance._source_projection(space,world,floor_id)
		if entry.is_empty() or entry.source!=current:
			var static_source: Dictionary = current.duplicate()
			static_source.erase("occupancy")
			var same_static: bool = not entry.is_empty() and entry.static_source==static_source
			if not same_static:
				current = current.duplicate(true)
			var identity: Dictionary = {"source":entry.static_source,"version":entry.static_version} if same_static else _static_identity(world,floor_id,current)
			if same_static:
				# Exact equality proves these sealed geometry owners unchanged. Only
				# occupancy needs a new tree; no live permission result is inherited.
				var occupancy: Array = current.occupancy
				current = identity.source.duplicate()
				current.occupancy = occupancy
			var graphs: Dictionary = entry.graphs if not entry.is_empty() and entry.static_version==identity.version else {}
			entry = {"source":current,"world":weakref(world),"floor_id":floor_id,"version":_source_identity(floor_id,identity.version,current.occupancy),"static_source":identity.source,"static_version":identity.version,"graphs":graphs}
		entry.revision = world.geometry_revision
	_store_source(key,entry)
	return entry

func _store_source(key: String, entry: Dictionary) -> void:
	_prune_sources()
	if _sources.has(key): _source_charged -= int(_sources[key].charge)
	# Conservative allowance for both payload views, equality proof keys and
	# record metadata. Shared containers may be charged twice, never omitted.
	entry.charge = 2048+_sealed_payload_charge(entry)+entry.graphs.size()*1024
	_sources[key] = entry
	_source_charged += int(entry.charge)

# Source records are replaced whenever either captured payload changes. Seal
# only these owned payload trees before publishing a borrower, not arbitrary
# hypothetical inputs or the mutable entry/graphs. The same sealed payload's
# encoding allowance is stable; graph proofs and resident accounting are not.
func _sealed_payload_charge(entry: Dictionary) -> int:
	if not entry.has("payload_charge"):
		_freeze_source_payload(entry.source)
		_freeze_source_payload(entry.static_source)
	return int(entry.get("payload_charge",0))

func _measure_source_payloads(source: Dictionary, static_source: Dictionary) -> int:
	return (var_to_bytes(source).size()+var_to_bytes(static_source).size())*8

func _freeze_source_payload(value: Variant) -> void:
	if value is Dictionary:
		if value.is_read_only(): return
		for child: Variant in value.values(): _freeze_source_payload(child)
		value.make_read_only()
	elif value is Array:
		if value.is_read_only(): return
		for child: Variant in value: _freeze_source_payload(child)
		value.make_read_only()

# Source acquisition can occur while a graph/query owner is borrowed by a
# caller. Reclaim only source records here; never evict that graph mid-update.
func _trim_source_payloads(_target: int, _counts: Dictionary = {}) -> void:
	# Explicit source discard for reconstruction checks; never called on a hit.
	invalidation_revision+=1
	_sources.clear()
	_source_charged=0

func _identity(floor_id: int, source: Dictionary) -> String:
	# Canonical keys, full-precision numbers and ordered arrays. Reconstructed
	# content identity survives eviction without a permanent floor history map.
	return JSON.stringify([floor_id,source],"",true,true).sha256_text()

# Full-source tags are private cache keys. Compose the same canonical SHA256
# geometry identity with ordered occupancy, rather than encoding all geometry
# again when a permission changes. Static tags and memory accounting stay exact.
func _source_identity(floor_id: int, static_version: String, occupancy: Array) -> String:
	return JSON.stringify([floor_id,static_version,occupancy],"",true,true).sha256_text()

func facility_index(space: HospitalSpace, world: WorldState, floor_id: int) -> BodyIndex:
	return floor_geometry(space,world,floor_id).facility_index

func floor_static_version(space: HospitalSpace, world: WorldState, floor_id: int) -> String:
	return _source_record(space,world,floor_id).static_version

func _static_identity(_world: WorldState, floor_id: int, current: Dictionary) -> Dictionary:
	var source: Dictionary = current.duplicate()
	source.erase("occupancy")
	return {"source":source,"version":_identity(floor_id,source)}

# A point check can borrow already-built static geometry without paying to
# build an A* graph. Its reservation query is always constructed afresh.
func cached_static_geometry(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, allow_body: bool = false) -> RouteClearance:
	var source_record: Dictionary = _source_record(space,world,floor_id)
	var key: String = _graph_key(space,world,floor_id,actor,[],{},source_record)
	var geometry: RouteClearance = _cached_static_geometry(source_record,key)
	return _static_body(space,world,floor_id,actor,source_record,key) if geometry==null and allow_body else geometry

func _cached_static_geometry(source_record: Dictionary, key: String) -> RouteClearance:
	var resident: Variant = _entries.get(key)
	var entry: Dictionary = {} if resident==null else resident
	if entry.is_empty(): return null
	if int(source_record.graphs.get(key,0))!=entry.graph.geometry.get_instance_id():
		var source: Dictionary = source_record.static_source
		if not is_same(entry.source,source) and entry.source!=source: return null
		source_record.graphs[key] = entry.graph.geometry.get_instance_id()
		var world: WorldState = source_record.world.get_ref()
		if world!=null and _sources.has(str(world.get_instance_id())+":"+str(source_record.floor_id)): _store_source(str(world.get_instance_id())+":"+str(source_record.floor_id),source_record)
	var result: RouteClearance = entry.graph.geometry
	return result

# Only a completed direct leg can settle a same-floor travel quote here.
# Missing and disconnected legs still allow the ordinary transfer search.
func known_floor_walk(space: HospitalSpace, world: WorldState, actor: Dictionary, floor_id: int, start: Vector2i, goal: Vector2i) -> Dictionary:
	var source: Dictionary = _source_record(space,world,floor_id)
	var key: String = _graph_key(space,world,floor_id,actor,[],{},source)
	if _cached_static_geometry(source,key)==null: return {}
	var entry: Dictionary = _entries[key]
	var saved: Variant = entry.get("structural_paths",{}).get("paths",{}).get(Vector4i(start.x,start.y,goal.x,goal.y))
	if saved==null or not saved.value.ok: return {}
	space.query_counts.static_path_hits+=1
	return saved.value.duplicate()

func query_graphs(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, members: Array, offsets: Dictionary) -> Dictionary:
	var bases: Array[FloorNavigation] = []
	var shifts: Array[Vector2i] = []
	var ids: Array[String] = []
	if members.size()>1:
		for id: String in members:
			if id==actor.id:
				continue
			var offset: Array = offsets[id]
			if float(offset[0])!=floor(float(offset[0])) or float(offset[1])!=floor(float(offset[1])) or absf(float(offset[0]))>=96 or absf(float(offset[1]))>=96:
				shifts.clear()
				return {"graph":graph(space,world,floor_id,actor,members,offsets),"bases":bases,"shifts":shifts}
			ids.append(id)
			shifts.append(Vector2i(int(offset[0]),int(offset[1])))
	var primary: FloorNavigation = graph(space,world,floor_id,actor,[],{})
	if ids.is_empty(): return {"graph":primary,"bases":bases,"shifts":shifts}
	var member_geometries: Dictionary = {}
	for id: String in ids:
		var member_graph: FloorNavigation = graph(space,world,floor_id,world.facts.actors[id],[],{})
		bases.append(member_graph)
		member_geometries[id] = member_graph.geometry
	var result: Dictionary = {"graph":primary,"bases":bases,"shifts":shifts}
	# These immutable geometries were acquired for this exact query already;
	# no extra graph build or retained cross-query permission is introduced.
	result.member_geometries = member_geometries
	return result

func graph(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, members: Array, offsets: Dictionary) -> FloorNavigation:
	var source_record: Dictionary = _source_record(space,world,floor_id)
	var key: String = _graph_key(space,world,floor_id,actor,members,offsets,source_record)
	return _graph_entry(space,world,floor_id,actor,members,offsets,source_record,key).graph

func _graph_entry(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, members: Array, offsets: Dictionary, source_record: Dictionary, key: String) -> Dictionary:
	var resident: Variant = _entries.get(key)
	var entry: Dictionary = {} if resident==null else resident
	if entry.is_empty() or int(source_record.graphs.get(key,0))!=entry.graph.geometry.get_instance_id():
		# Each immutable source remembers the graph geometries it has compared.
		# Query-only reservations may alternate worlds without comparing again.
		var source: Dictionary = source_record.static_source
		if entry.is_empty() or not is_same(entry.source,source) and entry.source!=source:
			entry = _refresh_graph(space,world,floor_id,actor,members,offsets,source,entry,key)
			_entries[key] = entry
		source_record.graphs[key] = entry.graph.geometry.get_instance_id()
		if _sources.has(str(world.get_instance_id())+":"+str(floor_id)): _store_source(str(world.get_instance_id())+":"+str(floor_id),source_record)
	return entry

# Promote the already resolved body geometry to the graph for the same source.
# Existing borrowers retain the same geometry and foreign sources stay resident.
func _take_static_body(graph_key: String, source: Dictionary) -> RouteClearance:
	var entry: Dictionary = _body_entries.get(graph_key,{})
	if entry.is_empty() or not is_same(entry.source,source) and entry.source!=source: return null
	_body_charged -= int(entry.charge)
	_body_entries.erase(graph_key)
	body_stats.retired_graph_duplicates += 1
	return entry.geometry

func _refresh_graph(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, members: Array, offsets: Dictionary, source: Dictionary, entry: Dictionary, key: String) -> Dictionary:
	var geometry: RouteClearance
	if members.is_empty() and offsets.is_empty():
		geometry = _take_static_body(key,source)
	if geometry==null: geometry = RouteClearance.new(space,world,actor,floor_id,members,offsets,false,source)
	var floor_graph: FloorNavigation
	if entry.is_empty():
		floor_graph = FloorNavigation.new(geometry)
	else:
		floor_graph = entry.graph
		floor_graph.refresh(geometry)
		_charged -= int(entry.charge)
		_query_charged -= int(entry.get("query_charge",0))
	# Keep the same conservative graph estimate available to explicit observers.
	# Building or refreshing a route does not require encoding its whole floor.
	entry = {"graph":floor_graph,"source":source,"charge":0,"floor_id":floor_id}
	return entry

func _trim(_target: int, counts: Dictionary = {}) -> void:
	# Explicit discard used by cold-cache correctness checks. Runtime lookups
	# never call this method and have no byte or entry-count ceiling.
	invalidation_revision+=1
	counts["cache_graph_evictions"]=int(counts.get("cache_graph_evictions",0))+_entries.size()
	counts["cache_floor_evictions"]=int(counts.get("cache_floor_evictions",0))+_floor_geometries.size()
	if _query_charged>0: counts["cache_query_clears"]=int(counts.get("cache_query_clears",0))+1
	body_stats.evictions+=_body_entries.size()
	_entries.clear();_floor_geometries.clear();_body_entries.clear();_sources.clear()
	_single_envelopes.clear();_single_graph_keys.clear()
	_charged=0;_query_charged=0;_source_charged=0;_floor_charged=0;_body_charged=0

func _prune_sources() -> void:
	for key: String in _sources.keys():
		if _sources[key].world.get_ref()==null:
			_source_charged -= int(_sources[key].charge)
			_sources.erase(key)

func clearance(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, members: Array = [], offsets: Dictionary = {}) -> RouteClearance:
	var source_record: Dictionary = _source_record(space,world,floor_id)
	var source: Dictionary = source_record.source
	var key: String = _graph_key(space,world,floor_id,actor,[],{},source_record)
	var entry: Dictionary = _graph_entry(space,world,floor_id,actor,[],{},source_record,key)
	var current: FloorNavigation = entry.graph
	if not entry.has("queries"): entry.queries = {}
	# Real departures retire their own identity. A query for a hypothetical
	# outside actor remains a read-only calculation, without retaining its result.
	if actor.location.kind=="outside":
		actor_departed(str(actor.id))
		return RouteClearance.new(space,world,actor,floor_id,members,offsets,true,source,current.geometry)
	var stamp: Array = _reservation_stamp(space,current,world,floor_id,actor.id) if members.is_empty() else [source_record.version]
	if members.is_empty() and stamp[1].is_empty():
		# There is no identity-dependent obstruction. The resident graph already
		# owns this complete geometry; do not retain a duplicate query per actor.
		_retire_actor_query(entry,str(actor.id))
		return current.geometry
	if not members.is_empty():
		# Identical bodies do not grant another group the same reservation access.
		stamp.append(members.duplicate())
		stamp.append(_envelope(space,world,actor,members,offsets))
	var record: Dictionary = entry.queries.get(actor.id,{})
	if record.is_empty() or record.stamp!=stamp:
		var old_charge: int = int(record.get("charge",0))
		entry.query_charge = int(entry.get("query_charge",0))-old_charge
		_query_charged -= old_charge
		# Static geometry is shared with the graph, not copied per identity.
		var charge: int = (source.occupancy.size()*256+16384)*(members.size()+1)+var_to_bytes(stamp).size()*8
		var query: RouteClearance = RouteClearance.new(space,world,actor,floor_id,members,offsets,true,source,current.geometry)
		record = {"stamp":stamp.duplicate(true),"query":query,"charge":charge}
		entry.queries[actor.id] = record
		entry.query_charge += int(record.charge)
		_query_charged += int(record.charge)
	return record.query

func actor_departed(id: String) -> void:
	for entry: Dictionary in _entries.values():
		_retire_actor_query(entry,id)

func _retire_actor_query(entry: Dictionary, id: String) -> void:
	var queries: Dictionary = entry.get("queries",{})
	var record: Dictionary = queries.get(id,{})
	if record.is_empty(): return
	var charge: int = int(record.charge)
	_query_charged -= charge
	entry.query_charge = int(entry.get("query_charge",0))-charge
	queries.erase(id)

# Complete inputs consumed by a single body's reservation checks. Actor/staff
# names that leave this ordered forbidden view identical do not change it.
# The caller compares live references; retained records own a deep signature.
func _reservation_stamp(space: HospitalSpace, graph: FloorNavigation, world: WorldState, floor_id: int, actor_id: String) -> Array:
	if space._route_queries.is_empty() or space._route_queries.back().world!=world:
		return _build_reservation_stamp(graph,world,floor_id,actor_id,space)
	var views: Dictionary = space.read_view(world,"reservation_stamps:"+str(graph.geometry.get_instance_id()),func()->Dictionary: return {})
	if int(views.get("revision",-1))!=space.reservation_revision:
		views.clear()
		views.revision = space.reservation_revision
	var actors: Dictionary = views.get_or_add("actors",{})
	if not actors.has(actor_id): actors[actor_id] = _build_reservation_stamp(graph,world,floor_id,actor_id,space)
	return actors[actor_id]

func _build_reservation_stamp(graph: FloorNavigation, world: WorldState, floor_id: int, actor_id: String, space: HospitalSpace) -> Array:
	var forbidden: Array = []
	for id: String in space.facility_reservation_ids(world,floor_id):
		var reservation: Dictionary = world.facts.adaptations[id]
		if not RouteClearance.reservation_allows(reservation,actor_id):
			forbidden.append([reservation.facility_id,RouteClearance.passage_regions(world,reservation)])
	return [graph.geometry.get_instance_id(),forbidden]

# Cache only the pure single-body A* result of this exact clearance query.
# Dynamic bodies, group overlays and complete transit are checked by Space.
func cached_floor_path(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, graph: FloorNavigation, query: RouteClearance, start: Vector2i, goal: Vector2i, cost_only: bool = false) -> Dictionary:
	var key: String = _graph_key(space,world,floor_id,actor,[],{})
	var entry: Dictionary = _entries.get(key,{})
	var record: Dictionary = entry.get("queries",{}).get(actor.id,{})
	if not entry.is_empty() and entry.graph==graph and query==graph.geometry:
		if not entry.has("structural_paths"): entry.structural_paths = {"charge":0}
		record = entry.structural_paths
	# Externally supplied graphs/queries remain valid computations but cannot
	# use a different resident record's allowance.
	if entry.is_empty() or entry.graph!=graph or record.is_empty() or (query!=graph.geometry and record.query!=query):
		space.query_counts.static_path_builds += 1
		return graph.find_path(start,goal,query,Callable(),[],[],false,cost_only)
	if not record.has("paths"): record.paths = {}
	var endpoints: Vector4i = Vector4i(start.x,start.y,goal.x,goal.y)
	if record.paths.has(endpoints) and (cost_only or not record.paths[endpoints].value.get("ok",false) or record.paths[endpoints].has("cells")):
		space.query_counts.static_path_hits += 1
		var saved: Dictionary = record.paths[endpoints]
		var result: Dictionary = saved.value.duplicate()
		if saved.has("cells") and not cost_only:
			result.cells = []
			for id: int in saved.cells:
				# Cached IDs are bounded floor cells; decode without a temporary vector.
				result.cells.append([id%FloorNavigation.SIDE,id/FloorNavigation.SIDE])
		return result
	space.query_counts.static_path_builds += 1
	var result: Dictionary = graph.find_path(start,goal,query,Callable(),[],[],false,cost_only)
	var saved: Dictionary = {"value":result.duplicate()}
	var charge: int = 512+var_to_bytes(result).size()*8
	if result.has("cells"):
		var cells: PackedInt32Array = PackedInt32Array()
		for cell: Array in result.cells: cells.append(int(cell[1])*FloorNavigation.SIDE+int(cell[0]))
		saved.value.erase("cells")
		saved.cells = cells
		charge += cells.size()*16
	# Replacing an earlier cost-only record must not charge its allowance twice.
	var previous_charge: int = int(record.paths.get(endpoints,{}).get("charge",0))
	charge -= previous_charge
	saved.charge = charge+previous_charge
	record.paths[endpoints] = saved
	record.charge += charge
	entry.query_charge = int(entry.get("query_charge",0))+charge
	_query_charged += charge
	return result

func travel_distance(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, start: Vector2i, goal: Vector2i, witness: bool = false) -> Dictionary:
	return _travel_distance(space,world,floor_id,actor,start,goal,witness,false)

# Region quotes ask for many goals from the same start or connector landing.
# Share exact distances only; actual movement still obtains its original path.
func forward_distance(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, start: Vector2i, goal: Vector2i, structural_only: bool = false, prepared_graph: FloorNavigation = null) -> Dictionary:
	return _travel_distance(space,world,floor_id,actor,start,goal,false,true,structural_only,prepared_graph)

# Different travellers can share a complete structural graph and destination.
# This cost-only field owns no route, actor permission or extra cache budget.
func reverse_structural_distance(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, start: Vector2i, goal: Vector2i, prepared_graph: FloorNavigation = null) -> Dictionary:
	return _travel_distance(space,world,floor_id,actor,start,goal,false,false,true,prepared_graph)

# Borrow only a resident, already-built field for one synchronous task loop.
# This does not prepare a field, retain a graph or create an extra allowance.
func ready_structural_field(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, root: Vector2i) -> Dictionary:
	if not space.in_dynamic_route_query(world): return {}
	# This performs the original complete current-source proof before exposing
	# any old field. A same-key graph can still describe a previous floor edit.
	var geometry: RouteClearance = cached_static_geometry(space,world,floor_id,actor)
	if geometry==null: return {}
	var key: String = _graph_key(space,world,floor_id,actor,[],{})
	var entry: Dictionary = _entries.get(key,{})
	if entry.is_empty(): return {}
	var destination: String = _distance_destination(space,world,floor_id,actor,root,root,true,true,[])
	var record: Dictionary = entry.get("estimates",{}).get(destination,{})
	if not record.get("ready",false) or record.get("stamp",[])!=[geometry.get_instance_id()]: return {}
	return {"ready":true,"distances":record.distances}

# Explicit preparation only. Ordinary quotes never promote themselves to a
# complete floor field, regardless of how often an endpoint is requested.
# Native jobs read only the captured masks and own each field's output.
# Install in request order under the original geometry identity.
func prepare_structural_fields(space: HospitalSpace, world: WorldState, actor_ids: Array) -> void:
	var requests: Array = []
	for actor_id: String in actor_ids:
		var actor: Dictionary = world.facts.actors[actor_id]
		requests.append({"actor_id":actor_id,"floor_id":int(actor.location.floor_id),"root":Vector2i(roundi(actor.location.cell[0]),roundi(actor.location.cell[1]))})
	prepare_structural_field_requests(space,world,requests)

# A real multi-goal caller can also name existing connector landing roots.
# The same graph/source/root identity owns each field; duplicates and already
# prepared roots are eliminated before invoking the native batch.
func prepare_structural_field_requests(space: HospitalSpace, world: WorldState, requests: Array) -> void:
	var inputs: Array = []
	var pending: Array = []
	var seen: Dictionary = {}
	for request: Dictionary in requests:
		var actor: Dictionary = world.facts.actors[request.actor_id]
		var floor_id: int = int(request.floor_id)
		var root: Vector2i = request.root
		var current: FloorNavigation = graph(space,world,floor_id,actor,[],{})
		var key: String = _graph_key(space,world,floor_id,actor,[],{})
		var entry: Dictionary = _entries.get(key,{})
		if entry.is_empty() or entry.graph!=current: continue
		var destination: String = _distance_destination(space,world,floor_id,actor,root,root,true,true,[])
		var stamp: Array = [current.geometry.get_instance_id()]
		var identity: Array = [key,destination,stamp]
		if seen.has(identity): continue
		seen[identity] = true
		var record: Dictionary = entry.get("estimates",{}).get(destination,{})
		if record.get("ready",false) and record.stamp==stamp:
			_publish_structural_field(space,world,actor,floor_id,root,record)
			continue
		inputs.append(current.structural_field_input(root))
		# Retain masks and identities, not a graph evicted by a later input.
		pending.append({"key":key,"geometry":stamp[0],"actor":actor,"floor_id":floor_id,"root":root})
	if inputs.is_empty(): return
	var batch: Dictionary = _calculate_structural_fields(inputs)
	if not batch.get("ok",false) or batch.get("fields",[]).size()!=pending.size():
		space.query_counts["native_field_batch_failures"] = int(space.query_counts.get("native_field_batch_failures",0))+1
		push_error("候诊静态距离批次失败："+str(batch.get("error","结果不完整")))
		return
	space.query_counts["native_field_batches"] = int(space.query_counts.get("native_field_batches",0))+1
	space.query_counts["native_field_requests"] = int(space.query_counts.get("native_field_requests",0))+inputs.size()
	space.query_counts["native_field_threads"] = maxi(int(space.query_counts.get("native_field_threads",0)),int(batch.threads_used))
	space.query_counts["native_field_thread_visits"] = int(space.query_counts.get("native_field_thread_visits",0))+int(batch.threads_used)
	for index: int in pending.size():
		var item: Dictionary = pending[index]
		var entry: Dictionary = _entries.get(item.key,{})
		if entry.is_empty() or entry.graph.geometry.get_instance_id()!=int(item.geometry): continue
		var field: Dictionary = {"ready":true,"distances":batch.fields[index],"successors":PackedInt32Array()}
		_travel_distance(space,world,int(item.floor_id),item.actor,item.root,item.root,false,true,true,entry.graph,field)
		var destination: String = _distance_destination(space,world,int(item.floor_id),item.actor,item.root,item.root,true,true,[])
		var record: Dictionary = entry.get("estimates",{}).get(destination,{})
		if record.get("ready",false) and record.get("stamp",[])==[int(item.geometry)]:
			_publish_structural_field(space,world,item.actor,int(item.floor_id),item.root,record)

func _calculate_structural_fields(inputs: Array) -> Dictionary:
	return PlatformArrivalMath.grid_structural_fields(inputs)

func _travel_distance(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, start: Vector2i, goal: Vector2i, witness: bool, forward: bool, structural_only: bool = false, prepared_graph: FloorNavigation = null, supplied_field: Dictionary = {}) -> Dictionary:
	# Only a structural query may pass its just-acquired graph. Permission-
	# dependent distance fields retain the original graph/clearance acquisition.
	# The supplied graph already passed the caller's current-source/body proof.
	if structural_only and supplied_field.is_empty() and prepared_graph!=null and not prepared_graph.has_prepared_structural_fields:
		return {"ready":false}
	var current: FloorNavigation = prepared_graph if structural_only and prepared_graph!=null else graph(space,world,floor_id,actor,[],{})
	var source: Dictionary = floor_source(space,world,floor_id)
	var key: String = _graph_key(space,world,floor_id,actor,[],{})
	if not _entries.has(key): return {"ready":false}
	var entry: Dictionary = _entries[key]
	if not entry.has("estimates"): entry.estimates = {}
	# A distance field depends on the body envelope and forbidden reservations,
	# not the traveller's identity when it grants no different exemption.
	var exemptions: Array = []
	if not structural_only:
		for reservation: Array in source.occupancy:
			if actor.id==reservation[1] or actor.id in reservation[2]: exemptions.append(reservation[0])
	var destination: String = _distance_destination(space,world,floor_id,actor,start,goal,forward,structural_only,exemptions)
	var stamp: Array = [current.geometry.get_instance_id()] if structural_only else _reservation_stamp(space,current,world,floor_id,actor.id)
	var record: Dictionary = entry.estimates.get(destination,{})
	if record.is_empty() or record.stamp!=stamp:
		if supplied_field.is_empty(): return {"ready":false}
		var old_charge: int = int(record.get("charge",0))
		entry.query_charge = int(entry.get("query_charge",0))-old_charge
		_query_charged -= old_charge
		record = {"stamp":stamp.duplicate(true),"ready":false,"charge":512+destination.length()*8+var_to_bytes(stamp).size()*8}
		entry.estimates[destination] = record
		entry.query_charge += int(record.charge)
		_query_charged += int(record.charge)
	# Reuse only an already prepared field. A miss falls back to the caller's
	# exact point-to-point route; repeated quotes must not start a whole-floor
	# traversal. Explicit preparation supplies the complete field below.
	if not record.ready and not supplied_field.is_empty():
		var query: RouteClearance = current.geometry if structural_only else RouteClearance.new(space,world,actor,floor_id,[],{},true,current.geometry.source,current.geometry)
		record.reason = "" if forward else (query.reason(goal) if FloorNavigation._inside(goal) else "目标超出96×96真实楼面")
		record.query = query
		var field: Dictionary = supplied_field
		record.native_batch = true
		if not field.get("ready",false):
			space.query_counts["distance_field_failures"] = int(space.query_counts.get("distance_field_failures",0))+1
			return {"ready":false}
		space.query_counts["distance_field_builds"] = int(space.query_counts.get("distance_field_builds",0))+1
		record.distances = field.distances
		record.successors = PackedInt32Array() if structural_only and not forward else field.successors
		record.ready = true
		if structural_only: current.has_prepared_structural_fields = true
		var charge: int = ((record.distances as PackedInt32Array).size()+(record.successors as PackedInt32Array).size())*16
		if forward: charge += source.occupancy.size()*256+16384
		record.charge += charge
		entry.query_charge = int(entry.get("query_charge",0))+charge
		_query_charged += charge
	if not record.ready: return {"ready":false}
	if supplied_field.is_empty() and record.get("native_batch",false):
		space.query_counts["native_field_hits"] = int(space.query_counts.get("native_field_hits",0))+1
	return field_distance_result(record,floor_id,start,goal,witness,forward)

# This existing point-cost owner belongs to one sealed real-candidate scope.
# Only references to installed immutable fields are added; no values are copied.
func structural_cost_view(space: HospitalSpace, world: WorldState) -> Dictionary:
	if not space.in_dynamic_route_query(world): return {}
	var owner: Dictionary = space.read_view(world,"point_floor_costs",func()->Dictionary:return {"revision":world.geometry_revision,"facts":world.facts,"actors":{},"prepared":{}})
	if int(owner.revision)!=world.geometry_revision or not is_same(owner.facts,world.facts):
		owner.revision = world.geometry_revision
		owner.facts = world.facts
		owner.actors.clear()
		owner.prepared.clear()
	return owner

func _publish_structural_field(space: HospitalSpace, world: WorldState, actor: Dictionary, floor_id: int, root: Vector2i, record: Dictionary) -> void:
	if get_script()!=load("res://game/building/navigation_cache.gd") or space.get_script()!=load("res://game/building/hospital_space.gd") or space.navigation.get_script()!=load("res://game/building/hospital_navigation.gd"): return
	if not space.in_dynamic_route_query(world) or actor.location.kind!="floor" or actor.get("posture","standing")!="standing" or actor.has("_convoy_size") or not is_same(actor,world.facts.actors.get(actor.id,{})): return
	var owner: Dictionary = structural_cost_view(space,world)
	owner.prepared.get_or_add(str(actor.id),{}).get_or_add(floor_id,{})[root] = record

# Shared with the original field lookup. Goal-first failures and zero legs
# retain exactly one implementation, including the complete failure schema.
func field_distance_result(record: Dictionary, floor_id: int, start: Vector2i, goal: Vector2i, witness: bool, forward: bool) -> Dictionary:
	if not FloorNavigation._inside(start) or not FloorNavigation._inside(goal):
		return {"ready":true,"ok":false,"reason":"目标超出96×96真实楼面"}
	if forward:
		# Leaving a reserved start is legal, entering that same reserved cell as
		# the goal is not. Retain the full query's goal-first reason and zero leg.
		var reason: String = record.query.reason(goal)
		if not reason.is_empty(): return {"ready":true,"ok":false,"reason":reason}
	if not str(record.reason).is_empty(): return {"ready":true,"ok":false,"reason":record.reason}
	var distance: int = record.distances[FloorNavigation._id(goal if forward else start)]
	var result: Dictionary = {"ready":true,"ok":distance>=0,"distance":distance,"reason":"" if distance>=0 else "真实身体无法到达目标"}
	if witness and result.ok:
		var path: Array = []
		var id: int = FloorNavigation._id(start)
		while id!=FloorNavigation._id(goal):
			id = record.successors[id]
			if id<0: return {"ready":false}
			var cell: Vector2i = FloorNavigation._cell(id)
			path.append({"kind":"floor","floor_id":floor_id,"cell":[cell.x,cell.y]})
		result.path = path
	return result

func _graph_key(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, members: Array, offsets: Dictionary, source_record: Dictionary = {}) -> String:
	if not members.is_empty() or not offsets.is_empty(): return str(floor_id)+":"+_envelope(space,world,actor,members,offsets)
	if space.in_dynamic_route_query(world):
		var view: Dictionary = space.read_view(world,"navigation_graph_keys",func()->Dictionary:return {})
		if view.get(-1,-1)!=world.geometry_revision:
			view.clear()
			view[-1] = world.geometry_revision
		var keys: Dictionary = view.get_or_add(actor.id,{})
		if not keys.has(floor_id): keys[floor_id] = _single_graph_key(space,world,floor_id,actor,source_record)
		return keys[floor_id]
	return _single_graph_key(space,world,floor_id,actor,source_record)

func _single_graph_key(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, record: Dictionary = {}) -> String:
	var signature: Vector2i = _traversal_signature(space,actor)
	# A door only expands beyond its built span. Every smaller request has
	# precisely the same openings, including each door's failure reason.
	if signature.y>1:
		if record.is_empty(): record = _source_record(space,world,floor_id)
		if not record.has("minimum_door_span"):
			var minimum: int = 0
			for door: Dictionary in record.static_source.layout.doors:
				minimum = int(door.span) if minimum==0 else mini(minimum,int(door.span))
			record.minimum_door_span = minimum
		if record.minimum_door_span==0 or signature.y<=int(record.minimum_door_span): signature.y = 1
	var resident_keys: Dictionary = _single_graph_keys.get_or_add(floor_id,{})
	if not resident_keys.has(signature):
		resident_keys[signature] = str(floor_id)+":"+JSON.stringify([[signature.x,signature.y,[0,0]]],"",true,true)
	return resident_keys[signature]

func _distance_destination(space: HospitalSpace, world: WorldState, floor_id: int, actor: Dictionary, start: Vector2i, goal: Vector2i, forward: bool, structural_only: bool, exemptions: Array) -> String:
	if structural_only and space.in_dynamic_route_query(world):
		# Permission-dependent consumers retain their complete live exemption key.
		# This view reuses only the original structural endpoint serialization.
		var view: Dictionary = space.read_view(world,"navigation_distance_keys",func()->Dictionary:return {})
		var roots: Dictionary = view.get_or_add(actor.id,{}).get_or_add(floor_id,{}).get_or_add(forward,{})
		var point: Vector2i = start if forward else goal
		if not roots.has(point): roots[point] = JSON.stringify(["from",start.x,start.y,true,[]]) if forward else JSON.stringify(["to",goal.x,goal.y,true,[]])
		return roots[point]
	if forward: return JSON.stringify(["from",start.x,start.y,structural_only,exemptions])
	return JSON.stringify(["to",goal.x,goal.y,true,[]]) if structural_only else JSON.stringify([goal.x,goal.y,exemptions])

func _envelope(space: HospitalSpace, world: WorldState, actor: Dictionary, members: Array, offsets: Dictionary) -> String:
	var shape: Array = _traversal_shape(space,actor,[0,0])
	if members.is_empty() and offsets.is_empty():
		var signature := Vector2i(int(shape[0]),int(shape[1]))
		if not _single_envelopes.has(signature): _single_envelopes[signature] = JSON.stringify([shape],"",true,true)
		return _single_envelopes[signature]
	var shapes: Array = [shape]
	for id: String in members:
		if id!=actor.id:
			shapes.append(_traversal_shape(space,world.facts.actors[id],offsets[id]))
	return JSON.stringify(shapes,"",true,true)

func _traversal_shape(space: HospitalSpace, actor: Dictionary, offset: Array) -> Array:
	var signature: Vector2i = _traversal_signature(space,actor)
	return [signature.x,signature.y,offset]

func _traversal_signature(space: HospitalSpace, actor: Dictionary) -> Vector2i:
	var width: float = space.passage_width(actor)
	return Vector2i(ceili(width/HospitalSpace.CELL_METERS),ceili((width+float(space.content.balance.door_safety_margin_m))/HospitalSpace.CELL_METERS))
