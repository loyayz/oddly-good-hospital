extends "res://game/operations/environment_sample_batch.gd"

# Correctness observation only. No elapsed-time measurements. The child script
# delegates the exact current empty-source decision to the canonical base so
# both full-seed and filtered-seed tests keep the same requests and job count.
const CanonicalBatch = preload("res://game/operations/environment_sample_batch.gd")
var captured_seed: Dictionary = {}
var shared_seed: bool = true

func _prepare_worker_requests(world: WorldState, source: HospitalEnvironment, places: Dictionary, bounds: Variant) -> Array:
	var canonical: RefCounted=CanonicalBatch.new()
	var pending: Array=canonical._prepare_worker_requests(world,source,places,bounds)
	return pending

func _prepare_coverage_seed(source: HospitalEnvironment, requests: Array) -> Dictionary:
	var seed: Dictionary=super._prepare_coverage_seed(source,requests)
	remember(seed)
	return seed

func remember(seed: Dictionary) -> void:
	captured_seed=seed
	shared_seed=true

func _run_job(index: int) -> void:
	if index==0:
		for number: int in _last_job_count():
			shared_seed=shared_seed and is_same(captured_seed,_jobs[number].environment.coverage_seed)
	super._run_job(index)

func _last_job_count() -> int:
	# Prepared live jobs own nonempty requests; older retained jobs were released.
	var count: int=0
	for job: RefCounted in _jobs:
		if not job.requests.is_empty():count+=1
	return count
