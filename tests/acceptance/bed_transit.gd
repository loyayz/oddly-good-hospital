extends RefCounted

# Actual commands keep the lift's complete public port outside the ward.
# The convoy's formal egress extends beyond that port into the ward.
func run(content: HospitalContent) -> Dictionary:
	var suite: RefCounted=load("res://tests/acceptance/space.gd").new()
	suite.content=content
	var checks: Dictionary={}
	var observations: Dictionary={}
	for variant: String in ["safe_landing","claimed_egress","single_safe_landing"]:
		var single: bool=variant=="single_safe_landing"
		var blocked_exit: bool=variant=="claimed_egress"
		var sim: HospitalSimulation=suite._transit_fixture()
		var world: WorldState=sim.world
		var space: HospitalSpace=sim.space
		var id: String=suite._connection(sim)
		for research: Dictionary in content.catalog.research:
			if not research.id in world.facts.research: world.facts.research.append(research.id)
		var room: CommandResult=suite._command(sim,"build_room",{"id":"ward","room_type_id":"core:ward","floor_id":2,"origin":[32,78],"size":[30,14],"doors":[{"definition_id":"core:DR06","edge":"north","offset":4},{"definition_id":"core:DR06","edge":"south","offset":16}]})
		var bed_cell: Array=[34,79] if blocked_exit else [46,80]
		var bed: CommandResult=suite._command(sim,"build_facility",{"id":"bed","definition_id":"core:EQ05","floor_id":2,"cell":bed_cell,"rotation":0,"room_id":"ward"}) if room.accepted else room
		checks[variant+"_legal_construction"]=room.accepted and bed.accepted
		if not room.accepted or not bed.accepted:
			observations[variant]={"room":room.to_record(),"bed":bed.to_record()}
			sim.dispose()
			continue
		var layout: Dictionary=space.facility_layout(world,"bed")
		# Already at the bedside is the input boundary. The later support
		# handoff must keep that actual position rather than fabricate arrival.
		suite._add_actor(sim,"p","core:S49",layout.patient_cell,2)
		suite._add_actor(sim,"n","core:S49",[57,88],2)
		suite._add_actor(sim,"d","core:S49",[59,88],2)
		suite._add_actor(sim,"leader","core:S49",[44,80])
		if not single: suite._add_actor(sim,"follower","core:S49",[42,80])
		var fit: Dictionary=space.facility_geometry_quote(world,"bed","p",["n","d"])
		var goal: Array=[50,88] if blocked_exit else fit.get("operator_cells",layout.operator_cells)[0].duplicate()
		var validation: String=world.validate(content)
		var request: String=space.request_move(world,"leader",2,goal) if single else space.request_group_move(world,"leader",["leader","follower"],2,goal)
		var boarded: bool=suite._wait(sim,func() -> bool: return world.facts.connectors[id].phase=="riding",350,suite._movement_tick.bind(sim))
		var movement: Dictionary=world.facts.moves.get("leader",{})
		var landing: Array=world.facts.connectors[id].anchor.duplicate()
		if movement.has("convoy"):
			var portal: Dictionary = ConvoyPortal.plan(space,world,world.facts.connectors[id],"leader",movement.members,movement.convoy)
			landing=portal.exit.duplicate()
		var reserved: String=space.reserve_facility(world,"bed","p","p",["n","d"])
		var bedside: Dictionary=space.facility_layout(world,"bed")
		var at_bedside: bool=reserved.is_empty() and space.at(world,"p",2,bedside.patient_cell) and not world.facts.moves.has("p")
		var supported: Dictionary=space.support_location(world,world.facts.actors.p,bedside)
		if at_bedside: sim.clinic._support(world,{"actor_id":"p"},bedside,"lying")
		checks[variant+"_support_handoff_from_actual_bedside"]=at_bedside and world.facts.actors.p.location==supported and world.facts.actors.p.posture=="lying" and world.facts.actors.p.support_facility_id=="bed"
		checks[variant+"_legal_input"]=validation.is_empty() and fit.get("ok",false)
		checks[variant+"_actual_boarding"]=request.is_empty() and boarded and reserved.is_empty()
		var frozen: Dictionary=world.freeze()
		var restored: HospitalSimulation=HospitalSimulation.new(WorldState.new(frozen.duplicate(true)),content)
		var arrived: bool=suite._wait(sim,func() -> bool: return not world.facts.moves.has("leader") and space.at(world,"leader",2,goal),700,suite._movement_tick.bind(sim))
		var resumed: bool=suite._wait(restored,func() -> bool: return not restored.world.facts.moves.has("leader") and restored.space.at(restored.world,"leader",2,goal),700,suite._movement_tick.bind(restored))
		checks[variant+"_arrival_while_bed_reserved"]=arrived and world.facts.adaptations.has("bed") and world.facts.actors.p.posture=="lying"
		checks[variant+"_cold_restore_arrives"]=resumed and restored.world.facts.adaptations.has("bed") and restored.world.validate(content).is_empty()
		checks[variant+"_valid_movement"]=world.validate(content).is_empty()
		observations[variant]={"boarded":boarded,"reservation":reserved,"landing":landing,"arrived":arrived,"restored_arrived":resumed,"leader":world.facts.actors.leader.location.duplicate(true),"move":world.facts.moves.get("leader",{}).duplicate(true)}
		restored.dispose()
		sim.dispose()
	var failed: Array=[]
	for key: String in checks:
		if not checks[key]: failed.append(key)
	return {"ok":failed.is_empty(),"checks":checks,"failed":failed,"observations":observations}
