extends Control

# Areas tab. Each location is an AreaRow scene node showing its own numbers and
# popularity; moving the stand is one PlayerData.set_area() call.

@onready var _money_label: Label = $Layout/Column/Header/Money
@onready var _notice: Label = $Layout/Column/Notice
@onready var _rows_box: VBoxContainer = $Layout/Column/Scroll/Rows

func _ready() -> void:
	for child: Node in _rows_box.get_children():
		if child is AreaRow:
			(child as AreaRow).notice_requested.connect(_set_notice)
	if not PlayerData.profile_updated.is_connected(_refresh):
		PlayerData.profile_updated.connect(_refresh)
	if not PlayerData.area_changed.is_connected(_on_area_changed):
		PlayerData.area_changed.connect(_on_area_changed)
	visibility_changed.connect(_on_visibility_changed)
	_refresh()

func _on_visibility_changed() -> void:
	if visible:
		_set_notice("")
		_refresh()

func _on_area_changed(_area: MapArea.AreaID) -> void:
	_set_notice("")
	_refresh()

func _set_notice(message: String) -> void:
	if _notice != null:
		_notice.text = message

func _refresh() -> void:
	if _money_label != null:
		_money_label.text = "Money: $%.2f" % PlayerData.money
