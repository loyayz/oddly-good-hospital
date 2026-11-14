extends RefCounted

class NarrowBedContent extends HospitalContent:
	func facility_definition(id: String) -> Dictionary:
		var base: Dictionary = super(id)
		if id != "core:EQ05": return base
		var bed: Dictionary = base.duplicate()
		bed.footprint = [2,3]
		return bed

class ObservedSpace:
	extends HospitalSpace
	var exit_witness_calls: int=0
	func _init(c: HospitalContent) -> void: super(c)
	func _exit_witness(w: WorldState,a: Dictionary,f: int,start: Vector2i,goal: Vector2i) -> Dictionary:
		exit_witness_calls+=1
		return super._exit_witness(w,a,f,start,goal)

var content: HospitalContent
var checks: Dictionary={}
var observations: Dictionary={}

func person(id: String,species: String,cell: Array) -> Dictionary:
	return {"id":id,"name":id,"species_id":species,"location":{"kind":"floor","floor_id":1,"cell":cell,"height_m":0.0},"facing":0.0,"posture":"standing"}

func fixture(species: String="core:S49", reserve: bool=true, rotation: int=0) -> Dictionary:
	var w: WorldState=HospitalFactory.create(HospitalSnapshots.uuid(),"护理床通行专项",false,content)
	for r: Dictionary in content.catalog.research:w.facts.research.append(r.id)
	var s: ObservedSpace=ObservedSpace.new(content)
	var b: BuildService=BuildService.new(content,s)
	b._deferred_checks=true
	b._add_room(w,{"id":"ward","room_type_id":"core:ward","floor_id":1,"origin":[34,66],"size":[28,26],"doors":[{"definition_id":"core:DR06","edge":"south","offset":14}]})
	b._add_facility(w,{"id":"bed","definition_id":"core:EQ05","floor_id":1,"cell":[44,70],"rotation":rotation,"room_id":"ward"})
	var people: Array[Dictionary] = [person("p",species,[54,88]),person("n","core:S49",[57,88]),
		person("d","core:S49",[59,88]),person("walker","core:S49",[42,73])]
	for actor: Dictionary in people:
		var id: String = actor.id
		w.facts.actors[id] = actor
	w.touch()
	var fit: Dictionary=s.facility_geometry_quote(w,"bed","p",["n","d"])
	var reason: String=""
	if reserve and fit.ok:
		# Declared input: this patient is already at the bedside. Admission and
		# actual escorted arrival are covered separately by CLIN-20.
		w.facts.actors.p.location.cell=fit.patient_cell.duplicate();w.touch()
		reason=s.reserve_facility(w,"bed","p","p",["n","d"])
		if reason.is_empty():HospitalClinic.new(content,s)._support(w,{"actor_id":"p"},s.facility_layout(w,"bed"),"lying")
	return {"w":w,"s":s,"fit":fit,"reserve":reason}

func tick(x: Dictionary) -> void:
	x.s.advance(x.w,x.w.present_actor_count());x.w.facts.sim_tick+=1;x.w.touch(false);x.s.finish_boundary(x.w)

func walk(x: Dictionary,id: String,target: Array,limit: int=800) -> Dictionary:
	var reason: String=x.s.request_floor_move(x.w,id,1,target)
	var ticks: int=0;var overlaps: Array=[];var maximum: float=0.0;var support_seen: bool=false
	while reason.is_empty() and x.w.facts.moves.has(id) and ticks<limit:
		var previous: Vector2=ConvoyTrail.point(x.w.facts.actors[id].location.cell)
		support_seen=support_seen or x.w.facts.actors[id].posture=="lying"
		tick(x);ticks+=1
		var actor: Dictionary=x.w.facts.actors[id]
		maximum=maxf(maximum,previous.distance_to(ConvoyTrail.point(actor.location.cell)))
		if actor.posture!="lying" and x.s.overlaps_facility(x.w,id,"bed"):overlaps.append({"tick":ticks,"bed":true})
		for other: Dictionary in x.w.facts.actors.values():
			if other.id!=id and other.location.kind=="floor" and x.s.body_rectangle(actor).intersects(x.s.body_rectangle(other),false):overlaps.append({"tick":ticks,"actor":other.id})
	return {"reason":reason,"arrived":x.s.at(x.w,id,1,target),"ticks":ticks,"maximum_step":maximum,"overlaps":overlaps,"support_seen":support_seen,"last":x.w.facts.actors[id].location.cell.duplicate()}

func passage() -> void:
	for row: Array in [["patient",[42,73],[49,73]],["operator",[43,69],[43,74]],["repair",[43,69],[48,69]]]:
		var x: Dictionary=fixture();x.w.facts.actors.walker.location.cell=row[1].duplicate();x.w.touch()
		var before: Dictionary=x.w.freeze();var q: Dictionary=x.s.facility_quote(x.w,"bed","p",["n","d"])
		checks[str(row[0])+"_quote_readonly"]=q.ok and before==x.w.freeze() and x.s.exit_witness_calls==0
		var moved: Dictionary=walk(x,"walker",row[2]);observations[str(row[0])+"_passage"]=moved
		checks[str(row[0])+"_actual_passage"]=x.reserve.is_empty() and moved.arrived and moved.overlaps.is_empty() and moved.maximum_step<=0.201
		checks[str(row[0])+"_owner_retained"]=x.w.facts.adaptations.has("bed") and x.w.facts.actors.p.posture=="lying"

func claims() -> void:
	for fraction: float in [0.0,0.15]:
		var x: Dictionary=fixture()
		var target: Array=x.fit.patient_cell.duplicate()
		target[0]=float(target[0])+fraction
		var moved: Dictionary=walk(x,"walker",target)
		checks["empty_post_accepts_stop_"+str(fraction)]=x.reserve.is_empty() and moved.arrived and moved.overlaps.is_empty() and not x.w.facts.moves.has("walker") and x.w.facts.adaptations.has("bed")

func collision() -> void:
	var x: Dictionary=fixture();var w: WorldState=x.w;var s: HospitalSpace=x.s
	w.facts.actors.blocker=person("blocker","core:S49",x.fit.patient_cell.duplicate());w.touch()
	var rectangle: Rect2=s._actor_rect(w.facts.actors.walker,ConvoyTrail.point(x.fit.patient_cell))
	checks.real_body_still_blocks=not s._dynamic_clear(w,"walker",1,rectangle,[],false,true)
	# A frozen accepted sweep is an explicit calculation boundary, not a
	# claim that this fixture performed the preceding movement.
	var away_sweep := BodyIndex.Record.new()
	away_sweep.id = "blocker"; away_sweep.sweep_from = Rect2(46,69,1,1); away_sweep.sweep_to = away_sweep.sweep_from
	s._actor_index.commit_sweep(away_sweep,1)
	checks.accepted_sweep_still_blocks=not s._dynamic_clear(w,"walker",1,Rect2(46.2,69.2,0.4,0.4),[],false,true)

func expansion() -> void:
	for alternative: bool in [false,true]:
		var x: Dictionary=fixture("core:S59",false);var w: WorldState=x.w;var s: ObservedSpace=x.s
		w.facts.actors.walker.location.cell=[59,68]
		for xx: int in range(34,62):
			if xx not in [44,45,46] and not (alternative and xx in [55,56,57]):w.facts.floors.overrides["1"].blocked.append([xx,74])
		w.touch();var before: Dictionary=w.freeze();var q: Dictionary=s.facility_quote(w,"bed","p",["n","d"])
		checks["extension_"+str(alternative)]=bool(q.ok)==alternative and w.freeze()==before and s.exit_witness_calls>0
		observations["extension_"+str(alternative)]=q
	var x: Dictionary=fixture("core:S59",false);x.w.facts.actors.n.location.cell=[44,74];x.w.touch()
	var q: Dictionary=x.s.facility_quote(x.w,"bed","p",["n","d"])
	checks.extension_cannot_cover_team=not q.ok and not x.w.facts.adaptations.has("bed")
	observations.extension_team=q
	var swept: Dictionary=fixture("core:S59",false)
	var expansion_sweep := BodyIndex.Record.new()
	expansion_sweep.id = "n"; expansion_sweep.sweep_from = Rect2(44,74,1,1); expansion_sweep.sweep_to = expansion_sweep.sweep_from
	swept.s._actor_index.commit_sweep(expansion_sweep,1)
	var sweep_quote: Dictionary=swept.s.facility_quote(swept.w,"bed","p",["n","d"])
	checks.extension_cannot_cover_accepted_sweep=not sweep_quote.ok and not swept.w.facts.adaptations.has("bed")

func release() -> void:
	var x: Dictionary=fixture();var before: Array=x.w.facts.adaptations.bed.footprint.duplicate()
	var departure: Dictionary=walk(x,"p",[54,88]);for i: int in 2:tick(x)
	checks.actual_supported_exit=departure.support_seen and departure.arrived and departure.maximum_step<=0.201 and not x.w.facts.adaptations.has("bed")
	var next: String=x.s.request_move(x.w,"walker",1,x.fit.patient_cell)
	checks.released_post_reusable=next.is_empty()
	observations.release=departure
	var rotated: Dictionary=fixture("core:S49",true,1)
	var area: Array=rotated.fit.regions[1];var rect: Rect2=Rect2(area[0],area[1],area[2],area[3])
	checks.rotated_empty_post=rotated.reserve.is_empty() and rotated.s._dynamic_clear(rotated.w,"walker",1,rect,[],false,true) and not rotated.s._dynamic_clear(rotated.w,"walker",1,rect)

func groups() -> void:
	var x: Dictionary=fixture();var w: WorldState=x.w;var s: HospitalSpace=x.s
	w.facts.actors.follower=person("follower","core:S49",[40,73]);w.touch()
	var requested: String=s.request_group_move(w,"walker",["walker","follower"],1,[49,73])
	var crossed: bool=false;var clean: bool=true;var maximum: float=0.0
	for i: int in 100:
		var previous: Vector2=ConvoyTrail.point(w.facts.actors.walker.location.cell)
		tick(x)
		maximum=maxf(maximum,previous.distance_to(ConvoyTrail.point(w.facts.actors.walker.location.cell)))
		crossed=crossed or s.body_rectangle(w.facts.actors.walker).intersects(Rect2(44,73,1,1),false)
		for id: String in ["walker","follower"]:
			clean=clean and not s.overlaps_facility(w,id,"bed") and not s.body_rectangle(w.facts.actors[id]).intersects(s.body_rectangle(w.facts.actors.p),false)
		clean=clean and not s.body_rectangle(w.facts.actors.walker).intersects(s.body_rectangle(w.facts.actors.follower),false)
		if not w.facts.moves.has("walker"):break
	checks.group_actual_passage=requested.is_empty() and crossed and clean and maximum<=0.201 and s.at(w,"walker",1,[49,73]) and not w.facts.moves.has("walker")
func restoration() -> void:
	var x: Dictionary=fixture();x.s.request_floor_move(x.w,"walker",1,[49,73])
	for i: int in 8:tick(x)
	var frozen: Dictionary=x.w.freeze()
	var restored: Dictionary={"w":WorldState.new(frozen.duplicate(true)),"s":ObservedSpace.new(content)}
	checks.restore_exact_facts=restored.w.freeze()==frozen
	var post: Rect2=Rect2(44,73,1,1)
	checks.restore_soft_use_split=restored.s._dynamic_clear(restored.w,"walker",1,post,[],false,true) and not restored.s._dynamic_clear(restored.w,"walker",1,post)
	var moved: Dictionary=walk(restored,"walker",[49,73])
	var departed: Dictionary=walk(restored,"p",[54,88])
	checks.restore_actual_continuation=moved.arrived and moved.overlaps.is_empty() and departed.arrived and departed.overlaps.is_empty() and not restored.w.facts.adaptations.has("bed")
	observations.restore={"passage":moved,"release":departed}

func run_cases(c: HospitalContent, selected: Array) -> Dictionary:
	content=c
	for name: String in selected:
		match name:
			"BED-PASS":passage()
			"BED-CLAIM":claims()
			"BED-COLLISION":collision()
			"BED-EXPAND":expansion()
			"BED-RELEASE":release()
			"BED-GROUP":groups()
			"BED-RESTORE":restoration()
			"BED-BLUEPRINT":
				var suite: RefCounted=load("res://tests/acceptance/space.gd").new();suite.content=content
				var result: Dictionary=suite._bed_blueprint_contract()
				checks.built_bed_blueprints=result.ok;observations.blueprints=result
			"BED-TRANSIT":
				var result: Dictionary=load("res://tests/acceptance/bed_transit.gd").new().run(content)
				checks.merge(result.checks);observations.transit=result.observations
			_:return {"ok":false,"error":"Unknown explicit case: "+name}
	var failed: Array=[];for key: String in checks:
		if not checks[key]:failed.append(key)
	return {"ok":failed.is_empty(),"checks":checks,"failed":failed,"observations":observations,"scope":"Explicit initial bedside inputs plus real production movement/reservation/release. Separate CLIN cases cover clinical arrival and service."}
