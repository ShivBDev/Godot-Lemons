extends Control

# Upgrades tab. Every row is an UpgradeRow scene node and keeps itself current
# from PlayerData; this script only owns the shared money line.

@onready var _money_label: Label = $Layout/Column/Header/Money

func _ready() -> void:
	if not PlayerData.profile_updated.is_connected(_refresh):
		PlayerData.profile_updated.connect(_refresh)
	_refresh()

func _refresh() -> void:
	if _money_label != null:
		_money_label.text = "Money: $%.2f" % PlayerData.money
