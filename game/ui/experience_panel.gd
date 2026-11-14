class_name HospitalExperiencePanel
extends HospitalActionPanel

func build_controls() -> void:
	heading("就诊体验")
	var summary: Dictionary = simulation.services.experience.summary(simulation.world)
	var rating: Dictionary = summary.hospital_rating
	note("最近 %d 个已结算日 · %d 个病例" % [rating.window_days,rating.samples])
	if rating.score!=null: note("医院评价 %.1f 分" % rating.score)
	note("星级积累中" if rating.stars==null else "%.1f 星" % rating.stars)
	for reason: Dictionary in summary.reasons:
		note("%s（%d人）：%s" % [reason.name,reason.visit_ids.size(),reason.reason])
	action("刷新评价与原因",rebuild)
