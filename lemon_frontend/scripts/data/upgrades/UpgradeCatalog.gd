extends RefCounted
class_name UpgradeCatalog

# Every upgrade definition is an UpgradeItem resource in ITEM_DIRECTORY, loaded
# once on first use. Callers keep the small static API below, so gameplay code
# never touches the resource files directly.

const ITEM_DIRECTORY: String = "res://scripts/data/upgrades/items"

# The upgrade that owns the passive ice machine. Inventory reads this to know
# that ice production is zero until the machine has actually been bought.
const ICE_MAKER_ID: String = "ice_maker"

# Supplies are reputation-gated: a stand has to be known in the city before
# the wholesaler will sell it the counter-measures. Stand and Storage upgrades
# stay open from day one.
const SUPPLIES_UNLOCK_AREA: MapArea.AreaID = MapArea.AreaID.City
const SUPPLIES_UNLOCK_RANK: int = 5

static var _items: Array[UpgradeItem] = []
static var _items_by_id: Dictionary[String, UpgradeItem] = {}

static func _ensure_loaded() -> void:
	if not _items.is_empty():
		return
	for file_name: String in ResourceLoader.list_directory(ITEM_DIRECTORY):
		if file_name.get_extension() not in ["tres", "res"]:
			continue
		var item: UpgradeItem = ResourceLoader.load(ITEM_DIRECTORY.path_join(file_name)) as UpgradeItem
		if item == null or item.id.is_empty():
			continue
		_items.append(item)
		_items_by_id[item.id] = item
	_items.sort_custom(func(first: UpgradeItem, second: UpgradeItem) -> bool:
		return first.sort_order < second.sort_order)

# Every definition, in catalog order.
static func all() -> Array[UpgradeItem]:
	_ensure_loaded()
	return _items

# One definition, or null when the id is unknown. Safe on old saves that
# reference an upgrade removed from the catalog.
static func get_def(id: String) -> UpgradeItem:
	_ensure_loaded()
	return _items_by_id.get(id, null)

static func has_def(id: String) -> bool:
	return get_def(id) != null

static func max_level_of(id: String) -> int:
	var item: UpgradeItem = get_def(id)
	return 0 if item == null else item.max_level

# Cost of buying the level AFTER the given (already owned) level.
static func cost_for(id: String, level: int) -> float:
	var item: UpgradeItem = get_def(id)
	return 0.0 if item == null else item.cost_at_level(level)

static func is_maxed(id: String, level: int) -> bool:
	var item: UpgradeItem = get_def(id)
	return true if item == null else level >= item.max_level

static func unlock_rank(id: String) -> int:
	var item: UpgradeItem = get_def(id)
	if item == null or item.group != UpgradeItem.Group.SUPPLIES:
		return 0
	return SUPPLIES_UNLOCK_RANK

static func upgrade_unlocked(id: String, city_rank: int) -> bool:
	return city_rank >= unlock_rank(id)

static func unlock_text(id: String) -> String:
	return "Locked: reach City popularity rank %d" % unlock_rank(id)

# Reads a level out of a saved {id: level} dictionary without ever erroring.
static func level_of(levels: Dictionary, id: String) -> int:
	var raw: Variant = levels.get(id, 0)
	if not (raw is int or raw is float):
		return 0
	return clampi(roundi(float(raw)), 0, max_level_of(id))

# Adds up every owned upgrade that contributes to stat_name, then applies that
# stat's floor (the highest min_value among the effects that set one).
static func stat_value(stat_name: String, base_value: float, levels: Dictionary) -> float:
	var value: float = base_value
	var floor_value: float = 0.0
	for item: UpgradeItem in all():
		if item.stat_key() != stat_name:
			continue
		var level: int = level_of(levels, item.id)
		if level <= 0:
			continue
		value = value * pow(item.per_level, float(level)) if item.is_multiplier() \
			else value + item.per_level * float(level)
		if item.is_multiplier():
			floor_value = maxf(floor_value, item.min_value)
	if floor_value > 0.0:
		value = maxf(value, floor_value)
	return value

# Convenience wrappers for the four sim stats.
static func effective_pitcher_capacity(base_value: float, levels: Dictionary) -> int:
	return int(round(maxf(1.0, stat_value("pitcher_capacity", base_value, levels))))

static func effective_brew_time(base_value: float, levels: Dictionary) -> float:
	return maxf(0.1, stat_value("brew_time", base_value, levels))

static func effective_serve_time(base_value: float, levels: Dictionary) -> float:
	return maxf(0.05, stat_value("serve_time", base_value, levels))

static func effective_spawn_interval(base_value: float, levels: Dictionary) -> float:
	return maxf(0.2, stat_value("spawn_interval", base_value, levels))
