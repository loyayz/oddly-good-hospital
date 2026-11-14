extends "res://tests/acceptance/floor_guidance.gd"
func _overlap(x: Dictionary, actor_id: String) -> bool:
	var a: Dictionary=x.world.facts.actors[actor_id]
	if a.location.kind!="floor":return false
	var r: Rect2=x.space._actor_rect(a,Vector2(float(a.location.cell[0]),float(a.location.cell[1])))
	for id: String in x.world.facts.actors:
		if id==actor_id:continue
		var b: Dictionary=x.world.facts.actors[id]
		if b.location.kind!="floor" or b.location.floor_id!=a.location.floor_id:continue
		if r.intersects(x.space._actor_rect(b,Vector2(float(b.location.cell[0]),float(b.location.cell[1]))),false):return true
	return false
func run_prototype(content: HospitalContent) -> Dictionary:
	_content=content
	var cases: Array=[_crowded_approach(),_crowded_approach(true),_crowded_approach(false,true),_reflow_presence(),_fixed_leg(),_large_no_room_no_number(),_life_rejoin()]
	return {"passed":not cases.any(func(row: Dictionary)->bool:return not row.ok),"cases":cases}
func _crowded_approach(constrained: bool=false, large: bool=false) -> Dictionary:
	var x: Dictionary=_base(true);var visits: Array=[]
	var count: int=8 if constrained else 4
	if constrained:
		_facility(x,"guide","core:SE01",[47,70])
		HospitalFactory._add_room(x.world,{"id":"queue_wall","type":"core:gp","anchor":[46,78],"size":[10,12],"door":{"definition_id":"core:DR04","offset":3}},_content)
		x.world.touch()
	for i: int in count:visits.append(_visit(x,"crowd_"+str(i),[33+i*2,94]))
	if large:
		var big: Dictionary=visits[0]
		var actor: Dictionary=x.world.facts.actors[big.actor_id]
		actor.location.cell=[35,89]
		for i: int in range(1,visits.size()): x.world.facts.actors[visits[i].actor_id].location.cell=[40+i*2,94]
		for binding: Dictionary in _content.catalog.treatment_bindings:
			var probe: Dictionary=actor.duplicate(true)
			probe.species_id=binding.species_id;probe.body_binding_id=binding.id
			if x.space.clearance(probe)!=3 or float(x.space.body(probe).height_m)>6.5:continue
			actor.species_id=binding.species_id;actor.body_binding_id=binding.id
			big.binding_id=binding.id;big.disease_id=binding.disease_id;big.requested_plan_id="core:P_"+str(binding.disease_id).get_slice(":",1)+"_COMMON"
			break
		x.world.touch()
	var admitted: Dictionary={};var completed: Dictionary={};var no_overlap: bool=true;var actual_queue: bool=true
	for tick: int in 1800:
		var before_cells: Dictionary={}
		for visit: Dictionary in visits:before_cells[visit.id]=x.world.facts.actors[visit.actor_id].location.cell.duplicate()
		_step(x, constrained)
		for visit: Dictionary in visits:
			var s: Dictionary=x.g.state(x.world,visit.id)
			no_overlap=no_overlap and not _overlap(x,visit.actor_id)
			if s.has("queue_seq") and not admitted.has(visit.id):
				admitted[visit.id]=int(s.queue_seq)
				actual_queue=actual_queue and Vector2(before_cells[visit.id][0],before_cells[visit.id][1]).distance_to(Vector2(s.queue_cell[0],s.queue_cell[1]))<0.001
			if not s.receipts.is_empty():completed[visit.id]=int(s.receipts[0].completed_tick)
		if completed.size()==count:break
	var fair: bool=admitted.size()==count and completed.size()==count
	for a: String in admitted:
		for b: String in admitted:
			if admitted[a]<admitted[b] and completed.has(a) and completed.has(b):fair=fair and completed[a]<completed[b]
	var result={"actors":x.world.facts.actors.duplicate(true),"moves":x.world.facts.moves.duplicate(true),"queue_states":x.world.facts.floor_guidance.visits.duplicate(true),"case":"mixed_body_arrivals" if large else "eight_full_queue_arrivals" if constrained else "four_real_arrivals","ok":fair and actual_queue and no_overlap and x.world.validate(_content).is_empty(),"admitted":admitted,"completed":completed,"arrival_order_preserved":fair,"actual_queue":actual_queue,"no_overlap":no_overlap,"validation":x.world.validate(_content)}
	_dispose(x);return result

func _large_approach() -> Dictionary:
	var x: Dictionary=_base(true)
	var visit: Dictionary=_visit(x,"large",[35,89])
	var actor: Dictionary=x.world.facts.actors[visit.actor_id]
	var chosen: bool=false
	for binding: Dictionary in _content.catalog.treatment_bindings:
		var probe: Dictionary=actor.duplicate(true)
		probe.species_id=binding.species_id;probe.body_binding_id=binding.id
		if x.space.clearance(probe)!=3 or float(x.space.body(probe).height_m)>6.5:continue
		actor.species_id=binding.species_id;actor.body_binding_id=binding.id
		visit.binding_id=binding.id;visit.disease_id=binding.disease_id;visit.requested_plan_id="core:P_"+str(binding.disease_id).get_slice(":",1)+"_COMMON"
		chosen=true;break
	x.world.touch()
	var input_error: String=x.world.validate(_content)
	var no_overlap: bool=true;var ready: bool=false
	for tick: int in 1600:
		_step(x)
		no_overlap=no_overlap and not _overlap(x,visit.actor_id)
		if x.g.state(x.world,visit.id).phase=="ready":ready=true;break
	var result: Dictionary={"case":"large_body_actual_service","ok":chosen and input_error.is_empty() and ready and no_overlap and x.world.validate(_content).is_empty(),"chosen":chosen,"input_validation":input_error,"no_overlap":no_overlap,"ready":ready,"actor":actor.duplicate(true),"state":x.g.state(x.world,visit.id).duplicate(true),"validation":x.world.validate(_content)}
	_dispose(x);return result

func _make_large(x: Dictionary, visit: Dictionary) -> bool:
	var actor: Dictionary=x.world.facts.actors[visit.actor_id]
	for binding: Dictionary in _content.catalog.treatment_bindings:
		var probe: Dictionary=actor.duplicate(true);probe.species_id=binding.species_id;probe.body_binding_id=binding.id
		if x.space.clearance(probe)!=3 or float(x.space.body(probe).height_m)>6.5:continue
		actor.species_id=binding.species_id;actor.body_binding_id=binding.id
		visit.binding_id=binding.id;visit.disease_id=binding.disease_id;visit.requested_plan_id="core:P_"+str(binding.disease_id).get_slice(":",1)+"_COMMON"
		x.world.touch();return true
	return false

func _reflow_presence() -> Dictionary:
	var x: Dictionary = _base(true)
	var visits: Array = []
	for i: int in 8:
		visits.append(_visit(x,"member_"+str(i),[33+i*2,94]))
	var settled: Array = []
	for tick: int in 800:
		_step(x)
		settled.clear()
		for visit: Dictionary in visits:
			var row: Dictionary = x.g.state(x.world,visit.id)
			if row.get("phase","")=="desk_queue" and _actual_queue_admission(x,visit,row):
				settled.append(visit)
		if settled.size()>=3: break
	var snapshots: Dictionary = {}
	for visit: Dictionary in settled:
		snapshots[visit.id] = _member_snapshot(x,visit)
	var big: Dictionary = _visit(x,"incoming_large",[35,89])
	var chosen: bool = _make_large(x,big)
	x.g.advance_waiting(x.world,big,x.world.facts.tickets[big.ticket_id])
	var unchanged: bool = settled.size()>=3
	for visit: Dictionary in settled:
		unchanged = unchanged and snapshots[visit.id]==_member_snapshot(x,visit)
	var pending_kept: bool = false
	if not settled.is_empty():
		var visit: Dictionary = settled.front()
		x.g.pause_for_need(x.world,visit)
		x.g._observe_queue_departure(x.world,visit,x.g.state(x.world,visit.id))
		pending_kept = not x.g.state(x.world,visit.id).queue_attending and snapshots[visit.id]==_member_snapshot(x,visit)
	var no_number: bool = not x.g.state(x.world,big.id).has("queue_seq")
	var result: Dictionary = {"case":"remote_large_seek_does_not_reflow_actual_members","ok":chosen and unchanged and pending_kept and no_number and x.world.validate(_content).is_empty(),"settled":settled.size(),"unchanged":unchanged,"pending_kept":pending_kept,"no_remote_number":no_number}
	_dispose(x)
	return result

func _member_snapshot(x: Dictionary, visit: Dictionary) -> Array:
	var row: Dictionary = x.g.state(x.world,visit.id)
	return [row.queue_seq,row.queue_cell.duplicate(),x.world.facts.actors[visit.actor_id].location.cell.duplicate(),x.g._queue_point(x.world,visit.actor_id,"guide"),x.world.facts.floor_guidance.desks.guide.queue.find(visit.id)]

func _fixed_leg() -> Dictionary:
	var x: Dictionary = _base(true)
	# The distant patient starts first. A nearer arrival changes the tail
	# while the first guidance-owned walk is still in progress.
	var remote: Dictionary = _visit(x,"remote",[33,94])
	var near: Dictionary = {}
	var original: Dictionary = {}
	var changed: bool = false
	var preserved: bool = true
	var reached: bool = false
	for tick: int in 1000:
		_step(x)
		var row: Dictionary = x.g.state(x.world,remote.id)
		var move: Dictionary = x.world.facts.moves.get(remote.actor_id,{})
		if original.is_empty():
			if not move.has("floor_guidance_key") or row.get("desk_id","")!="guide": continue
			original = {"target":move.target_cell.duplicate(),"sequence":move.request_sequence,"tail":x.g._queue_point(x.world,remote.actor_id,"guide").cell.duplicate()}
			near = _visit(x,"near",[49,85])
		elif move.get("request_sequence",-1)==original.sequence:
			if x.g.state(x.world,near.id).has("queue_seq") and x.g._queue_point(x.world,remote.actor_id,"guide").cell!=original.tail: changed = true
			preserved = preserved and move.target_cell==original.target and not row.has("queue_seq")
		else:
			var layout: Dictionary = HospitalVisitQueues.QueueLayout.facility_layout(x.world.facts.facilities.guide)
			var area: Dictionary = HospitalVisitQueues.QueueLayout.area_destination(layout)
			reached = HospitalVisitQueues.QueueLayout.reached_area(x.space,x.world.facts.actors[remote.actor_id],area)
			break
	var result: Dictionary = {"case":"approach_walk_keeps_its_target_until_arrival_in_queue_area","ok":changed and preserved and reached and x.world.validate(_content).is_empty(),"tail_changed":changed,"original_leg_kept":preserved,"reached_queue_area":reached}
	_dispose(x)
	return result

func _large_no_room_no_number() -> Dictionary:
	var x: Dictionary = _base(true)
	var big: Dictionary = _visit(x,"large",[35,89])
	var chosen: bool = _make_large(x,big)
	var point: Dictionary = x.g._queue_point(x.world,big.actor_id,"guide")
	var blocker: Dictionary = x.world.facts.actors.guide_nurse.duplicate(true)
	blocker.id="passer"
	blocker.location.cell=point.cell.duplicate()
	x.world.facts.actors[blocker.id]=blocker
	x.world.touch()
	var input_error: String = x.world.validate(_content)
	var waited: bool = false
	for tick: int in 800:
		_step(x)
		var state: Dictionary = x.g.state(x.world,big.id)
		if state.has("queue_seq"): break
		if state.has("queue_area") and not x.world.facts.moves.has(big.actor_id):
			waited = not x.g._queue_admission_clear(x.world,big.actor_id,1,point.cell,point.facing)
			if waited: break
	var departure: String = x.space.request_move(x.world,blocker.id,1,[53,90])
	var admitted: bool = false
	for tick: int in 1000:
		_step(x)
		var state: Dictionary = x.g.state(x.world,big.id)
		if state.has("queue_seq"):
			admitted = big.id in x.world.facts.floor_guidance.desks.guide.queue and x.space.at(x.world,big.actor_id,1,point.cell) and not _overlap(x,big.actor_id)
			break
	var result: Dictionary = {"case":"blocked_large_body_waits_until_actual_admission","ok":chosen and input_error.is_empty() and waited and departure.is_empty() and admitted and x.world.validate(_content).is_empty(),"input":input_error,"waited_without_number":waited,"departure":departure,"admitted":admitted}
	_dispose(x)
	return result

func _life_rejoin() -> Dictionary:
	# Reuse the real water-use event path, not a synthetic sequence edit.
	var suite: RefCounted=load("res://tests/acceptance/guidance_desk_participation.gd").new()
	var result: Dictionary=suite.run_participation(_content,["GUIDE-DESK-LIFE-LOCAL-PAUSE"])
	var row: Dictionary=result.cases[0]
	row.case="actual_need_departure_returns_to_new_tail_number"
	return row

func run_no_fit_only(content: HospitalContent) -> Dictionary:
	_content=content
	var row: Dictionary=_large_no_room_no_number()
	return {"passed":row.ok,"cases":[row]}
