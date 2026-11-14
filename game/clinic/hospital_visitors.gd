class_name HospitalVisitors
extends RefCounted

var content: HospitalContent
var space: HospitalSpace
var waiting_scope: HospitalClinicWaitingScope
var waiting_life: WeakRef
var clinic: WeakRef
var _present_world: WorldState
var _present_records: Dictionary = {}
var _present_count: int = -1
var _present_groups: Dictionary = {}
var _present_observer: String = "visitor_lookup_"+str(get_instance_id())
var _ordered_stays: Array = []

func _init(database: HospitalContent, geometry: HospitalSpace) -> void:
	content = database
	space = geometry
	waiting_scope = HospitalClinicWaitingScope.new(geometry)

func ensure(world: WorldState) -> void:
	if not world.facts.has("visitors"):
		world.facts.visitors = {"requests":{},"stays":{},"next_scan_tick":0}

func admission(world: WorldState, visit: Dictionary, ward: Dictionary) -> void:
	ensure(world)
	if ward.get("companion_evaluated",false): return
	ward.companion_evaluated=true
	ward.companion_qualified=world.draw("arrival",10000)<roundi(float(content.balance.ward_care.companion_probability)*10000)
	ward.companion_actor_id=""
	ward.visitor_day=-1
	ward.visitor_intent=false
	ward.visitor_requested=false

func _daytime(world: WorldState) -> bool:
	return world.sim_tick%WorldState.TICKS_PER_DAY<_ticks(content.balance.schedule.shift_seconds)*2

func arrivals(world: WorldState) -> void:
	ensure(world)
	if world.sim_tick<int(world.facts.visitors.next_scan_tick): return
	world.facts.visitors.next_scan_tick=world.sim_tick+_ticks(content.balance.ward_care.visitor_request_scan_seconds)
	for visit_id: String in world.active_visit_ids():
		var visit: Dictionary=world.facts.visits[visit_id]
		var ward: Dictionary=_ward_stay(world,visit_id)
		if ward.is_empty() or not ward.has("admitted_tick") or visit.phase in ["leaving","departed","ward_referral"]: continue
		if not _daytime(world): continue
		var day: int=world.sim_tick/WorldState.TICKS_PER_DAY
		if int(ward.visitor_day)!=day:
			ward.visitor_day=day
			ward.visitor_intent=world.draw("arrival",10000)<roundi(float(content.balance.ward_care.ward_visit_probability)*10000)
			ward.visitor_requested=false
		if ward.companion_qualified and _role(world,visit_id,"companion").get("phase","outside")=="outside": _request(world,visit,"companion",str(day))
		if ward.visitor_intent and not ward.visitor_requested and bool(visit.get("visitor_consent",true)):
			if _role(world,visit_id,"ward_visit").is_empty():
				_request(world,visit,"ward_visit",str(day))
				ward.visitor_requested=true
	var ids: Array=world.facts.visitors.requests.keys()
	ids.sort()
	for id: String in ids:
		var request: Dictionary=world.facts.visitors.requests[id]
		var visit: Dictionary=world.facts.visits[request.visit_id]
		var ward: Dictionary=_ward_stay(world,visit.id)
		if ward.is_empty() or visit.phase in ["leaving","departed","ward_referral"] or not _daytime(world) or request.purpose=="ward_visit" and (not bool(visit.get("visitor_consent",true)) or request.window!=str(world.sim_tick/WorldState.TICKS_PER_DAY)):
			world.facts.visitors.requests.erase(id)
			continue
		if _admit(world,visit,request): world.facts.visitors.requests.erase(id)

func _request(world: WorldState, visit: Dictionary, purpose: String, window: String) -> void:
	var id: String=visit.id+":"+purpose
	var existing: Dictionary=world.facts.visitors.requests.get(id,{})
	if existing.is_empty() or existing.window!=window:
		world.facts.visitors.requests[id]={"id":id,"visit_id":visit.id,"purpose":purpose,"window":window,"request_tick":world.sim_tick}

func _role(world: WorldState, visit_id: String, purpose: String) -> Dictionary:
	for id: String in _visit_stays(world,visit_id):
		var stay: Dictionary = world.facts.visitors.stays[id]
		if stay.purpose==purpose: return stay
	return {}

func _admit(world: WorldState, visit: Dictionary, request: Dictionary) -> bool:
	var ward: Dictionary=_ward_stay(world,visit.id)
	if ward.is_empty(): return false
	var existing: Dictionary=_role(world,visit.id,str(request.purpose))
	if not existing.is_empty() and existing.phase!="outside": return false
	var original: String=str(ward.companion_actor_id) if request.purpose=="companion" else ""
	var patient: Dictionary=world.facts.actors[visit.actor_id]
	var entry: Dictionary=world.facts.entry
	var actor: Dictionary=world.facts.actors[original].duplicate(true) if not original.is_empty() else {"id":"relative_probe","name":str(patient.name)+("的陪同家属" if request.purpose=="companion" else "的探视家属"),"species_id":patient.species_id,"relative_of":visit.actor_id,"facing":0.0,"posture":"standing"}
	var floor_id: int=int(entry.floor_id)
	var origin: Vector2=ConvoyTrail.point(entry.cell)
	actor.location={"kind":"floor","floor_id":floor_id,"cell":entry.cell.duplicate(),"height_m":0.0}
	var clearance: RouteClearance=space.static_clearance(world,actor,floor_id)
	if not clearance.reason(Vector2i(origin)).is_empty() or not space._dynamic_clear(world,actor.id,floor_id,space.body_rectangle(actor)): return false
	# A structurally sealed entrance cannot admit a real body.
	if not BuildGeometry.DIRECTIONS.any(func(direction: Vector2i) -> bool: return clearance.sweep_reason(origin,origin+Vector2(direction)).is_empty()): return false
	var actor_id: String=original if not original.is_empty() else world.new_id("relative")
	actor.id=actor_id
	if not actor.has("personality_id"): actor.personality_id=content.catalog.patient_personalities[world.draw("personality",content.catalog.patient_personalities.size())].id
	world.put("actors",actor_id,actor)
	if request.purpose=="companion": ward.companion_actor_id=actor_id
	var id: String=str(existing.id) if not existing.is_empty() else world.new_id("visitor")
	var stay: Dictionary={"id":id,"visit_id":visit.id,"actor_id":actor_id,"purpose":request.purpose,"phase":"waiting","remaining_ticks":_ticks(content.balance.hospital_situations.ward_visit_seconds) if request.purpose=="ward_visit" else 0,"life_task":{},"return_ward_first":false,"yielding":false}
	world.facts.visitors.stays[id]=stay
	world.fact_record_changed("visitor_stays",id)
	space.sync_actor(world,actor_id)
	space.public_areas.changed(world)
	return true

func dispatch(world: WorldState) -> void:
	ensure(world)
	var life: HospitalWaitingLife = waiting_life.get_ref() if waiting_life!=null else null
	var check_needs: bool = life!=null and life.need_check_step(world)
	for request_id: String in world.facts.visitors.requests.keys():
		var request: Dictionary=world.facts.visitors.requests[request_id]
		var owner: Dictionary=world.facts.visits.get(str(request.visit_id),{})
		if owner.is_empty() or _terminal(owner,_ward_stay(world,str(request.visit_id))):
			world.facts.visitors.requests.erase(request_id)
	for id: String in _stay_ids(world):
		var stay: Dictionary=world.facts.visitors.stays[id]
		var visit: Dictionary=world.facts.visits[stay.visit_id]
		var actor: Dictionary=world.facts.actors[stay.actor_id]
		var ward: Dictionary=_ward_stay(world,visit.id)
		var terminal: bool=_terminal(visit,ward)
		if terminal:
			stay.remaining_ticks=0
			if stay.phase!="outside": stay.phase="leaving"
			stay.return_ward_first=false
		if stay.phase=="outside":
			if terminal: _retire(world,stay)
			continue
		if not stay.life_task.is_empty():
			_dispatch_life(world,stay,terminal)
			continue
		if stay.phase=="leaving":
			_depart(world,stay,terminal)
			continue
		if stay.purpose=="ward_visit" and not bool(visit.get("visitor_consent",true)):
			stay.phase="leaving"
			continue
		var away: bool=ward.phase in ["to_surgery","reserved","transfer","return_preop"]
		if stay.purpose=="companion" and not _daytime(world) and not away and _inside_ward(world,visit.actor_id,ward) and not stay.return_ward_first:
			stay.phase="leaving"
			continue
		if stay.purpose=="companion" and not stay.return_ward_first and _join_patient_lift(world,stay,visit): continue
		var medical: bool=_medical_work(world,ward)
		if stay.yielding and not medical:
			var yielding_move: Dictionary=world.facts.moves.get(actor.id,{})
			if stay.get("destination",{}).get("kind","")=="ward_outside" and yielding_move.get("visitor_stay_id","")==stay.id and not _cancel_optional_ground(world,actor.id): continue
			stay.yielding=false
		if medical: stay.yielding=true
		if check_needs and stay.purpose=="companion" and stay.phase=="visiting" and not away and not stay.return_ward_first and not stay.yielding and not world.facts.moves.has(actor.id):
			var purpose: String = life.roll_need(world)
			if not purpose.is_empty():
				_begin_life(world,stay,purpose)
				continue
		var surgery_site: String="" if stay.return_ward_first else _surgery_site(world,ward)
		var target_kind: String="ward_outside" if surgery_site.is_empty() else "surgery_outside"
		var target_facility: String=str(ward.bed_id) if surgery_site.is_empty() else surgery_site
		var target: Dictionary={}
		var destination: Dictionary=stay.get("destination",{})
		var route_failed: bool=not space.movement_failure(world,actor.id).is_empty()
		var waiting_near_patient: bool=destination.get("kind","")==target_kind and destination.get("facility_id","")==target_facility and not route_failed
		if not stay.yielding and (not away or stay.return_ward_first) and surgery_site.is_empty():
			var ward_kind: String="ward_return" if stay.return_ward_first else "ward"
			if destination.get("kind","")==ward_kind and destination.get("facility_id","")==ward.bed_id and not route_failed:
				target=destination
			elif not waiting_near_patient or (not world.facts.moves.has(actor.id) and world.sim_tick%_ticks(content.balance.ward_care.visitor_request_scan_seconds)==0):
				target=_bedside(world,actor.id,ward)
			if not target.is_empty():
				target_kind=ward_kind
				target_facility=str(ward.bed_id)
		if target.is_empty():
			target=destination if waiting_near_patient else _outside_point(world,stay,target_facility)
		if target.is_empty():
			stay.waiting_reason="等待通往手术室外的合法站位" if target_kind=="surgery_outside" else "等待通往病房附近的合法站位"
			var movement: Dictionary=world.facts.moves.get(actor.id,{})
			if movement.get("visitor_stay_id","")==stay.id and not _cancel_optional_ground(world,actor.id): continue
			stay.erase("destination")
			stay.phase="waiting"
			continue
		if _travel(world,stay,target,target_kind,target_facility):
			stay.phase="visiting" if target_kind in ["ward","ward_return"] and not away else "waiting"
			stay.waiting_reason="在手术室外等待患者" if target_kind=="surgery_outside" else "在病房附近等待进房" if target_kind=="ward_outside" else ""
			if stay.return_ward_first and not stay.yielding and _inside_ward(world,actor.id,ward):
				stay.return_ward_first=false
				stay.phase="waiting"
		else: stay.phase="walking"

func _terminal(visit: Dictionary, ward: Dictionary) -> bool:
	return ward.is_empty() or visit.get("phase","") in ["leaving","departed","ward_referral"]

func _surgery_site(world: WorldState, ward: Dictionary) -> String:
	if not ward.phase in ["to_surgery","reserved"]: return ""
	var preparation: Dictionary=world.facts.preparations.get(str(ward.visit_id),{})
	var attempt: Dictionary=world.facts.attempts.get(str(ward.attempt_id),{})
	return str(preparation.get("facility_id",attempt.get("facility_id","")))

func _outside_point(world: WorldState, stay: Dictionary, facility_id: String) -> Dictionary:
	if not world.facts.facilities.has(facility_id): return {}
	var avoid: Rect2
	var floor_id: int=int(world.facts.facilities[facility_id].floor_id)
	for id: String in _visit_stays(world,str(stay.visit_id)):
		if id==stay.id: continue
		var other: Dictionary=world.facts.visitors.stays[id]
		var destination: Dictionary=other.get("destination",{})
		if int(destination.get("floor_id",-1))!=floor_id or not destination.has("cell") or not other.life_task.is_empty(): continue
		avoid=space._actor_rect(world.facts.actors[other.actor_id],Vector2(float(destination.cell[0]),float(destination.cell[1])))
	return waiting_scope.point(world,stay.actor_id,facility_id,avoid)

# A companion finishes an active life/safe-release action before dispatch
# reaches this handoff. Companions on the same floor can share the next ride.
func _join_patient_lift(world: WorldState, stay: Dictionary, visit: Dictionary) -> bool:
	var patient: Dictionary=world.facts.actors.get(visit.get("actor_id",""),{})
	if patient.get("location",{}).get("kind")!="floor": return false
	var companion_location: Dictionary=world.facts.actors[stay.actor_id].location
	if companion_location.kind!="floor" or int(companion_location.floor_id)!=int(patient.location.floor_id): return false
	var journey: Dictionary=world.facts.moves.get(patient.get("id",""),{})
	if journey.is_empty():
		journey = world.facts.moves.get(space.movement._member_owner(world,str(patient.get("id",""))),{})
	if journey.is_empty(): return false
	var trip: Dictionary=HospitalTransit.journey(journey)
	if trip.is_empty() or int(trip.from)!=int(patient.location.floor_id): return false
	var connection: Dictionary=world.facts.connectors.get(trip.connector_id,{})
	if connection.is_empty() or content.definition("vertical_connectors",connection.definition_id).kind!="lift": return false
	var own: Dictionary=world.facts.moves.get(stay.actor_id,{})
	var own_trip: Dictionary=HospitalTransit.journey(own)
	if own_trip==trip and own.get("visitor_stay_id","")==stay.id: return true
	var cell: Array=journey.target_cell if int(journey.target_floor)==int(trip.to) else connection.anchor
	_travel(world,stay,{"floor_id":int(trip.to),"cell":cell.duplicate()},"companion_transit","",trip)
	stay.waiting_reason="沿真实路线与患者会合候梯"
	return true

func _cancel_optional_ground(world: WorldState, actor_id: String) -> bool:
	var movement: Dictionary=world.facts.moves.get(actor_id,{})
	if movement.has("detour") or movement.has("local_move") or movement.has("convoy") or movement.get("members",[actor_id])!=[actor_id]: return false
	return space.cancel_ground_move(world,actor_id)

# A family journey owns only its own optional ground movement. Transit,
# convoys and local safety detours finish before a destination can change.
func _travel(world: WorldState, stay: Dictionary, target: Dictionary, kind: String, facility_id: String = "", ride: Dictionary = {}) -> bool:
	var actor_id: String=str(stay.actor_id)
	var movement: Dictionary=world.facts.moves.get(actor_id,{})
	if not movement.is_empty():
		if movement.get("passage_clearance",false) and kind in ["ward_outside","surgery_outside"]:
			if waiting_scope.allows(world,actor_id,facility_id,int(movement.target_floor),movement.target_cell):
				stay.destination={"kind":kind,"facility_id":facility_id,"floor_id":int(movement.target_floor),"cell":movement.target_cell.duplicate()}
			return false
		if movement.get("visitor_stay_id","")!=stay.id: return false
		if int(movement.target_floor)==int(target.floor_id) and movement.target_cell==target.cell and (ride.is_empty() or movement.get("route_filter",{}).get("ride",{})==ride):
			stay.destination={"kind":kind,"facility_id":facility_id,"floor_id":int(target.floor_id),"cell":target.cell.duplicate()}
			return false
		if not _cancel_optional_ground(world,actor_id): return false
	stay.destination={"kind":kind,"facility_id":facility_id,"floor_id":int(target.floor_id),"cell":target.cell.duplicate()}
	if space.at(world,actor_id,int(target.floor_id),target.cell): return true
	stay.waiting_reason=space.request_move(world,actor_id,int(target.floor_id),target.cell)
	var accepted: Dictionary=world.facts.moves.get(actor_id,{})
	if stay.waiting_reason.is_empty() and not accepted.is_empty():
		accepted.visitor_stay_id=stay.id
		if not ride.is_empty(): accepted.route_filter = {"ride":ride.duplicate()}
	return false

func advance(world: WorldState) -> void:
	for id: String in _stay_ids(world):
		var stay: Dictionary=world.facts.visitors.stays[id]
		if not stay.life_task.is_empty():
			if waiting_life!=null and waiting_life.get_ref()!=null and stay.life_task.phase in ["using","fallback"]:
				waiting_life.get_ref().advance_actor_need(world,stay.actor_id,stay.life_task)
			continue
		if stay.phase in ["outside","leaving"]: continue
		var ward: Dictionary=_ward_stay(world,stay.visit_id)
		var visit: Dictionary=world.facts.visits[stay.visit_id]
		if _terminal(visit,ward): continue
		if stay.purpose=="companion":
			if ward.get("companion_actor_id","")==stay.actor_id and not ward.has("companion_ward_entry_tick") and _inside_ward(world,stay.actor_id,ward):
				ward.companion_ward_entry_tick=world.sim_tick
				world.fact_record_changed("ward_stays",str(ward.id))
			continue
		if stay.yielding or ward.phase in ["to_surgery","reserved","transfer","return_preop"] or _medical_work(world,ward) or not _inside_ward(world,visit.actor_id,ward) or not _inside_ward(world,stay.actor_id,ward): continue
		stay.remaining_ticks=maxi(0,int(stay.remaining_ticks)-1)
		if stay.remaining_ticks==0: stay.phase="leaving"

func _medical_work(world: WorldState, ward: Dictionary) -> bool:
	var records: Dictionary = world.facts.sessions
	var owner: HospitalClinic = clinic.get_ref() if clinic!=null else null
	var ids: Array = owner._clinical_owners(world,"sessions").visits.get(str(ward.visit_id),[]) if owner!=null else records.keys()
	var bed: Dictionary = world.facts.facilities[ward.bed_id]
	for id: String in ids:
		var session: Dictionary = records[id]
		if session.visit_id!=ward.visit_id: continue
		var facility: Dictionary = world.facts.facilities[session.facility_id]
		if session.kind in ["care","outpatient"] and int(facility.floor_id)==int(bed.floor_id) and facility.get("room_id","")==bed.get("room_id",""): return true
	# Clinical dispatch follows family dispatch. A request from the previous
	# boundary is the live handoff until the caller renews it or starts work.
	# An unfinished future care task alone never excludes family from a room.
	for id: String in _visit_stays(world,str(ward.visit_id)):
		var stay: Dictionary = world.facts.visitors.stays[id]
		if stay.get("yielding",false) and int(stay.get("yield_requested_tick",-2))>=world.sim_tick-1: return true
	return false

func _inside_ward(world: WorldState, actor_id: String, ward: Dictionary) -> bool:
	var bed: Dictionary=world.facts.facilities[ward.bed_id]
	var actor: Dictionary=world.facts.actors[actor_id]
	return actor.location.kind=="floor" and int(actor.location.floor_id)==int(bed.floor_id) and space.room_contains(world.facts.rooms[bed.room_id],space.body_rectangle(actor))

func _overlaps_ward(world: WorldState, actor_id: String, ward: Dictionary) -> bool:
	var bed: Dictionary=world.facts.facilities[ward.bed_id]
	var actor: Dictionary=world.facts.actors[actor_id]
	if actor.location.kind!="floor" or int(actor.location.floor_id)!=int(bed.floor_id): return false
	var room: Dictionary=world.facts.rooms[bed.room_id]
	var body: Rect2=space.body_rectangle(actor)
	if not room.has("cells"): return body.intersects(Rect2(float(room.origin[0]),float(room.origin[1]),float(room.size[0]),float(room.size[1])),false)
	for cell: Array in room.cells:
		if body.intersects(Rect2(float(cell[0]),float(cell[1]),1,1),false): return true
	return false

func yield_for_care(world: WorldState, visit_id: String) -> bool:
	var ward: Dictionary=_ward_stay(world,visit_id)
	if ward.is_empty(): return true
	var clear: bool=true
	for id: String in _visit_stays(world,visit_id):
		var stay: Dictionary = world.facts.visitors.stays[id]
		if stay.phase=="outside": continue
		if _overlaps_ward(world,stay.actor_id,ward): clear=false
		if stay.phase=="leaving": continue
		stay.yielding=true
		stay.yield_requested_tick=world.sim_tick
		if not stay.life_task.is_empty(): continue
		# A body already outside may still own an inbound room journey. Change
		# that optional ground destination before medical work starts; transit
		# and safety segments remain with movement's existing owner.
		var point: Dictionary=stay.get("destination",{})
		if point.get("kind","")!="ward_outside" or point.get("facility_id","")!=ward.bed_id or not space.movement_failure(world,stay.actor_id).is_empty():
			point=_outside_point(world,stay,str(ward.bed_id))
		if not point.is_empty(): _travel(world,stay,point,"ward_outside",str(ward.bed_id))
	return clear

func _depart(world: WorldState, stay: Dictionary, terminal: bool) -> void:
	var actor: Dictionary=world.facts.actors[stay.actor_id]
	if actor.location.kind=="outside":
		if terminal or stay.purpose=="ward_visit": _retire(world,stay)
		else: stay.phase="outside"
		return
	var exit: Array=space.exit_cell(world,actor)
	if space.at(world,actor.id,1,exit):
		if not _cancel_optional_ground(world,actor.id): return
		actor.location={"kind":"outside"}
		space.sync_actor(world,actor.id)
		if terminal or stay.purpose=="ward_visit": _retire(world,stay)
		else: stay.phase="outside"
	else: _travel(world,stay,{"floor_id":1,"cell":exit},"exit")

func _retire(world: WorldState, stay: Dictionary) -> void:
	if not space.forget_actor(world,str(stay.actor_id)): return
	var ward: Dictionary=_ward_stay(world,stay.visit_id)
	if not ward.is_empty() and str(ward.get("companion_actor_id",""))==str(stay.actor_id):
		ward.companion_actor_id=""
		ward.erase("companion_ward_entry_tick")
		world.fact_record_changed("ward_stays",str(ward.id))
	world.facts.visitors.stays.erase(stay.id)
	world.erase("actors",stay.actor_id)
	world.fact_record_changed("visitor_stays",str(stay.id))
	space.public_areas.changed(world)

func _begin_life(world: WorldState, stay: Dictionary, purpose: String) -> void:
	stay.life_task={"id":stay.id+":life:"+str(world.sim_tick),"owner_kind":"visitor","actor_id":stay.actor_id,"purpose":purpose,"public_purpose":purpose,"phase":"seek","facility_id":"","area":{},"arrived_tick":-1,"remaining_ticks":0,"queued_ticks":0,"started_tick":world.sim_tick,"mode":"auto","return_to":{},"return_area":{},"scene_id":""}
	stay.return_ward_first=true
	stay.erase("destination")
	space.public_areas.changed(world)

func _dispatch_life(world: WorldState, stay: Dictionary, terminal: bool = false) -> void:
	if waiting_life==null or waiting_life.get_ref()==null: return
	var need: Dictionary=stay.life_task
	var cancelled_pending: bool=terminal and need.phase!="using" and not need.has("use_started_tick") and not need.has("completed_tick")
	if cancelled_pending:
		# A planned facility is not a held service. Finish real transit/safety
		# first, then hand this same body to departure without an extra stop.
		if not _cancel_optional_ground(world,stay.actor_id): return
		need.phase="returning"
	elif terminal and not need.phase in ["using","returning"]:
		if not _cancel_optional_ground(world,stay.actor_id): return
		need.phase="returning"
	if need.phase=="returning":
		if not cancelled_pending and not waiting_life.get_ref().finish_actor_need(world,stay.actor_id,need): return
		waiting_life.get_ref().toilets.leave(world,stay.actor_id)
		space.public_areas.leave_queue(world,need)
		stay.life_task={}
		space.public_areas.changed(world)
		return
	waiting_life.get_ref().dispatch_actor_need(world,stay.actor_id,need)

func _bedside(world: WorldState, actor_id: String, stay: Dictionary) -> Dictionary:
	space.begin_route_query(world,{},space.nominal_query(world))
	var result: Dictionary = _bedside_in_query(world,actor_id,stay)
	space.end_route_query()
	return result

func _bedside_in_query(world: WorldState, actor_id: String, stay: Dictionary) -> Dictionary:
	var bed: Dictionary=space.facility_layout(world,stay.bed_id)
	var ward: Dictionary=world.facts.rooms[bed.room_id]
	var actor: Dictionary=world.facts.actors[actor_id]
	var forbidden: Array[Rect2] = []
	for facility_id: String in space.room_use.facilities(world,ward.id,["core:EQ05"]):
		var layout: Dictionary = space.facility_layout(world,facility_id)
		for post: Array in layout.operator_cells+[layout.patient_cell]:
			forbidden.append(Rect2(float(post[0]),float(post[1]),1,1).grow(1.0))
	for door: Dictionary in HospitalSpace.floor_layout(world,int(bed.floor_id)).doors:
		if door.get("room_id","")!=ward.id: continue
		var span: int = int(door.span)
		forbidden.append(space._door_rect(door,span).grow(1.0))
	# Selection is read-only. Other families' current destinations are choice
	# hints, not reservations; collect them once without publishing any claim.
	for other: Dictionary in world.facts.visitors.stays.values():
		if other.actor_id==actor_id or not other.life_task.is_empty(): continue
		var movement: Dictionary = world.facts.moves.get(str(other.actor_id),{})
		if movement.get("visitor_stay_id","")!=other.id or int(movement.get("target_floor",-1))!=int(bed.floor_id): continue
		forbidden.append(space._actor_rect(world.facts.actors[other.actor_id],ConvoyTrail.point(movement.target_cell)))
	for y: int in range(int(ward.origin[1]),int(ward.origin[1])+int(ward.size[1])):
		for x: int in range(int(ward.origin[0]),int(ward.origin[0])+int(ward.size[0])):
			var point: Array=[x,y]
			var body: Rect2=space._actor_rect(actor,Vector2(x,y))
			if not space.room_contains(ward,body) or not _point_clear(world,actor_id,int(bed.floor_id),point): continue
			var blocked: bool=false
			for rect: Rect2 in forbidden:
				if body.intersects(rect,false): blocked=true; break
			if not blocked and space.can_reach(world,actor_id,int(bed.floor_id),point): return {"floor_id":int(bed.floor_id),"cell":point}
	return {}

func _point_clear(world: WorldState, actor_id: String, floor_id: int, cell: Array) -> bool:
	var actor: Dictionary = world.facts.actors[actor_id]
	return space.static_reason(world,actor,floor_id,Vector2i(int(cell[0]),int(cell[1]))).is_empty() and space._dynamic_clear(world,actor_id,floor_id,space._actor_rect(actor,Vector2(float(cell[0]),float(cell[1]))))

func _ward_stay(world: WorldState, visit_id: String) -> Dictionary:
	return world.ward_stay_for_visit(visit_id)

func _visit_stays(world: WorldState, visit_id: String) -> Array:
	var records: Dictionary = world.facts.visitors.stays
	var changed: Array = world.pending_fact_ids(_present_observer,"visitor_stays",records,self)
	if _present_world!=world or not is_same(_present_records,records) or _present_count!=records.size() or not changed.is_empty():
		_present_world = world
		_present_records = records
		_present_count = records.size()
		_present_groups.clear()
		for id: String in records:
			var owner: String = str(records[id].visit_id)
			if not _present_groups.has(owner): _present_groups[owner] = []
			_present_groups[owner].append(id)
		_ordered_stays = records.keys()
		_ordered_stays.sort()
	return _present_groups.get(visit_id,[])

func _stay_ids(world: WorldState) -> Array:
	_visit_stays(world,"")
	return _ordered_stays.duplicate()

func _ticks(seconds: Variant) -> int:
	return ceili(float(seconds)/WorldState.TICK_SECONDS)

func validate(world: WorldState) -> String:
	if not world.facts.has("visitors"):
		return ""
	var state: Variant = world.facts.visitors
	if not state is Dictionary or not state.get("requests") is Dictionary or not state.get("stays") is Dictionary or not WorldState._natural(state.get("next_scan_tick",-1)):
		return "家属请求与在院事实结构无效"
	var visits: Dictionary = {}
	var actors: Dictionary = {}
	for id: String in state.stays:
		var stay: Variant = state.stays[id]
		if not stay is Dictionary or stay.get("id")!=id or not world.facts.actors.has(stay.get("actor_id","")) or not world.facts.visits.has(stay.get("visit_id","")) or visits.has(str(stay.visit_id)+":"+str(stay.get("purpose",""))):
			return "同次就诊的家属身份或实际在院占用无效"
		if not stay.get("phase","") in ["waiting","walking","visiting","leaving","outside"] or not WorldState._natural(stay.get("remaining_ticks",-1)):
			return "家属实际阶段或剩余探视时间无效"
		if not stay.get("purpose","") in ["companion","ward_visit"] or actors.has(stay.actor_id) or world.facts.staff.has(stay.actor_id): return "家属角色或本人身份互斥无效"
		actors[stay.actor_id]=true
		if not stay.get("life_task") is Dictionary or not stay.get("return_ward_first") is bool or not stay.get("yielding") is bool: return "家属生活交接或医疗让位事实无效"
		if stay.has("yield_requested_tick") and (not WorldState._natural(stay.yield_requested_tick) or int(stay.yield_requested_tick)>world.sim_tick): return "家属医疗请求时刻无效"
		if stay.purpose=="ward_visit" and (not stay.life_task.is_empty() or int(stay.remaining_ticks)>_ticks(content.balance.hospital_situations.ward_visit_seconds)): return "探视家属不能产生生活需求或扩大有效时长"
		if not stay.life_task.is_empty():
			var task: Dictionary=stay.life_task
			if task.get("owner_kind","")!="visitor" or task.get("actor_id","")!=stay.actor_id or not task.get("purpose","") in ["water","toilet"] or not task.get("phase","") in ["seek","area_travel","local_wait","local_travel","using","returning"] or not WorldState._natural(task.get("remaining_ticks",-1)): return "陪同家属生活服务事实无效"
			if task.phase=="using" and not world.facts.facilities.has(task.get("facility_id","")): return "陪同家属正在使用的生活设施不存在"
		if not stay.get("destination",{}) is Dictionary: return "家属实际行程目标无效"
		visits[str(stay.visit_id)+":"+str(stay.purpose)] = true
	for id: String in state.requests:
		var request: Variant = state.requests[id]
		if not request is Dictionary or request.get("id")!=id or not world.facts.visits.has(request.get("visit_id","")) or not request.get("purpose","") in ["companion","ward_visit"] or not WorldState._natural(request.get("request_tick",-1)):
			return "院外家属请求引用无效"
	return ""
