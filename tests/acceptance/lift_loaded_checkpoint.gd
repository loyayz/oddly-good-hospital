extends RefCounted

# Current-schema facts only. The checkpoint is an input boundary produced by
# real simulation, never a request to manufacture cabin or boarding state.
const MAX_STEPS: int = 2400

func _same(left: Variant, right: Variant) -> bool:
	return var_to_bytes(left)==var_to_bytes(right)

func _load_binary(path: String) -> Dictionary:
	var file: FileAccess = FileAccess.open(path,FileAccess.READ)
	if file==null: return {}
	var value: Variant = file.get_var(false)
	file.close()
	return value if value is Dictionary else {}

func _group(car: Dictionary, receipt: String) -> Dictionary:
	for group: Dictionary in car.passenger_groups:
		if str(group.get("receipt",""))==receipt: return group
	return {}

func _group_identity(group: Dictionary) -> Array:
	return [group.actor_id,group.leader_ids,group.members,group.from,group.to,group.receipt,group.entry_cells]

func _move_identity(movement: Dictionary) -> Array:
	return [movement.get("target_floor",-1),movement.get("target_cell",[]),movement.get("request_sequence",-1)]

func _unregistered(base, world: WorldState, actor_id: String) -> bool:
	var actor: Dictionary = world.facts.actors.get(actor_id,{})
	if actor.is_empty() or world.facts.moves.has(actor_id) or actor.location.kind!="floor": return false
	for car: Dictionary in world.facts.connectors.values():
		if actor_id in car.riders or not base._entry(car,actor_id).is_empty(): return false
		for group: Dictionary in car.get("passenger_groups",[]):
			if actor_id in group.members: return false
	return true

func _snapshot(sim: HospitalSimulation, connector_id: String, ids: Array) -> Dictionary:
	var actors: Dictionary = {}
	var moves: Dictionary = {}
	for id: String in ids:
		actors[id]=sim.world.facts.actors.get(id,{}).duplicate(true)
		moves[id]=sim.world.facts.moves.get(id,{}).duplicate(true)
	return {"tick":sim.world.sim_tick,"connector":sim.world.facts.connectors[connector_id].duplicate(true),"actors":actors,"moves":moves,"all_actor_ids":sim.world.ids("actors"),"present":sim.world.present_actor_count()}

func _no_progress_clock(source_visit: Dictionary, at_tick: int) -> Dictionary:
	var arrival: int = int(source_visit.get("arrived_tick",-1))
	var anchor: int = int(source_visit.get("last_progress_tick",source_visit.get("last_service_tick",arrival)))
	var outside_ticks: int = 0
	var intersections: Array = []
	for period: Dictionary in source_visit.get("continuation",{}).get("outside_periods",[]):
		var first: int = maxi(anchor,int(period.left_tick))
		var returned: int = int(period.returned_tick)
		var last: int = mini(at_tick,returned) if returned>=0 else at_tick
		if last>first:
			outside_ticks+=last-first
			intersections.append({"first":first,"last":last})
	var limit: int = roundi(600.0/WorldState.TICK_SECONDS)
	return {"arrival_tick":arrival,"last_progress_tick":anchor,"at_tick":at_tick,"limit_ticks":limit,"outside_ticks":outside_ticks,"outside_intersections":intersections,"inside_ticks":at_tick-anchor-outside_ticks,"not_before_tick":anchor+limit+outside_ticks}

func _departure_events(events: Array, head_id: String, visit_id: String) -> Array:
	var matched: Array = []
	for event: Dictionary in events:
		var ids: Array = event.get("changed_ids",[])
		if event.get("kind","")=="wait_departure_selected" and (head_id in ids or not visit_id.is_empty() and visit_id in ids): matched.append(event.duplicate(true))
	return matched

func _verify_no_progress_end(suite, world: WorldState, head_id: String, source_visit: Dictionary, source_ticket: Dictionary, source_state: Dictionary, source_events: Array, events: Array) -> Dictionary:
	if source_visit.is_empty() or source_ticket.is_empty(): return {"verified":false,"checks":{"named_patient_wait_source_available":false}}
	var event: Dictionary = events[0] if events.size()==1 else {}
	var event_tick: int = int(event.get("sim_tick",-1))
	var clock: Dictionary = _no_progress_clock(source_visit,event_tick)
	var visit: Dictionary = world.facts.visits.get(source_visit.id,{})
	var state: Dictionary = world.facts.get("wait_departures",{}).get(head_id,{})
	var actor: Dictionary = world.facts.actors.get(head_id,{})
	var transport_references: Array = []
	for car: Dictionary in world.facts.connectors.values():
		if head_id in car.riders: transport_references.append({"connector":car.id,"kind":"rider"})
		for line: Array in car.get("landing_queues",{}).values():
			for entry: Dictionary in line:
				if entry.actor_id==head_id or head_id in entry.get("members",[]) or head_id in entry.get("leader_ids",[]): transport_references.append({"connector":car.id,"kind":"queue","entry":entry.duplicate(true)})
		for group: Dictionary in car.get("passenger_groups",[]):
			if head_id in group.members: transport_references.append({"connector":car.id,"kind":"manifest","receipt":group.get("receipt","")})
	for owner: String in world.facts.moves:
		var call: Dictionary = world.facts.moves[owner].get("lift_boarding_call",{})
		if not call.is_empty() and (owner==head_id or call.get("group_leader","")==head_id): transport_references.append({"owner":owner,"kind":"invitation","call":call.duplicate(true)})
	var remaining_tickets: Array = []
	for ticket: Dictionary in world.facts.tickets.values():
		if ticket.get("visit_id","")==source_visit.id: remaining_tickets.append(ticket.id)
	var changed_ids: Array = event.get("changed_ids",[])
	var details: Dictionary = event.get("details",{})
	var checks: Dictionary = {
		"source_is_original_unselected_gp_wait":source_visit.get("phase","")=="wait_gp" and source_visit.get("actor_id","")==head_id and source_visit.get("ticket_id","")==source_ticket.get("id","") and source_ticket.get("visit_id","")==source_visit.id and source_state.get("ticket_id","")==source_ticket.id and not source_state.get("selected",true),
		"configured_rule_is_600_seconds":float(suite.content.balance.wait_departure.no_progress_seconds)==600.0 and WorldState.TICK_SECONDS==0.1,
		"independent_inside_time_reaches_rule":int(clock.arrival_tick)>=0 and int(clock.last_progress_tick)>=int(clock.arrival_tick) and int(clock.inside_ticks)>=int(clock.limit_ticks) and event_tick>=int(clock.not_before_tick),
		"original_progress_clock_and_outside_periods_unchanged":int(visit.get("last_progress_tick",-1))==int(clock.last_progress_tick) and int(visit.get("arrived_tick",-1))==int(clock.arrival_tick) and _same(source_visit.get("continuation",{}).get("outside_periods",[]),visit.get("continuation",{}).get("outside_periods",[])),
		"single_corresponding_real_event":source_events.is_empty() and events.size()==1 and changed_ids.size()==2 and head_id in changed_ids and source_visit.id in changed_ids and event.get("kind","")=="wait_departure_selected" and details.get("reason","")=="no_progress" and event_tick==world.sim_tick-1,
		"selected_record_matches_once":state.get("selected",false) and state.get("reason","")=="no_progress" and int(state.get("selected_tick",-1))==event_tick and state.get("ticket_id","")==source_ticket.id,
		"visit_outcome_matches_no_progress":visit.get("phase","") in ["leaving","departed"] and visit.get("final_result","")=="abandoned" and visit.get("departure_reason","")=="no_progress",
		"effective_ticket_clock_matches_evidence":int(details.get("waited_ticks",-1))==int(visit.get("departure_waited_ticks",-2)) and int(details.get("waited_ticks",-1))>=int(source_ticket.get("waited_ticks",0)),
		"original_ticket_and_move_cleared":visit.get("ticket_id","missing")=="" and not world.facts.tickets.has(source_ticket.id) and remaining_tickets.is_empty() and not world.facts.moves.has(head_id),
		"no_fictitious_transit_queue_or_invitation":not actor.is_empty() and actor.get("location",{}).get("kind","") in ["floor","outside"] and transport_references.is_empty()
	}
	return {"verified":not checks.values().has(false),"kind":"no_progress_departure_selected","event_tick":event_tick,"event":event.duplicate(true),"checks":checks,"clock_evidence":clock,"visit":visit.duplicate(true),"selected_state":state.duplicate(true),"actor_at_selection":actor.duplicate(true),"transport_references":transport_references,"remaining_visit_tickets":remaining_tickets}

func run_case(suite, base, selector: String, options: Dictionary) -> Dictionary:
	var checks: Dictionary = {}
	var errors: Array = []
	for key: String in ["checkpoint","sha","manifest"]:
		if str(options.get(key,"")).is_empty(): errors.append("Missing --"+key)
	if not errors.is_empty(): return {"ok":false,"selector":selector,"errors":errors,"failure_kind":"invalid_checkpoint_parameters"}
	var path: String = str(options.checkpoint)
	var source_sha: String = str(options.sha).to_lower()
	var manifest_value: Variant = JSON.parse_string(FileAccess.get_file_as_string(str(options.manifest)))
	if not manifest_value is Dictionary: return {"ok":false,"selector":selector,"errors":["Checkpoint manifest is not a current JSON object"]}
	var manifest: Dictionary = manifest_value
	checks.source_sha_matches=source_sha.length()==64 and FileAccess.get_sha256(path)==source_sha and manifest.get("checkpoint_sha256","")==source_sha
	checks.current_manifest=int(manifest.get("schema",0))==1 and not str(manifest.get("name","")).is_empty()
	for key: String in ["connector_id","head_actor_id","aboard_quote_actor_id","future_quote_actor_id"]:
		if not manifest.get(key) is String or str(manifest[key]).is_empty(): errors.append("Manifest lacks "+key)
	if checks.values().has(false) or not errors.is_empty(): return {"ok":false,"selector":selector,"checks":checks,"errors":errors,"failure_kind":"invalid_checkpoint_identity"}
	var payload: Dictionary = _load_binary(path)
	if not payload.get("facts") is Dictionary: return {"ok":false,"selector":selector,"errors":["Checkpoint has no complete current facts"]}
	checks.current_content=payload.get("content_fingerprint","")==suite.content.content_fingerprint and manifest.get("content_fingerprint","")==suite.content.content_fingerprint
	checks.named_tick=int(payload.facts.get("sim_tick",-1))==int(manifest.get("tick",-2))
	var original: Dictionary = payload.facts
	var world: WorldState = WorldState.new(original.duplicate(true))
	checks.current_input_valid=world.validate(suite.content).is_empty()
	checks.world_construction_readonly=_same(original,world.freeze())
	if checks.values().has(false): return {"ok":false,"selector":selector,"checks":checks,"errors":["Current checkpoint preconditions failed; no repair performed"]}
	var sim: HospitalSimulation = HospitalSimulation.new(world,suite.content)
	checks.normal_sim_binding_readonly=_same(original,world.freeze())
	var connector_id: String = str(manifest.connector_id)
	var head_id: String = str(manifest.head_actor_id)
	var quote_actor: String = str(manifest.aboard_quote_actor_id)
	var query_actor: String = str(manifest.future_quote_actor_id)
	var car: Dictionary = world.facts.connectors.get(connector_id,{})
	if car.is_empty(): sim.dispose();return {"ok":false,"selector":selector,"checks":checks,"errors":["Named current connector is absent"]}
	var candidate: Dictionary = base._uninvited(sim,car)
	checks.real_loaded_uninvited_local_boundary=not candidate.is_empty() and candidate.head.actor_id==head_id
	checks.exact_real_riders=manifest.get("expected_riders",[])==car.riders and car.riders.size()==8
	var boarding_receipts: Dictionary = manifest.get("boarding_receipts",{})
	var receipts_ok: bool = boarding_receipts.size()==car.passenger_groups.size()
	var quote_is_aboard: bool = false
	for group: Dictionary in car.passenger_groups:
		var prefix: String = "lift:"+connector_id+":"+str(group.actor_id)+":"
		var receipt: String = str(group.get("receipt",""))
		var tick_text: String = receipt.trim_prefix(prefix)
		receipts_ok=receipts_ok and receipt==boarding_receipts.get(group.actor_id,"") and receipt.begins_with(prefix) and tick_text.is_valid_int() and int(tick_text)>=0 and int(tick_text)<world.sim_tick
		if quote_actor in group.members: quote_is_aboard=true
	checks.actual_receipts_cabin_and_completed_boarding=receipts_ok and base._manifest_complete(world,car) and car.phase=="idle" and int(car.remaining_ticks)==0 and str(car.active_group).is_empty()
	checks.actual_aboard_quote_actor=quote_is_aboard
	checks.existing_future_query_unregistered=_unregistered(base,world,query_actor) and int(world.facts.actors[query_actor].location.floor_id)==int(car.floor_id)
	if checks.values().has(false):
		var failed: Dictionary = {"ok":false,"selector":selector,"checks":checks,"errors":["Named boundary is not the required real boarding/reflow state"],"failure_kind":"precondition_not_reached"}
		sim.dispose();return failed
	var selected_ids: Array = car.riders.duplicate()
	selected_ids.append(head_id);selected_ids.append(query_actor)
	var witness: Dictionary = _snapshot(sim,connector_id,selected_ids)

	var original_head_visits: Array = []
	for visit: Dictionary in original.visits.values():
		if visit.get("actor_id","")==head_id and not visit.get("phase","") in ["leaving","departed"]: original_head_visits.append(visit.duplicate(true))
	var source_head_visit: Dictionary = original_head_visits[0] if original_head_visits.size()==1 else {}
	var source_head_ticket: Dictionary = original.tickets.get(source_head_visit.get("ticket_id",""),{}).duplicate(true)
	var source_head_state: Dictionary = original.get("wait_departures",{}).get(head_id,{}).duplicate(true)
	var historical_departure_events: Array = _departure_events(payload.get("events",[]),head_id,str(source_head_visit.get("id","")))
	# Match normal complete-world execution; these are runtime service options.
	sim.services.experience.sample_workers_enabled=true
	sim.services.experience.sample_worker_tasks=4
	var groups: Dictionary = {}
	var move_obligations: Dictionary = {}
	for group: Dictionary in car.passenger_groups:
		groups[group.receipt]=group.duplicate(true)
		for owner: String in group.leader_ids: move_obligations[owner]=_move_identity(world.facts.moves[owner]).duplicate(true)
	var original_riders: Array = car.riders.duplicate()
	var initial_groups: Array = car.passenger_groups.duplicate(true)
	var origin_floor: int = int(car.floor_id)
	var origin_direction: int = int(car.direction)
	var head_identity: Array = base._identity(candidate.head).duplicate(true)
	var first_step: TickResult = sim.step()
	var last_canonical_events: Array = []
	if first_step==null: errors.append({"tick":world.sim_tick,"reason":"Canonical first production step returned null"})
	else:
		for event: SimEvent in first_step.facts: last_canonical_events.append(event.to_record())
	checks.canonical_first_step=first_step!=null and world.sim_tick==int(manifest.tick)+1
	car=world.facts.connectors[connector_id]
	checks.already_boarded_departed_original_direction=car.phase=="riding" and int(car.get("from",-1))==origin_floor and int(car.direction)==origin_direction and int(car.get("remaining_ticks",0))>0 and groups.values().any(func(group: Dictionary)->bool:return int(group.to)==int(car.get("to",-1)))
	checks.first_step_manifest_and_riders_preserved=_same(initial_groups,car.passenger_groups) and _same(original_riders,car.riders)
	var retained_head: Dictionary = base._entry(car,head_id)
	checks.first_step_head_fifo_preserved=not retained_head.is_empty() and _same(base._identity(retained_head),head_identity)
	var after_first: Dictionary = _snapshot(sim,connector_id,selected_ids)
	var exit_phases: Dictionary = {}
	var delivered: Dictionary = {}
	var original_obligations: bool = true
	var no_overtake: bool = true
	var first_same_line_boarded: String = ""
	var head_boarded_tick: int = -1
	var boardings: Array = []
	var seen_receipts: Dictionary = {}
	for receipt: String in groups: seen_receipts[receipt]=true
	var steps: int = 1
	var head_request_transition: Dictionary = {}
	var head_resolution: Dictionary = {"kind":"pending","verified":false}
	var head_departure_events: Array = []
	for index: int in MAX_STEPS:
		var validation: String = world.validate(suite.content)
		if not validation.is_empty(): errors.append({"tick":world.sim_tick,"validation":validation});break
		head_departure_events.append_array(_departure_events(last_canonical_events,head_id,str(source_head_visit.get("id",""))))
		for receipt: String in groups:
			var original_group: Dictionary = groups[receipt]
			var current_group: Dictionary = _group(car,receipt)
			if not current_group.is_empty():
				if not _same(_group_identity(original_group),_group_identity(current_group)): original_obligations=false
				for owner: String in original_group.leader_ids:
					if not _same(move_obligations[owner],_move_identity(world.facts.moves.get(owner,{}))): original_obligations=false
				if car.phase=="alighting" and str(car.active_group)==str(original_group.actor_id) and int(car.floor_id)==int(original_group.to): exit_phases[receipt]={"tick":world.sim_tick,"floor":int(car.floor_id),"receipt":receipt,"members":original_group.members.duplicate()}
			elif not delivered.has(receipt) and exit_phases.has(receipt):
				var real_floor_exit: bool = true
				for member: String in original_group.members:
					var actor: Dictionary = world.facts.actors[member]
					if member in car.riders or actor.location.kind!="floor" or int(actor.location.floor_id)!=int(original_group.to): real_floor_exit=false
				if real_floor_exit: delivered[receipt]={"tick":world.sim_tick,"floor":int(original_group.to),"receipt":receipt,"members":original_group.members.duplicate()}
		var live_head: Dictionary = base._entry(car,head_id)
		if not head_resolution.get("verified",false) and not live_head.is_empty() and not _same(base._identity(live_head),head_identity): no_overtake=false
		for group: Dictionary in car.passenger_groups:
			var receipt: String = str(group.receipt)
			if seen_receipts.has(receipt): continue
			seen_receipts[receipt]=true
			# FIFO is local to this physical floor/direction. Other floors and
			# reverse-direction demand may board without jumping this queue.
			if int(group.from)!=origin_floor or signi(int(group.to)-int(group.from))!=origin_direction: continue
			var contains_head: bool = head_id in group.members
			boardings.append({"tick":world.sim_tick,"actor_id":group.actor_id,"members":group.members.duplicate(),"from":group.from,"to":group.to,"receipt":receipt})
			if first_same_line_boarded.is_empty(): first_same_line_boarded=head_id if contains_head else str(group.actor_id)
			if contains_head and not head_resolution.get("verified",false):
				var actor: Dictionary = world.facts.actors.get(head_id,{})
				if actor.get("location",{}).get("kind","")!="transit" or actor.location.get("connector_id","")!=connector_id or (not actor.location.has("crossing_cell") and car.phase=="boarding"):
					errors.append({"tick":world.sim_tick,"reason":"Original head manifest does not have an actual matching transit body"});no_overtake=false
				else:
					head_boarded_tick=world.sim_tick
					head_resolution={"kind":"actual_boarding","verified":true,"tick":world.sim_tick,"receipt":receipt,"members":group.members.duplicate(),"actor":actor.duplicate(true)}
			elif head_boarded_tick<0:
				var boarding_text: String = receipt.substr(receipt.rfind(":")+1)
				# Movement precedes needs: same-tick boarding cannot be justified
				# by a departure decision selected later in that production step.
				if head_resolution.get("kind","")!="no_progress_departure_selected" or not boarding_text.is_valid_int() or int(boarding_text)<=int(head_resolution.get("event_tick",-1)): no_overtake=false
		if not head_resolution.get("verified",false) and (not _same(_move_identity(witness.moves[head_id]),_move_identity(world.facts.moves.get(head_id,{}))) or not head_departure_events.is_empty()):
			var rule_end: Dictionary = _verify_no_progress_end(suite,world,head_id,source_head_visit,source_head_ticket,source_head_state,historical_departure_events,head_departure_events)
			var related_visits: Dictionary = {}
			for visit_id: String in world.facts.visits:
				var visit: Dictionary = world.facts.visits[visit_id]
				if visit.get("actor_id","")==head_id: related_visits[visit_id]=visit.duplicate(true)
			head_request_transition={"tick":world.sim_tick,"reason":"Original head request ended or changed; only the independently verified existing no-progress rule can resolve it","original_move":witness.moves[head_id].duplicate(true),"current_move":world.facts.moves.get(head_id,{}).duplicate(true),"current_actor":world.facts.actors.get(head_id,{}).duplicate(true),"current_queue_entry":live_head.duplicate(true),"related_visits":related_visits,"canonical_events":last_canonical_events.duplicate(true),"rule_verification":rule_end}
			if rule_end.get("verified",false): head_resolution=rule_end
			else:
				errors.append(head_request_transition)
				original_obligations=false
				break
		if head_resolution.get("kind","")=="no_progress_departure_selected" and head_departure_events.size()!=1:
			errors.append({"tick":world.sim_tick,"reason":"No-progress departure was selected more than once","events":head_departure_events.duplicate(true)});break
		if not head_resolution.get("verified",false):
			var active_line: Array = car.get("landing_queues",{}).get("%d:%d"%[origin_floor,origin_direction],[])
			var original_head_retained: bool = not active_line.is_empty() and str(active_line[0].actor_id)==head_id and not live_head.is_empty() and _same(base._identity(live_head),head_identity)
			if not original_head_retained:
				no_overtake=false
				errors.append({"tick":world.sim_tick,"reason":"Original active head lost its FIFO identity or first position without actual boarding or a verified rule end","origin_floor":origin_floor,"origin_direction":origin_direction,"original_head_identity":head_identity.duplicate(true),"actual_line":active_line.duplicate(true),"current_move":world.facts.moves.get(head_id,{}).duplicate(true)})
				break
		if delivered.size()==groups.size() and head_resolution.get("verified",false): break
		if checks.values().has(false) or not original_obligations or not no_overtake: break
		if steps>=MAX_STEPS: break
		var before_tick: int = world.sim_tick
		var continued_step: TickResult = sim.step()
		if continued_step==null or world.sim_tick!=before_tick+1:
			errors.append({"before_tick":before_tick,"tick":world.sim_tick,"reason":"Canonical production continuation did not complete one actual step","returned_null":continued_step==null})
			break
		last_canonical_events=[]
		for event: SimEvent in continued_step.facts: last_canonical_events.append(event.to_record())
		steps+=1
		car=world.facts.connectors[connector_id]
		if steps%100==0:
			var line: Array = car.get("landing_queues",{}).get("%d:%d"%[int(car.floor_id),int(car.direction)],[])
			var current_head: Dictionary = line[0] if not line.is_empty() else {}
			var observed_owners: Dictionary = {}
			for owner: String in current_head.get("leader_ids",[str(current_head.get("actor_id",""))]) if not current_head.is_empty() else []:
				var movement: Dictionary = world.facts.moves.get(owner,{})
				observed_owners[owner]={"location":world.facts.actors.get(owner,{}).get("location",{}).duplicate(true),"local_target":movement.get("local_move",{}).get("target",{}).duplicate(true),"detour":movement.has("detour"),"route_pending":movement.get("route_pending",false),"call":movement.get("lift_boarding_call",{}).duplicate(true)}
			print("LIFT_CHECKPOINT_PROGRESS="+JSON.stringify({"selector":selector,"steps":steps,"tick":world.sim_tick,"delivered":delivered.size(),"original_groups":groups.size(),"head_boarded":head_boarded_tick>=0,"phase":car.phase,"floor":car.floor_id,"direction":car.direction,"current_head":{"actor_id":current_head.get("actor_id",""),"owners":observed_owners}}))
	checks.original_move_obligations_preserved=original_obligations
	checks.fifo_preserved_while_original_head_request_active=no_overtake
	checks.original_head_request_boarded_or_rule_end_verified=head_resolution.get("verified",false) and (head_resolution.get("kind","")=="no_progress_departure_selected" or head_boarded_tick>=0 and first_same_line_boarded==head_id)
	if head_resolution.get("kind","")=="no_progress_departure_selected":
		var rule_checks: Dictionary = head_resolution.checks
		checks.no_progress_independent_600_second_clock=rule_checks.configured_rule_is_600_seconds and rule_checks.independent_inside_time_reaches_rule and rule_checks.original_progress_clock_and_outside_periods_unchanged
		checks.no_progress_single_corresponding_selection=head_departure_events.size()==1 and rule_checks.single_corresponding_real_event and rule_checks.selected_record_matches_once
		checks.no_progress_visit_outcome_and_resource_cleanup=rule_checks.source_is_original_unselected_gp_wait and rule_checks.visit_outcome_matches_no_progress and rule_checks.effective_ticket_clock_matches_evidence and rule_checks.original_ticket_and_move_cleared and rule_checks.no_fictitious_transit_queue_or_invitation
	checks.all_original_riders_really_arrived=delivered.size()==groups.size()
	checks.current_validation=errors.is_empty() and world.validate(suite.content).is_empty()
	checks.closed_source_unchanged=FileAccess.get_sha256(path)==source_sha
	var result: Dictionary = {"ok":not checks.values().has(false),"selector":selector,"checks":checks,"errors":errors,"steps":steps,"witness":witness,"after_first_boundary":after_first,"original_group_exit_phases":exit_phases,"actual_original_group_exits":delivered,"same_floor_direction_boardings":boardings,"head_boarded_tick":head_boarded_tick,"head_resolution":head_resolution,"head_departure_events":head_departure_events,"head_request_transition":head_request_transition,"runtime_experience_workers":4,"final":_snapshot(sim,connector_id,selected_ids),"checkpoint_sha256":source_sha,"manifest":str(options.manifest),"scope":"Complete production simulation continues all existing services, people, requests and commitments in actual 0.1-second steps. Original eight complete real alighting at their frozen destinations; FIFO is protected while the original same-floor/direction request exists; its resolution is either actual boarding or the independently verified existing 600-second no-progress departure. Selected real-world transport and ownership handoffs."}
	sim.dispose()
	return result
