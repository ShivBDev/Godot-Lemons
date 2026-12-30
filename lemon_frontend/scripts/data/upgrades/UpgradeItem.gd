class_name UpgradeItem
extends Resource

# One purchasable upgrade. The .tres files beside this script are the catalog:
# adding an upgrade means adding a resource, never editing a table in code.

enum Group { THE_STAND, STORAGE, SUPPLIES }
enum Stat {
	PITCHER_CAPACITY,
	BREW_TIME,
	SERVE_TIME,
	SPAWN_INTERVAL,
	ICE_PER_DAY,
	ICE_MELT_SAVE,
	LEMON_SHELF_LIFE,
	LEMON_CAPACITY,
	SUGAR_CAPACITY,
	ICE_CAPACITY,
	CUP_CAPACITY,
}
enum Mode { ADD, MULTIPLY }

@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
@export var group: Group = Group.THE_STAND
@export var sort_order: int = 0
@export var max_level: int = 1
@export var base_cost: float = 0.0
@export var cost_growth: float = 1.0
@export var icon: Texture2D = null
@export var stat: Stat = Stat.PITCHER_CAPACITY
@export var mode: Mode = Mode.ADD
@export var per_level: float = 0.0
@export var min_value: float = 0.0

# Heading the row sits under in the upgrades menu.
func group_name() -> String:
	match group:
		Group.STORAGE:
			return "Storage"
		Group.SUPPLIES:
			return "Supplies"
	return "The Stand"

# The stat name Inventory and DaySimulation ask UpgradeCatalog for.
func stat_key() -> String:
	return String(Stat.keys()[stat]).to_lower()

func is_multiplier() -> bool:
	return mode == Mode.MULTIPLY

# Cost of buying the level AFTER the given (already owned) level.
func cost_at_level(owned_level: int) -> float:
	return base_cost * pow(cost_growth, float(clampi(owned_level, 0, max_level)))
