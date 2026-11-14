extends RefCounted
func _total_ok(c: NavigationCache) -> bool:
 c.total_charge()
 var body: int=0;var graph: int=0;var query: int=0;var floor_charge: int=0;var source: int=0
 for e: Dictionary in c._body_entries.values():body+=int(e.charge)
 for e: Dictionary in c._entries.values():graph+=int(e.charge);query+=int(e.get("query_charge",0))
 for e: Dictionary in c._floor_geometries.values():floor_charge+=int(e.charge)
 for e: Dictionary in c._sources.values():source+=int(e.charge)
 return body==c._body_charged and graph==c._charged and query==c._query_charged and floor_charge==c._floor_charged and source==c._source_charged and c.total_charge()==body+graph+query+floor_charge+source and mini(mini(body,graph),mini(query,mini(floor_charge,source)))>=0
func _cold(content: HospitalContent,w: WorldState,a: Dictionary) -> RouteClearance:
 var s: HospitalSpace=HospitalSpace.new(content)
 return RouteClearance.new(s,w,a,1,[],{},false,s._navigation.floor_source(s,w,1))
func _equivalent(a: RouteClearance,b: RouteClearance) -> bool:
 if a._size!=b._size or a._doors!=b._doors:return false
 for y: int in range(65,90):
  for x: int in range(33,60):
   if a.reason(Vector2i(x,y))!=b.reason(Vector2i(x,y)):return false
   if a.sweep_reason(Vector2(x,y),Vector2(x+0.5,y))!=b.sweep_reason(Vector2(x,y),Vector2(x+0.5,y)):return false
 return true
func _temporary(s: HospitalSpace,facts: Dictionary) -> WeakRef:
 var w: WorldState=WorldState.new(facts.duplicate(true))
 s.navigation.structural_clearance(w,w.facts.actors.body_actor,1)
 return weakref(w)
func run(suite: RefCounted) -> Dictionary:
 var sim: HospitalSimulation=suite._fixture();suite._add_actor(sim,"body_actor","core:S49",[35,70]);suite._add_actor(sim,"body_other","core:S49",[40,80])
 var w: WorldState=sim.world;var a: Dictionary=w.facts.actors.body_actor;var s: HospitalSpace=HospitalSpace.new(suite.content);var c: NavigationCache=s._navigation;var checks: Dictionary={"initial_world_valid":w.validate(suite.content).is_empty()};var before: Dictionary=w.freeze()
 var q: RouteClearance=s.navigation.structural_clearance(w,a,1);var again: RouteClearance=s.navigation.structural_clearance(w,a,1)
 checks.no_graph_resident_hit=c._entries.is_empty() and c._body_entries.size()==1 and q==again and c.body_stats.builds==1 and c.body_stats.hits==1
 checks.body_accounting_deferred=c._body_charged==0 and int(c._body_entries.values()[0].charge)==0
 var first_charge: int=c.total_charge()
 checks.explicit_body_accounting_stable=first_charge>0 and c._body_charged>0 and c.total_charge()==first_charge and _total_ok(c)
 var hits_before: int=int(c.body_stats.hits)
 var expected_reason: String=RouteClearance.new(s,w,a,1,[],{},true,c.floor_source(s,w,1),q).reason(Vector2i(35,70))
 checks.unscoped_point_reuses_body=s.static_reason(w,a,1,Vector2i(35,70))==expected_reason and s.static_reason(w,a,1,Vector2i(35,70))==expected_reason and c._entries.is_empty() and c.body_stats.builds==1 and int(c.body_stats.hits)==hits_before+2
 checks.static_cold_equal=_equivalent(q,_cold(suite.content,w,a)) and not q.source.has("occupancy") and q._reservations.is_empty() and before==w.freeze()
 var proxy: Dictionary=a.duplicate(true);proxy._convoy_body=s.body(a).duplicate(true);proxy._convoy_body.width_m=float(proxy._convoy_body.width_m)+0.01
 var full: RouteClearance=s.navigation.structural_clearance(w,proxy,1)
 checks.same_id_full_body_cold_equal=_equivalent(full,_cold(suite.content,w,proxy))
 var source: Dictionary=c.floor_source(s,w,1)
 checks.equal_traversal_capability_shared=(full==q)==(c._traversal_shape(s,a,[0,0])==c._traversal_shape(s,proxy,[0,0]))
 proxy=a.duplicate(true);proxy._convoy_size=s.clearance(a)
 var explicit: RouteClearance=s.navigation.structural_clearance(w,proxy,1)
 checks.equal_explicit_clearance_shared=explicit==q and _equivalent(explicit,q)
 proxy=ConvoyTrail.proxy(w,{"actor_id":a.id,"convoy":{"size":s.clearance(a)+1,"shift":0.0}})
 var wide: RouteClearance=s.navigation.structural_clearance(w,proxy,1)
 checks.proxy_size_separate=wide._size==s.clearance(a)+1 and wide!=explicit and _equivalent(wide,_cold(suite.content,w,proxy))
 proxy=a.duplicate(true);proxy.posture="lying"
 var lying: RouteClearance=s.navigation.structural_clearance(w,proxy,1)
 checks.posture_cold_equal=_equivalent(lying,_cold(suite.content,w,proxy))
 var entries: int=c._body_entries.size()
 var group: RouteClearance=s.navigation.structural_clearance(w,a,1,[a.id,"body_other"],{"body_other":[1,0]})
 var offset: RouteClearance=s.navigation.structural_clearance(w,a,1,[],{"unused":[0,0]})
 checks.group_offset_fallback=c._body_entries.size()==entries and group._members.size()==1 and offset!=q
 var restored: WorldState=WorldState.new(w.freeze());var restored_actor: Dictionary=restored.facts.actors.body_actor
 checks.equal_cross_world=s.navigation.structural_clearance(restored,restored_actor,1)==q
 restored.facts.floors.overrides["1"].blocked.append([36,70]);restored.touch()
 var edited: RouteClearance=s.navigation.structural_clearance(restored,restored_actor,1)
 checks.static_replace=edited!=q and not edited.reason(Vector2i(36,70)).is_empty() and q.reason(Vector2i(36,70)).is_empty() and _total_ok(c)
 var matching: WorldState=WorldState.new(w.freeze())
 var matching_query: RouteClearance=s.navigation.structural_clearance(matching,matching.facts.actors.body_actor,1)
 var different: WorldState=WorldState.new(w.freeze());different.facts.floors.overrides["1"].blocked.append([37,70])
 checks.same_revision_different_world=different.geometry_revision==matching.geometry_revision and matching_query.reason(Vector2i(37,70)).is_empty() and not s.navigation.structural_clearance(different,different.facts.actors.body_actor,1).reason(Vector2i(37,70)).is_empty()
 var back: RouteClearance=s.navigation.structural_clearance(w,a,1)
 checks.return_original_source=_equivalent(back,q) and _total_ok(c)
 # Permission test uses the real reservation owner API, not cached metadata.
 var built: CommandResult=suite._command(sim,"build_facility",{"id":"body_machine","definition_id":"core:M37","floor_id":1,"cell":[46,76]})
 var reserve: String=sim.space.reserve_facility(w,"body_machine","body_other","body_other") if built.accepted else "build failed"
 var permission_space: HospitalSpace=HospitalSpace.new(suite.content)
 var static_before: RouteClearance=permission_space.navigation.structural_clearance(w,a,1)
 var denied: Array=RouteClearance.capture_reservation_regions(w,a.id,1)
 var use_point: Vector2i=Vector2i(w.facts.facilities.body_machine.patient_cell[0],w.facts.facilities.body_machine.patient_cell[1])
 var denied_point: String=permission_space.static_reason(w,a,1,use_point)
 checks.unscoped_live_reservation=not denied_point.is_empty() and denied_point==RouteClearance.new(permission_space,w,a,1,[],{},true).reason(use_point)
 var live_before: RouteClearance=permission_space._navigation.clearance(permission_space,w,1,a)
 permission_space.grant_facility_access(w,"body_machine",a.id)
 var live_after: RouteClearance=permission_space._navigation.clearance(permission_space,w,1,a)
 var allowed: Array=RouteClearance.capture_reservation_regions(w,a.id,1)
 checks.unscoped_permission_change=permission_space.static_reason(w,a,1,use_point).is_empty() and permission_space.static_reason(w,a,1,use_point)==RouteClearance.new(permission_space,w,a,1,[],{},true).reason(use_point)
 checks.live_permission_not_cached=built.accepted and reserve.is_empty() and denied.size()>allowed.size() and live_before._reservations.size()>live_after._reservations.size() and _equivalent(static_before,permission_space.navigation.structural_clearance(w,a,1))
 var allowed_graph: FloorNavigation=permission_space._navigation.graph(permission_space,w,1,a,[],{})
 checks.no_forbidden_region_borrows_graph=live_after==allowed_graph.geometry
 checks.static_body_promoted_to_graph=allowed_graph.geometry==static_before
 var held: RouteClearance=s.navigation.structural_clearance(w,a,1)
 c.total_charge()
 var charged: int=c._body_charged
 c._trim_source_payloads(0)
 checks.source_only_eviction=c._sources.is_empty() and c._source_charged==0 and c._body_charged==charged and _total_ok(c)
 # Retire only the raw floor owner, just as the existing floor-static pressure case.
 c._floor_geometries.clear();c._floor_charged=0
 checks.floor_owner_released_body_still_accounted=c._body_charged==charged and _total_ok(c) and _equivalent(held,_cold(suite.content,w,a))
 var weak: WeakRef=_temporary(s,w.freeze());c._prune_sources()
 checks.no_strong_world=weak.get_ref()==null and _total_ok(c)
 c._trim(0);checks.zero_trim=c.total_charge()==0 and _total_ok(c)
 checks.final_world_valid=w.validate(suite.content).is_empty()
 var result: Dictionary={"ok":not checks.values().has(false),"checks":checks,"validation":w.validate(suite.content)}
 sim.dispose();return result
