extends "res://tests/acceptance/guidance_fixed_queue.gd"

# The helper-level cases intentionally construct queue facts. Only the separate
# real-arrival case below proves movement, arrival admission and service order.
func run_desk_queue_checks(content: HospitalContent, real_arrivals: bool=true) -> Dictionary:
	_content=content
	var cases: Array=[_array_lifecycle(),_packing_lifecycle()]
	if real_arrivals: cases.append(_real_array_arrivals())
	return {"ok":cases.all(func(row: Dictionary)->bool:return bool(row.ok)),"cases":cases}

func _row(x: Dictionary, id: String, desk_id: String="guide") -> Dictionary:
	var visit: Dictionary=_visit(x,id,[33+x.world.facts.visits.size()*2,94])
	var row: Dictionary={"visit_id":visit.id,"request_key":"desk_queue_test:"+id,"ticket_id":visit.ticket_id,"phase":"desk_queue","target_room_id":"","desk_id":desk_id,"queue_desk_id":desk_id,"guide_floor":1,"queue_attending":true,"queue_seq":x.world.facts.visits.size()}
	x.world.facts.floor_guidance.visits[id]=row
	return row

func _array_lifecycle() -> Dictionary:
	var x: Dictionary=_base()
	_facility(x,"other_guide","core:SE01",[39,83])
	x.world.touch()
	x.g.dispatch(x.world)
	var checks: Dictionary={}
	var rows: Array=[]
	for id: String in ["a","b","c","d","e"]:
		var row: Dictionary=_row(x,id)
		rows.append(row)
		x.world.facts.floor_guidance.desks.guide.queue.append(id)
	_row(x,"other","other_guide")
	x.world.facts.floor_guidance.desks.other_guide.queue.append("other")
	checks.initial_order=x.g._desk_queue(x.world,"guide")==["a","b","c","d","e"]
	x.g._queue_leave(x.world,rows[1])
	x.g._queue_leave(x.world,rows[1])
	checks.middle_remove_idempotent=x.g._desk_queue(x.world,"guide")==["a","c","d","e"]
	x.g._queue_leave(x.world,rows[0])
	checks.head_remove=x.g._desk_queue(x.world,"guide")==["c","d","e"]
	x.g._queue_leave(x.world,rows[4])
	checks.tail_remove=x.g._desk_queue(x.world,"guide")==["c","d"]
	x.g._change_desk(x.world,x.world.facts.visits.c,rows[2],"other_guide")
	checks.change_desk_removes_old_not_advance_add=x.g._desk_queue(x.world,"guide")==["d"] and x.g._desk_queue(x.world,"other_guide")==["other"]
	x.g.release(x.world,"d")
	x.g.release(x.world,"d")
	checks.release_idempotent=x.g._desk_queue(x.world,"guide").is_empty() and not x.world.facts.floor_guidance.visits.has("d")
	checks.other_desk_unchanged=x.g._desk_queue(x.world,"other_guide")==["other"]
	var result: Dictionary={"case":"desk_array_helper_lifecycle","ok":checks.values().all(func(value: Variant)->bool:return value==true),"checks":checks,"scope":"helper-level synthetic queue facts, not real movement"}
	_dispose(x)
	return result

func _packing_lifecycle() -> Dictionary:
	var x: Dictionary=_base()
	var visit: Dictionary=_visit(x,"cache_probe",[33,94])
	var first: Dictionary=x.g._queue_point(x.world,visit.actor_id,"guide")
	var checks: Dictionary={"initial_point":not first.is_empty(),"desk_cache_exists":x.g._queue_batches.has("guide")}
	var before: Dictionary=x.g._queue_batches.get("guide",{})
	var stable: bool=not before.is_empty()
	for tick: int in 5:
		x.world.facts.sim_tick+=1
		x.world.touch(false)
		x.g.dispatch(x.world)
		var point: Dictionary=x.g._queue_point(x.world,visit.actor_id,"guide")
		stable=stable and point==first and is_same(before,x.g._queue_batches.get("guide",{}))
	checks.unrelated_ticks_reuse_same_packing=stable
	_facility(x,"guide","core:SE01",[45,83])
	x.world.invalidate_geometry()
	var moved: Dictionary=x.g._queue_point(x.world,visit.actor_id,"guide")
	checks.geometry_replaces_packing=x.g._queue_batches.has("guide") and not is_same(before,x.g._queue_batches.guide) and ConvoyTrail.point(moved.cell)==ConvoyTrail.point(first.cell)+Vector2(-2,0)
	var result: Dictionary={"case":"desk_array_packing_lifecycle","ok":checks.values().all(func(value: Variant)->bool:return value==true),"checks":checks,"scope":"packing identity and structural invalidation; not movement proof"}
	_dispose(x)
	return result

func _real_array_arrivals() -> Dictionary:
	var x: Dictionary=_base(true)
	var visits: Array=[]
	for i: int in 3: visits.append(_visit(x,"real_queue_"+str(i),[33+i*2,94]))
	var admitted: Dictionary={}
	var completed: Dictionary={}
	var actual: bool=true
	var arrays: bool=true
	var no_overlap: bool=true
	for tick: int in 1800:
		var before_cells: Dictionary={}
		for visit: Dictionary in visits: before_cells[visit.id]=x.world.facts.actors[visit.actor_id].location.cell.duplicate()
		_step(x)
		for visit: Dictionary in visits:
			var row: Dictionary=x.g.state(x.world,visit.id)
			no_overlap=no_overlap and not _overlap(x,visit.actor_id)
			if row.has("queue_seq") and not admitted.has(visit.id):
				admitted[visit.id]=int(row.queue_seq)
				actual=actual and Vector2(before_cells[visit.id][0],before_cells[visit.id][1]).distance_to(Vector2(row.queue_cell[0],row.queue_cell[1]))<0.001
			if row.has("queue_seq") and row.phase in ["desk_queue","to_counter","working"]:
				arrays=arrays and x.g._desk_queue(x.world,"guide").count(visit.id)==1 and int(row.queue_seq)==int(admitted[visit.id])
			if not row.get("receipts",[]).is_empty(): completed[visit.id]=int(row.receipts[0].completed_tick)
		if completed.size()==visits.size(): break
	var fifo: bool=admitted.size()==visits.size() and completed.size()==visits.size()
	for a: String in admitted:
		for b: String in admitted:
			if admitted[a]<admitted[b] and completed.has(a) and completed.has(b): fifo=fifo and completed[a]<completed[b]
	var result: Dictionary={"case":"desk_array_real_arrival_fifo","ok":fifo and actual and arrays and no_overlap,"real_arrival":actual,"array_unique_and_join_idempotent":arrays,"no_overlap":no_overlap,"fifo":fifo,"admitted":admitted,"completed":completed,"remaining_queue":x.g._desk_queue(x.world,"guide").duplicate()}
	_dispose(x)
	return result
