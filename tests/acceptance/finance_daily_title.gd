extends RefCounted

func run(content: HospitalContent) -> Dictionary:
	var checks: Dictionary = {}
	var world: WorldState = HospitalFactory.create(HospitalSnapshots.uuid(),"日末工资",false,content)
	HospitalFactory._add_staff(world,"doctor","医生","doctor",[38,90],content)
	var finance: FinanceService = FinanceService.new(content,HospitalSpace.new(content))
	finance.ensure(world)
	var doctor: Dictionary = world.facts.staff.doctor
	world.facts.sim_tick = 9000
	HospitalFactory._add_staff(world,"cleaner","半日清洁员","cleaner",[42,90],content)
	finance.ensure(world,["cleaner"])
	doctor.title_id = "core:DT02"
	var staff_before: Dictionary = world.facts.staff.duplicate(true)
	finance.settle(world)
	checks.no_per_tick_payroll_mutation = world.facts.staff==staff_before
	checks.current_title_projection = finance.pending_wage_numerator(doctor,8999)==90*18000
	var frozen: Dictionary = world.freeze()
	var restored: WorldState = WorldState.new(frozen.duplicate(true))
	var restored_finance: FinanceService = FinanceService.new(content,HospitalSpace.new(content))
	restored_finance.ensure(restored)
	checks.midday_restore = restored.freeze()==frozen and restored_finance.pending_wage_numerator(restored.facts.staff.doctor,17999)==180*18000
	world.facts.sim_tick = 17999
	finance.settle(world)
	checks.final_title_whole_day = world.facts.ledger.entries["doctor:wages_day_1"].cost==180
	checks.actual_half_day = world.facts.ledger.entries["cleaner:wages_day_1"].cost==35
	checks.settled_boundary = doctor.wage_settled_tick==17999 and doctor.wage_remainder==0
	var settled: Dictionary = world.freeze()
	finance.settle(world)
	checks.day_end_idempotent = world.freeze()==settled
	checks.current_snapshot_valid = finance.validate(world).is_empty()
	world.facts.sim_tick = 35999
	doctor.title_id = "core:DT03"
	finance.settle(world)
	checks.next_day_final_title = world.facts.ledger.entries["doctor:wages_day_2"].cost==230 and world.facts.ledger.entries["cleaner:wages_day_2"].cost==70
	var late: WorldState = HospitalFactory.create(HospitalSnapshots.uuid(),"一tick工资与离职",false,content)
	late.facts.sim_tick = 17999
	HospitalFactory._add_staff(late,"late","末tick入职","doctor",[38,90],content)
	var closing: FinanceService = FinanceService.new(content,HospitalSpace.new(content))
	closing.ensure(late)
	closing.settle(late)
	checks.last_tick_included = late.facts.ledger.entries["late:wages_day_1"].cost==0 and late.facts.staff.late.wage_remainder==140
	late.facts.sim_tick = 18000
	var left: CommandResult = closing.settle_departure(late,"late")
	checks.departure_ceil = left.accepted and late.facts.ledger.entries["late:wages_departure"].cost==1 and late.facts.staff.late.wage_remainder==0
	var departed: Dictionary = late.freeze()
	closing.settle_departure(late,"late")
	closing.settle(late)
	checks.departure_idempotent = late.facts.staff==departed.staff and late.facts.ledger==departed.ledger
	var tiny: WorldState = HospitalFactory.create(HospitalSnapshots.uuid(),"日末零头跨日",false,content)
	tiny.facts.sim_tick = 17999
	HospitalFactory._add_staff(tiny,"tiny","零头员工","doctor",[38,90],content)
	var carry: FinanceService = FinanceService.new(content,HospitalSpace.new(content))
	carry.ensure(tiny)
	carry.settle(tiny)
	tiny.facts.sim_tick = 35999
	tiny.facts.staff.tiny.title_id = "core:DT02"
	carry.settle(tiny)
	checks.old_remainder_not_repriced = tiny.facts.ledger.entries["tiny:wages_day_2"].cost==180 and tiny.facts.staff.tiny.wage_remainder==140
	return {"ok":not false in checks.values(),"details":checks}
