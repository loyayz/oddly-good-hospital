extends RefCounted

const SpaceSuite = preload("res://tests/acceptance/space.gd")

# Entry, boarding, empty-car dispatch and departure are actual production phases.
func run(suite) -> Dictionary:
	var results: Dictionary = {}
	var passed: bool = true
	for upgrade: bool in [false,true]:
		for waiting: bool in [false,true]:
			var key: String = ("upgrade" if upgrade else "repair")+("_waiting" if waiting else "_riding")
			results[key] = _scenario(suite,upgrade,waiting)
			passed = passed and results[key].ok
	return {"ok":passed,"details":results}

func _scenario(suite, upgrade: bool, waiting: bool) -> Dictionary:
	var helper = SpaceSuite.new()
	helper.content = suite._content
	var sim: HospitalSimulation = helper._transit_fixture()
	var f: Dictionary = {"s":sim,"w":sim.world,"errors":[]}
	var connector_id: String = helper._connection(sim)
	if waiting:
		# Put the car upstairs by delivering a real passenger, never by editing it.
		helper._add_actor(sim,"inventory_transit_passenger","core:S49",[36,76])
		sim.space.request_move(sim.world,"inventory_transit_passenger",2,[46,85])
		var delivered: bool = helper._wait(sim,func() -> bool: return sim.space.at(sim.world,"inventory_transit_passenger",2,[46,85]) and not sim.world.facts.moves.has("inventory_transit_passenger"),300,helper._movement_tick.bind(sim))
		if not delivered: return helper._done(sim,false,{"boundary":"passenger_delivery"})
	var built: CommandResult = suite._command(f,"build_facility",{"id":"inventory_transit_machine","definition_id":"core:M09","floor_id":2,"cell":[45,80]})
	if not built.accepted: return helper._done(sim,false,{"build":built.to_record()})
	var ordered: CommandResult
	if upgrade:
		sim.world.facts.research.append("core:R12")
		ordered = suite._command(f,"machine_upgrade",{"facility_id":"inventory_transit_machine","target_level":1})
	else:
		sim.world.facts.facilities.inventory_transit_machine.failed = true
		sim.world.facts.facilities.inventory_transit_machine.condition = 18.0
		sim.services.maintenance.boundaries(sim.world)
		ordered = CommandResult.new(true,"applied","",[sim.world.facts.facilities.inventory_transit_machine.maintenance_order_id],sim.world.revision)
	if not ordered.accepted: return helper._done(sim,false,{"order":ordered.to_record()})
	var collection: String = "upgrades" if upgrade else "jobs"
	var job_id: String = ordered.changed_ids[0]
	var waiting_worker: String = ""
	if not upgrade and not waiting:
		# The sole lift cannot travel up while failed. The actual worker keeps
		# the job and waits on the ground until this same lift can travel up.
		var lift: Dictionary = sim.world.facts.connectors[connector_id]
		var repair: Dictionary = sim.world.facts.maintenance.jobs[job_id]
		var initial_cash: int = HospitalLedger.balance(sim.world)
		lift.failed = true
		sim.world.fact_record_changed("facility_availability",connector_id)
		suite._work_tick(f,"maintenance")
		waiting_worker = repair.worker_id
		for tick: int in 8: suite._work_tick(f,"maintenance")
		var actor: Dictionary = sim.world.facts.actors.get(waiting_worker,{})
		var movement: Dictionary = sim.world.facts.moves.get(waiting_worker,{})
		var entrance: Dictionary = sim.world.facts.entry
		var waited: bool = not actor.is_empty() and sim.space.at(sim.world,waiting_worker,int(entrance.floor_id),entrance.cell) and movement.get("owner_job_id","")==job_id and movement.has("route_failure")
		var held: bool = repair.worker_id==waiting_worker and repair.phase=="travelling" and not repair.started and repair.completed_milli==0 and HospitalLedger.balance(sim.world)==initial_cash
		var failure_validation: String = sim.world.validate(suite._content)
		if not failure_validation.is_empty() or not waited or not held:
			return helper._done(sim,false,{"boundary":"admitted_then_waited_for_lift","validation":failure_validation,"waited":waited,"held":held})
		lift.failed = false
		sim.world.fact_record_changed("facility_availability",connector_id)
	var reached: bool = false
	for tick: int in 600:
		suite._work_tick(f,"maintenance")
		var id: String = sim.world.facts.maintenance[collection][job_id].worker_id
		if id.is_empty(): continue
		var c: Dictionary = sim.world.facts.connectors[connector_id]
		if waiting:
			var entry: Dictionary = helper._directional_queue_entry(c,id)
			# Empty transit commits to the pickup floor, not a person. Observe
			# the worker's physical, upward queue row independently of the car.
			reached = c.phase=="empty_riding" and int(c.from)==2 and int(c.to)==1 and int(c.remaining_ticks)>0 and c.riders.is_empty() and sim.world.facts.actors[id].location.kind=="floor" and int(entry.get("floor_id",-1))==1 and int(entry.get("direction",0))==1 and int(entry.get("destination",-1))==2 and entry.get("leader_ids",[])==[id]
		else:
			reached = c.phase=="riding" and sim.world.facts.actors[id].location.kind=="transit" and c.riders.has(id)
		if reached: break
	if not reached: return helper._done(sim,false,{"boundary":"waiting_empty_car" if waiting else "boarded","job":sim.world.facts.maintenance[collection][job_id].duplicate(true),"connector":sim.world.facts.connectors[connector_id].duplicate(true)})
	var job: Dictionary = sim.world.facts.maintenance[collection][job_id]
	var worker_id: String = job.worker_id
	if not waiting_worker.is_empty() and worker_id!=waiting_worker:
		return helper._done(sim,false,{"boundary":"same_worker_boarded_after_wait","waiting_worker":waiting_worker,"boarding_worker":worker_id})
	if not waiting_worker.is_empty():
		var landing: Dictionary = _wait_on_work_floor(suite,sim.world.freeze(),job_id)
		if not landing.ok: return helper._done(sim,false,landing)
	var original: Dictionary = job.duplicate(true)
	var actor: Dictionary = sim.world.facts.actors[worker_id].duplicate(true)
	var movement: Dictionary = sim.world.facts.moves[worker_id].duplicate(true)
	var connection: Dictionary = sim.world.facts.connectors[connector_id].duplicate(true)
	var ledger: Dictionary = sim.world.facts.ledger.duplicate(true)
	var store: CommandResult = suite._command(f,"build_store",{"target_id":"inventory_transit_machine"})
	job = sim.world.facts.maintenance[collection][job_id]
	var after_connection: Dictionary = sim.world.facts.connectors[connector_id]
	var ownership: bool = store.accepted and job.phase=="inventory" and job.worker_id=="" and sim.world.facts.maintenance.contractors[worker_id].phase=="leaving" and sim.world.facts.actors[worker_id]==actor
	var commitment: bool
	if waiting:
		var expected_connection: Dictionary = connection.duplicate(true)
		# Remove only the real waiting entry and its optional unavailable-head
		# record; exact equality protects all other car and landing state.
		var landing: Array = expected_connection.landing_queues["1:1"]
		for index: int in range(landing.size()-1,-1,-1):
			if landing[index].actor_id==worker_id: landing.remove_at(index)
		expected_connection.get("unavailable_heads",{}).erase(worker_id)
		commitment = not sim.world.facts.moves.has(worker_id) and helper._directional_queue_entry(after_connection,worker_id).is_empty() and after_connection==expected_connection
	else:
		commitment = sim.world.facts.moves.get(worker_id,{})==movement and after_connection==connection
	var immediate_validation: String = sim.world.validate(suite._content)
	var restored: HospitalSimulation = HospitalSimulation.new(WorldState.new(sim.world.freeze()),suite._content)
	sim.dispose()
	sim = restored
	f = {"s":sim,"w":sim.world,"errors":[]}
	var restore_validation: String = sim.world.validate(suite._content)
	var empty_arrived: bool = not waiting
	var departed: bool = false
	for tick: int in 1000:
		suite._work_tick(f,"maintenance")
		var c: Dictionary = sim.world.facts.connectors[connector_id]
		if waiting and c.phase=="idle" and int(c.floor_id)==1 and c.riders.is_empty(): empty_arrived = true
		if sim.world.facts.maintenance.contractors[worker_id].phase=="departed":
			departed = true
		if departed and empty_arrived: break
	job = sim.world.facts.maintenance[collection][job_id]
	var retained: bool = job.remaining_milli==original.remaining_milli and sim.world.facts.ledger==ledger
	if upgrade:
		retained = retained and job.stages==original.stages
	else:
		retained = retained and job.completed_milli==original.completed_milli and job.paid_parts==original.paid_parts and job.contributions==original.contributions and not job.started
	var validation: String = sim.world.validate(suite._content)
	var ok: bool = ownership and commitment and immediate_validation.is_empty() and restore_validation.is_empty() and departed and empty_arrived and retained and job.phase=="inventory" and job.worker_id=="" and sim.world.facts.actors[worker_id].location.kind=="outside" and not sim.world.facts.moves.has(worker_id) and validation.is_empty()
	return helper._done(sim,ok,{"reached_boundary":reached,"ownership_released":ownership,"transport_commitment_retained":commitment,"empty_car_arrived":empty_arrived,"actual_departure":departed,"progress_payment_unchanged":retained,"immediate_validation":immediate_validation,"restore_validation":restore_validation,"validation":validation,"store":store.to_record(),"original_connection":connection,"final_connection":sim.world.facts.connectors[connector_id].duplicate(true),"job":job.duplicate(true)})

func _wait_on_work_floor(suite, facts: Dictionary, job_id: String) -> Dictionary:
	var world := WorldState.new(facts)
	var sim := HospitalSimulation.new(world,suite._content)
	var fixture: Dictionary = {"s":sim,"w":world,"errors":[]}
	var job: Dictionary = world.facts.maintenance.jobs[job_id]
	var worker: Dictionary = world.facts.actors[job.worker_id]
	var floor_id: int = int(job.work_floor)
	var cash: int = HospitalLedger.balance(world)
	HospitalSpace.materialize_layout(world,floor_id)
	var blocked: Array = world.facts.floors.overrides[str(floor_id)].blocked
	blocked.append(job.work_cell.duplicate())
	world.touch()
	var validation: String = world.validate(suite._content)
	for tick: int in 500:
		suite._work_tick(fixture,"maintenance")
		if worker.location.kind=="floor" and int(worker.location.floor_id)==floor_id: break
	var stayed: bool = worker.location.kind=="floor" and int(worker.location.floor_id)==floor_id
	for tick: int in 100:
		suite._work_tick(fixture,"maintenance")
		stayed = stayed and worker.location.kind=="floor" and int(worker.location.floor_id)==floor_id
	var waited: bool = stayed and not sim.space.movement_failure(world,worker.id).is_empty() and job.worker_id==worker.id and not job.started and HospitalLedger.balance(world)==cash
	blocked.erase(job.work_cell)
	world.touch()
	for tick: int in 650:
		suite._work_tick(fixture,"maintenance")
		if job.phase=="completed": break
	var completed: bool = job.phase=="completed" and job.completed_milli==30000 and job.contributions.get(worker.id)==30000 and cash-HospitalLedger.balance(world)==40
	var result := {"ok":validation.is_empty() and waited and completed and world.validate(suite._content).is_empty(),
		"boundary":"wait_on_equipment_floor","blocked_validation":validation,"waited":waited,"same_worker_completed":completed}
	sim.dispose()
	return result
