extends "res://tests/acceptance/staff_fixtures.gd"
const Batch=preload("res://game/operations/environment_sample_batch.gd")
class FullBatch extends Batch:
 pass
class BrokenJob extends Batch.SampleJob:
 func run()->void:
  super.run()
  if not requests.is_empty():requests[0][Batch.RowSlot.OBSERVATION]=null

class CadenceObservations extends SeatObservations:
 var reads: Array = []
 func sample_at(world: WorldState, floor_id: int, cell: Array, actor_id: String = "") -> Dictionary:
  reads.append([world.sim_tick,floor_id,cell.duplicate(),actor_id])
  return super.sample_at(world,floor_id,cell,actor_id)

func fixture(canonical_floors:bool=true)->Dictionary:
 var x:Dictionary=_fixture({"cleaner":"cleaner"})
 if canonical_floors:preload("res://tests/acceptance/waiting_environment_sample.gd").new().canonical_floors(x.world)
 for i:int in 2:
  var v:Dictionary=_visit(x,"subject_%d"%i,[[40,78],[55,88]][i]);x.world.register_visit(v.id)
 x.e.waiting_life=x.l
 x.world.touch();x.p.ensure(x.world)
 return x

func observations(x:Dictionary,batch:RefCounted)->Dictionary:
 var before:Dictionary=x.world.freeze();var ids:Array=x.world.active_visit_ids()
 x.space.begin_route_query(x.world,{},false);x.e.begin_query(x.world)
 var prepared:bool=batch.prepare(x.world,x.e,ids,4,true)
 var output:Dictionary={};var direct:Dictionary={}
 var worker_rows:Array=batch._rows.values().filter(func(entry:Variant)->bool:return entry is Array)
 var first_default:Dictionary={}
 var shared_default:bool=true
 if prepared:batch.begin_apply()
 for id:String in ids:
  var experience:Dictionary=x.world.facts.patient_experience.experience.get(id,{})
  var a:Dictionary=x.world.facts.actors[x.world.facts.visits[id].actor_id]
  if not experience.is_empty() and int(experience.closed_tick)<0 and a.location.kind=="floor":
   var place:=Vector3i(int(a.location.floor_id),int(a.location.cell[0]),int(a.location.cell[1]))
   direct[id]=x.e.sample_at(x.world,place.x,[place.y,place.z])
   if prepared:
    var uses_default:bool=batch._rows[place] is bool
    output[id]=batch.consume(x.e,place)
    if uses_default:
     if first_default.is_empty():first_default=output[id]
     shared_default=shared_default and is_same(first_default,output[id]) and first_default.is_read_only() and first_default.sources.is_read_only()
 if prepared:batch.end_apply(x.e)
 x.e.end_query();x.space.end_route_query()
 var report:Dictionary=batch.report()
 var last:Dictionary=report.last_batch
 var owned_fallbacks:int=0
 for job:Dictionary in last.jobs:owned_fallbacks+=int(job.owned_fallback_checks)
 var rows_released:bool=batch._rows.is_empty() and worker_rows.all(func(row:Array)->bool:return row[Batch.RowSlot.COVERAGE]==null)
 return {"ok":output==direct and before==x.world.freeze() and x.world.validate(_content).is_empty() and rows_released and shared_default,"values":output,"direct_equal":output==direct,"readonly":before==x.world.freeze(),"rows_released":rows_released,"validation":x.world.validate(_content),"main_empty":last.get("main_empty_observations",0),"jobs":last.job_count,"owned_fallbacks":owned_fallbacks,"allocated_jobs":batch._jobs.size(),"worker_rows":worker_rows.size(),"consumed":report.consumed,"closed":x.space._route_queries.is_empty() and x.e._query_depth==0}

func matrix(modes:Array=[])->Dictionary:
 var rows:Array=[]
 if modes.is_empty():modes=["empty","mixed_light","floor_finish","dirt","separate_light_and_dirt","fractional","upper_floor","factory_before_floor_ensure","empty_completed_map","custom_batch","closed","non_floor"]
 for mode:String in modes:
  var factory_before_floor_ensure:bool=mode=="factory_before_floor_ensure"
  var x:Dictionary=fixture(not factory_before_floor_ensure);var expected:int=0 if factory_before_floor_ensure else 2
  var a:Dictionary=x.world.facts.actors.patient_subject_0
  if mode in ["range_outside","range_upgraded"]:
   _facility(x,"light","core:FUR19",[41,78]);a.location.cell=[41+int(_content.balance.environment.range_cells)+1,78]
   if mode=="range_upgraded":x.world.facts.research.append("core:R15");expected=1
  if mode=="mixed_light":_facility(x,"light","core:FUR19",[41,78]);expected=1
  if mode=="floor_finish":
   var m:Dictionary=_content.definition("renovation_materials","core:MAT01")
   var key:String=x.e._surface_key(1,a.location.cell,"floor")
   x.world.facts.environment.surfaces[key]={"floor_id":1,"cell":a.location.cell.duplicate(),"surface":"floor","edge":"","material_id":"core:MAT01","paid_cost":int(m.unit_price),"order_id":""};expected=1
  if mode=="dirt":x.e.spawn_dirt(x.world,"core:CL01","empty_batch","empty_batch:1",1,a.location.cell);expected=1
  if mode=="separate_light_and_dirt":
   _facility(x,"light","core:FUR19",[41,78])
   x.e.spawn_dirt(x.world,"core:CL01","empty_batch","empty_batch:1",1,[55,88])
   expected=0
  if mode=="fractional":a.location.cell=[40.75,78.25]
  if mode=="upper_floor":

   x.world.facts.floors.overrides["2"]={"plots":[[1,2]],"blocked":[],"doors":[],"paths":[]}
   x.world.facts.floors.completed_top_floor["1:2"]=2;a.location.floor_id=2
  if mode=="empty_completed_map":x.world.facts.floors.completed_top_floor.clear()
  if mode=="custom_batch":expected=0
  if mode=="closed":x.world.facts.patient_experience.experience.subject_0.closed_tick=0;expected=1
  if mode=="non_floor":a.location={"kind":"outside"};expected=1
  x.world.touch()
  var row:Dictionary=observations(x,FullBatch.new() if mode=="custom_batch" else Batch.new());row.case=mode
  row.ok=row.ok and row.closed and row.main_empty==expected
  if factory_before_floor_ensure:
   row.factory_fallback=not x.world.facts.floors.has("completed_top_floor") and row.values.keys()==["subject_0","subject_1"] and row.jobs==2 and row.owned_fallbacks==2 and row.consumed==2
   row.ok=row.ok and row.factory_fallback
  if mode=="mixed_light":row.ok=row.ok and row.values.subject_0.light and not row.values.subject_1.light and row.jobs==1
  if mode in ["range_outside","range_upgraded"]:row.ok=row.ok and row.values.subject_0.light==(mode=="range_upgraded")
  if mode=="dirt":row.ok=row.ok and not row.values.subject_0.clean and row.values.subject_1.clean
  if mode=="separate_light_and_dirt":row.ok=row.ok and row.values.subject_0.light and row.values.subject_0.clean and not row.values.subject_1.light and not row.values.subject_1.clean
  rows.append(row);x.e.waiting_life=null;x.l.environment=null
 return {"ok":rows.all(func(r:Dictionary)->bool:return r.ok),"rows":rows}

# These are observation coordinates, not actor relocations. The real input
# world remains valid; an outside point cannot occur as a valid live patient.
func guards()->Dictionary:
 var x:Dictionary=fixture();var rows:Array=[]
 _facility(x,"far_light","core:FUR19",[60,90]);x.world.touch();var before:Dictionary=x.world.freeze()
 x.e.begin_query(x.world);x.e._prepare_facility_sources(x.world);x.e._prepare_sample_sources(x.world)
 var bounds:Variant=x.e._prepare_observation_bounds(x.world,[1]);x.e._coverage_edges(x.world,1)
 for mode:String in ["outside_owned","out_of_grid","negative","missing_floor_bound","unknown_bounds","different_world"]:
  var point:Array=[40,78];var floor_id:int=1;var passed_bounds:Variant=bounds;var w:WorldState=x.world
  if mode=="outside_owned":point=[10,10]
  if mode=="out_of_grid":point=[96,78]
  if mode=="negative":point=[-1,78]
  if mode=="missing_floor_bound":floor_id=2
  if mode=="unknown_bounds":passed_bounds=null
  if mode=="different_world":w=WorldState.new(x.world.freeze())
  var batch:RefCounted=Batch.new();var requests:Array=[[floor_id,point,null,null]]
  var places:Dictionary={Vector3i(floor_id,point[0],point[1]):false}
  var pending:Array=batch._prepare_worker_requests(w,x.e,places,passed_bounds)
  var row:Dictionary={"case":mode,"pending_unchanged":pending==requests,"no_direct_result":requests[0][Batch.RowSlot.OBSERVATION]==null and requests[0][Batch.RowSlot.COVERAGE]==null,"world_legal":x.world.validate(_content),"readonly":before==x.world.freeze()}
  row.ok=row.pending_unchanged and row.no_direct_result and row.world_legal.is_empty() and row.readonly;rows.append(row)
 x.e.end_query();x.e.waiting_life=null;x.l.environment=null
 return {"ok":rows.all(func(r:Dictionary)->bool:return r.ok),"rows":rows,"scope":"Conservative helper guards on legal world and explicit calculation coordinates. No patient movement or outside-hospital body is fabricated."}

func live()->Dictionary:
 var x:Dictionary=fixture();var batch:RefCounted=Batch.new();var rows:Array=[]
 for state:String in ["empty","add_light","failed_light","remove_light","facts_replace","new_world"]:
  if state=="add_light":_facility(x,"light","core:FUR19",[41,78])
  if state=="failed_light":x.world.facts.facilities.light.failed=true
  if state=="remove_light":x.world.facts.facilities.erase("light");x.world.invalidate_geometry()
  if state=="facts_replace":x.world.facts=x.world.freeze()
  if state=="new_world":
   x.e.waiting_life=null;x.l.environment=null
   x=_bind(WorldState.new(x.world.freeze()));x.e.waiting_life=x.l
  var row:Dictionary=observations(x,batch);row.state=state
  row.ok=row.ok and row.closed and row.values.subject_0.light==(state=="add_light") and row.main_empty==(1 if state in ["add_light","failed_light"] else 2)
  rows.append(row)
 x.e.waiting_life=null;x.l.environment=null
 return {"ok":rows.all(func(r:Dictionary)->bool:return r.ok),"rows":rows}

func department_pair(broken:bool)->Dictionary:
 var input:Dictionary=fixture();_facility(input,"light","core:FUR19",[41,78]);input.world.touch()
 var a:Dictionary=_bind(WorldState.new(input.world.freeze()));var b:Dictionary=_bind(WorldState.new(input.world.freeze()))
 for x:Dictionary in [a,b]:
  x.e.waiting_life=x.l
  for id:String in x.world.active_visit_ids():x.world.facts.patient_experience.experience[id].next_anger_tick=0
 a.p.sample_workers_enabled=false
 b.p.sample_worker_tasks=1
 if broken:
  var batch:RefCounted=Batch.new();batch._content=_content;batch._jobs=[BrokenJob.new(_content)];b.p._worker_sample_batch=batch
 var before:Dictionary=a.world.freeze()
 a.p.sample(a.world);b.p.sample(b.world)
 var report:Dictionary=b.p.sample_worker_report()
 var result:Dictionary={"broken":broken,"complete_facts_equal":a.world.freeze()==b.world.freeze(),"rng_unchanged":before.rng==b.world.facts.rng,"main_empty":report.last_batch.main_empty_observations,"failed_batches":report.failed_batches,"consumed":report.consumed,"validation":b.world.validate(_content),"closed":b.space._route_queries.is_empty() and b.e._query_depth==0}
 result.ok=result.complete_facts_equal and result.rng_unchanged and result.validation.is_empty() and result.closed and result.main_empty==1 and result.failed_batches==int(broken) and result.consumed==(0 if broken else 2)
 for x:Dictionary in [input,a,b]:x.e.waiting_life=null;x.l.environment=null
 return result

# Exercise the production experience step with fixed environment readings.
# The standing visits and their tickets already exist at this boundary.
func experience_interval() -> Dictionary:
 var x: Dictionary = fixture()
 x.world.facts.actors.patient_subject_1.location.cell = [40.75,78.75]
 x.world.touch()
 _facility(x,"light","core:FUR19",[41,78])
 var batch_result: Dictionary = observations(x,Batch.new())
 var source := CadenceObservations.new()
 x.p.environment = source
 var world: WorldState = x.world
 var state: Dictionary = world.facts.patient_experience
 var first: Dictionary = state.experience.subject_0
 var second: Dictionary = state.experience.subject_1
 var due: int = int(first.next_anger_tick)
 var interval: int = roundi(10.0/WorldState.TICK_SECONDS)
 var random_before: Dictionary = world.facts.rng.duplicate(true)
 var visit: Dictionary = world.facts.visits.subject_0
 var previous_anger: float = float(visit.anger)
 var growth: float = float(_content.definition("patient_personalities",visit.personality_id).anger_growth_multiplier)
 var checks: Dictionary = {"batch_shared_location":batch_result.ok and batch_result.consumed==1 and batch_result.jobs==1}
 for tick: int in range(due-1,due+2*interval+1):
  world.facts.sim_tick = tick
  source.fallback = {"value":40 if tick==due else 80 if tick==due+interval else 60,"noise":1 if tick==due else 0,"clean":tick!=due,"status":"current"}
  if tick==due+2*interval:
   var from: Array = world.facts.actors[visit.actor_id].location.cell.duplicate()
   var reason: String = x.space.request_floor_move(world,visit.actor_id,1,[37,78])
   x.space.advance(world)
   checks.real_movement = reason.is_empty() and world.facts.moves.has(visit.actor_id) and world.facts.actors[visit.actor_id].location.cell!=from
  x.p.sample(world)
  if tick==due-1:
   checks.before_due = source.reads.is_empty() and first.environment_score==null and visit.anger==previous_anger
  if tick==due:
   checks.both_use_place = first.environment_score==40 and second.environment_score==40 and source.reads.size()==1
   checks.dirt_and_noise_once = is_equal_approx(float(visit.anger)-previous_anger,2.0*growth)
   previous_anger = float(visit.anger)
  if tick==due+interval:
   checks.latest_comfort = first.environment_score==80 and second.environment_score==80 and is_equal_approx(float(visit.anger)-previous_anger,0.8*growth)
   previous_anger = float(visit.anger)
  if tick==due+2*interval:
   checks.walking_only_main_queue = is_equal_approx(float(visit.anger)-previous_anger,1.0*growth)
 checks.rating_ignores_route = x.p.patient_rating(world,"subject_0").parts.environment==80.0 and second.environment_score==60
 checks.one_read_per_due_place = source.reads.size()==3 and source.reads[2]==[due+2*interval,1,[40,78],""] and first.next_anger_tick==due+3*interval and source.reads[0]==[due,1,[40,78],""] and source.reads[1]==[due+interval,1,[40,78],""]
 checks.staff_and_rng = state.staff_days["0"].cleaner.ticks==2*interval+2 and world.facts.rng==random_before
 var validation: String = world.validate(_content)
 x.e.waiting_life=null;x.l.environment=null
 return {"ok":not checks.values().has(false) and validation.is_empty(),"checks":checks,"reads":source.reads,"validation":validation}

func experience_phase_handoff() -> Dictionary:
 var x: Dictionary = fixture()
 var world: WorldState = x.world
 var now: int = world.sim_tick
 var records: Dictionary = world.facts.patient_experience.experience
 var due: int = records.subject_1.next_anger_tick
 var anger: float = world.facts.visits.subject_1.anger
 x.p.sample(world)
 world.facts.sim_tick = now+1
 var checks: Dictionary = {"departure_accepted":x.c.depart_visit(world,"subject_0")}
 x.p.sample(world)
 checks.phase_on_departure = records.subject_0.phase=="leaving" and records.subject_0.phase_started_tick==now+1 and records.subject_0.phase_totals.wait_gp==1
 checks.other_patient_waits = records.subject_1.next_anger_tick==due and world.facts.visits.subject_1.anger==anger
 var snapshot: Dictionary = world.freeze()
 world.facts.sim_tick = due+1
 x.p.sample(world)
 var next: int = due+1+roundi(10.0/WorldState.TICK_SECONDS)
 checks.overdue_settled_once = records.subject_1.next_anger_tick==next
 var settled: Dictionary = records.subject_1.duplicate(true)
 var settled_anger: float = world.facts.visits.subject_1.anger
 world.facts = snapshot
 world.facts.sim_tick = due+1
 x.p.sample(world)
 checks.restored_deadline = world.facts.patient_experience.experience.subject_1==settled and world.facts.visits.subject_1.anger==settled_anger
 checks.legal = world.validate(_content).is_empty()
 x.e.waiting_life=null;x.l.environment=null
 return {"ok":not checks.values().has(false),"checks":checks}

func preparation_reuse()->Dictionary:
 var x:Dictionary=fixture();var batch:RefCounted=Batch.new();var rows:Array=[];var worker_id:int=0
 for state:String in ["empty_cold","mixed","empty_warm","mixed_again"]:
  if state in ["mixed","mixed_again"]:_facility(x,"light","core:FUR19",[41,78])
  if state=="empty_warm":x.world.facts.facilities.erase("light");x.world.invalidate_geometry()
  var row:Dictionary=observations(x,batch);row.state=state
  var empty:bool=state in ["empty_cold","empty_warm"]
  row.ok=row.ok and row.closed and row.main_empty==(2 if empty else 1) and row.jobs==(0 if empty else 1)
  row.ok=row.ok and row.allocated_jobs==(0 if state=="empty_cold" else 1)
  row.ok=row.ok and row.worker_rows==(0 if empty else 1)
  if state=="mixed":worker_id=batch._jobs[0].get_instance_id()
  if state in ["empty_warm","mixed_again"]:row.ok=row.ok and batch._jobs[0].get_instance_id()==worker_id
  rows.append(row)
 x.e.waiting_life=null;x.l.environment=null
 return {"ok":rows.all(func(r:Dictionary)->bool:return r.ok),"rows":rows,"scope":"All observations equal native sample_at. Empty locations share a read-only result. Worker jobs are created for source-dependent locations and reused across batches."}

func guidance_wait_experience() -> Dictionary:
 var x: Dictionary = fixture()
 var world: WorldState = x.world
 var visit: Dictionary = world.facts.visits.subject_0
 var ticket: Dictionary = world.facts.tickets[visit.ticket_id]
 var guide := HospitalVisitQueues.new(_content,x.space)
 guide.ensure(world)
 guide.advance_waiting(world,visit,ticket)
 var checks: Dictionary = {"waiting_for_real_desk":guide.state(world,visit.id).get("phase","")=="wait_desk"}
 var growth: float = float(_content.definition("patient_personalities",visit.personality_id).anger_growth_multiplier)
 for waited: int in [199,200,450]:
  ticket.waited_ticks = waited
  visit.anger = 20.0
  x.p._apply_patient_sample(world,visit,{"value":50,"noise":0,"clean":true})
  var expected: float = 0.6 + (0.6 if waited>=200 else 0.0)
  checks[str(waited)] = is_equal_approx(visit.anger,20.0+growth*expected)
 x.e.waiting_life=null;x.l.environment=null
 return {"ok":not checks.values().has(false),"checks":checks}

func grouped_reasons() -> Dictionary:
 var x: Dictionary = fixture()
 var world: WorldState = x.world
 for i: int in 5:
  var visit: Dictionary = _visit(x,"reason_%d"%i,[36+2*i,78])
  world.register_visit(visit.id)
  visit.waiting_reason = ["缺少治疗包","缺少治疗包","设备故障","没有兼容床位","等待当班职员"][i]
 var before: Dictionary = world.freeze()
 var reasons: Array = x.p.summary(world).reasons
 var ids: Array = reasons.map(func(card: Dictionary) -> String: return card.id)
 var ok: bool = ids==["core:JC04","core:JC09","core:JC01"] and reasons[1].visit_ids.size()==2 and world.freeze()==before
 x.e.waiting_life=null;x.l.environment=null
 return {"ok":ok,"ids":ids}

func run_selected(c:HospitalContent,selected:Array)->Dictionary:
 _content=c;var cases:Dictionary={}
 for id:String in selected:
  if id=="ENV-EMPTY-MATRIX":cases[id]=matrix()
  elif id=="ENV-EMPTY-RANGE":cases[id]=matrix(["range_outside","range_upgraded"])
  elif id=="ENV-EMPTY-GUARDS":cases[id]=guards()
  elif id=="ENV-EMPTY-LIVE":cases[id]=live()
  elif id=="ENV-EMPTY-DEPARTMENT":
   var rows:Array=[department_pair(false),department_pair(true)];cases[id]={"ok":rows.all(func(r:Dictionary)->bool:return r.ok),"rows":rows}
  elif id=="ENV-EMPTY-PREPARATION":cases[id]=preparation_reuse()
  elif id=="ENV-EXPERIENCE-INTERVAL":cases[id]=experience_interval()
  elif id=="ENV-EXPERIENCE-PHASE":cases[id]=experience_phase_handoff()
  elif id=="ENV-GUIDANCE-WAIT":cases[id]=guidance_wait_experience()
  elif id=="ENV-GROUPED-REASONS":cases[id]=grouped_reasons()
  elif id=="ENV-WATER-CANDIDATES":cases[id]=preload("res://tests/acceptance/environment_water_candidates.gd").new().run(c)
  else:return {"ok":false,"unknown_case":id}
 return {"ok":not cases.is_empty() and cases.values().all(func(r:Dictionary)->bool:return r.ok),"cases":cases}
