extends RefCounted
class_name StaffCatalog

# Day hires. One StaffMember resource per worker, loaded on first use.

const STAFF_DIRECTORY: String = "res://scripts/data/staff/staff_members"
const AD_TRAFFIC: float = 1.85

static var _workers: Array[StaffMember] = []
static var _workers_by_id: Dictionary[StaffMember.STAFF_ID, StaffMember] = {}

static func _ensure_loaded() -> void:
	if not _workers.is_empty():
		return
	for file_name: String in ResourceLoader.list_directory(STAFF_DIRECTORY):
		if file_name.get_extension() not in ["tres", "res"]:
			continue
		var worker: StaffMember = ResourceLoader.load(STAFF_DIRECTORY.path_join(file_name)) as StaffMember
		if worker == null:
			continue
		_workers.append(worker)
		_workers_by_id[worker.id] = worker
	_workers.sort_custom(func(first: StaffMember, second: StaffMember) -> bool:
		return int(first.id) < int(second.id))

static func all() -> Array[StaffMember]:
	_ensure_loaded()
	return _workers

static func get_def(id: StaffMember.STAFF_ID) -> StaffMember:
	_ensure_loaded()
	return _workers_by_id.get(id, null)

static func has_worker(id: StaffMember.STAFF_ID) -> bool:
	return get_def(id) != null

static func daily_cost(id: StaffMember.STAFF_ID) -> float:
	var worker: StaffMember = get_def(id)
	return 0.0 if worker == null else worker.wage

static func name_of(id: StaffMember.STAFF_ID) -> String:
	var worker: StaffMember = get_def(id)
	return "Unknown" if worker == null else worker.display_name
