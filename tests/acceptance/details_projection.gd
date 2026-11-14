extends "res://tests/acceptance/clinical_fixtures.gd"

const App = preload("res://game/app/app_root.gd")

func run(t, content: HospitalContent) -> void:
	_content = content
	_cache = t.checkpoints(content,"res://tests/acceptance/clinical_fixtures.gd",self)
	var started: int = Time.get_ticks_msec()
	var ready: bool = await _ensure_boundary(t,"gp_started") and await _ensure_boundary(t,"outpatient_started")
	t.preparation_elapsed(started)
	if not ready:
		t.check("CORE-47",false,{"fixture_prerequisites":_fixture_failures})
		_dispose_simulations()
		return
	var c: Dictionary = _copy("outpatient_started")
	var early: Dictionary = _snapshots.gp_started
	# Legal archived input rows use an unserved visit and an outside actor.
	# They are display inputs; no earlier discharge is under test here.
	_add_archived_inputs(c.world,early,3)
	var validation: String = c.world.validate(content)
	var actual = _app(c)
	var visit: Dictionary = _visit(c)
	actual._selected_actor = visit.actor_id
	var before: Dictionary = c.world.freeze()
	actual._update_details()
	var first: String = actual._details.text
	var actor: Dictionary = c.world.facts.actors[visit.actor_id]
	var symptoms: Dictionary = content.definition("treatment_bindings",actor.body_binding_id).get("symptom_envelope",{})
	var body: Dictionary = content.definition("species",actor.species_id).body
	var dimensions: String = "宽 %.1f米 · 深 %.1f米 · 高 %.1f米" % [maxf(body.width_m,symptoms.get("width_m",0)),maxf(body.depth_m,symptoms.get("depth_m",0)),maxf(body.height_m,symptoms.get("height_m",0))]
	var checks: Dictionary = {"current_body":first.contains(dimensions),"named_patient":first.contains(actor.name),"only_selected":not first.contains("历史病例"),"remaining":first.contains("剩余 "),"readonly":before==c.world.freeze()}
	for tick: int in 13: _tick(c)
	actual._update_details()
	checks.progress_updated = actual._details.text!=first
	before = c.world.freeze()
	actual._selected_actor = "details_history_00"
	actual._update_details()
	var archived: String = actual._details.text
	checks.archived_summary = archived.contains("历史病例00") and archived.contains("已离院") and archived.contains("已安排友好转诊") and not archived.contains("历史病例01") and not archived.contains("剩余 ")
	actual._details.visible = false
	actual._clock.text = ""
	actual._update_details()
	checks.hidden = actual._details.text==archived and actual._clock.text.contains(c.world.clock_text()) and actual._clock.text.contains("资金 %d" % HospitalLedger.balance(c.world))
	checks.readonly = checks.readonly and before==c.world.freeze()
	checks.subminute = HospitalActionPanel.hospital_duration(1)=="不足1分钟" and HospitalActionPanel.hospital_duration(12)=="不足1分钟" and HospitalActionPanel.hospital_duration(13)=="2 医院分钟" and HospitalActionPanel.hospital_duration(25)=="2 医院分钟"
	actual.free()
	_dispose_simulations()
	t.check("CORE-47",validation.is_empty() and not checks.values().has(false),{"validation":validation,"checks":checks})

func _add_archived_inputs(world: WorldState, early: Dictionary, count: int) -> void:
	var template: Dictionary = early.facts.visits[early.visit_id]
	var actor_template: Dictionary = early.facts.actors[template.actor_id]
	for index: int in count:
		var id: String = "details_history_%02d"%index
		var visit: Dictionary = template.duplicate(true)
		visit.merge({"id":id,"actor_id":id,"arrival_key":id,"phase":"departed","ticket_id":"","final_result":"referred","departed_tick":world.sim_tick,"departure_recorded":true},true)
		var actor: Dictionary = actor_template.duplicate(true)
		actor.merge({"id":id,"name":"历史病例%02d"%index,"location":{"kind":"outside"}},true)
		world.facts.actors[id] = actor
		world.facts.visits[id] = visit
		world.facts.arrival_receipts[id] = id

func _app(c: Dictionary):
	var app = App.new()
	app._content = _content
	app._simulation = c.sim
	app._session = GameSession.new(c.sim,"details-projection")
	app._clock = Label.new()
	app.add_child(app._clock)
	app._details = RichTextLabel.new()
	app.add_child(app._details)
	return app
