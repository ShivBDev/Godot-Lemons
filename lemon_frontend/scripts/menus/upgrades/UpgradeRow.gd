extends HBoxContainer
class_name UpgradeRow

# One upgrade row in the scene. It reads its definition from UpgradeCatalog by
# id and refreshes itself, so the menu never builds or tracks rows.

@export var upgrade_id: String = ""

@onready var _icon: TextureRect = $Icon
@onready var _name_label: Label = $Info/Name
@onready var _level_label: Label = $Info/Level
@onready var _description_label: Label = $Info/Description
@onready var _buy_button: Button = $Buy

func _ready() -> void:
	_buy_button.pressed.connect(_on_buy_pressed)
	if not PlayerData.profile_updated.is_connected(refresh):
		PlayerData.profile_updated.connect(refresh)
	refresh()

func refresh() -> void:
	var item: UpgradeItem = UpgradeCatalog.get_def(upgrade_id)
	if item == null:
		visible = false
		return
	_icon.texture = item.icon
	_name_label.text = item.display_name
	_description_label.text = item.description
	var level: int = PlayerData.get_upgrade_level(upgrade_id)
	_level_label.text = "Level %d / %d" % [level, item.max_level]
	var city_rank: int = PlayerData.popularity_level(UpgradeCatalog.SUPPLIES_UNLOCK_AREA)
	if not UpgradeCatalog.upgrade_unlocked(upgrade_id, city_rank):
		_level_label.text = UpgradeCatalog.unlock_text(upgrade_id)
		_buy_button.text = "Locked"
		_buy_button.disabled = true
		return
	if level >= item.max_level:
		_buy_button.text = "MAX"
		_buy_button.disabled = true
		return
	var cost: float = PlayerData.upgrade_cost(upgrade_id)
	_buy_button.text = "$%.2f" % cost
	_buy_button.disabled = PlayerData.money < cost

func _on_buy_pressed() -> void:
	PlayerData.buy_upgrade(upgrade_id)
