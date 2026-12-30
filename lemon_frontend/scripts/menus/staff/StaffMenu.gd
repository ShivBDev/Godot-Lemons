extends Control

# Staff tab. Each hire is a StaffRow scene node that toggles itself; this script
# owns the shared money and notice lines and summarises tomorrow's wages.

@onready var _money_label: Label = $Layout/Column/Header/Money
@onready var _notice: Label = $Layout/Column/Notice
@onready var _rows_box: VBoxContainer = $Layout/Column/Scroll/Rows

func _ready() -> void:
	for child: Node in _rows_box.get_children():
		if child is StaffRow:
			(child as StaffRow).notice_requested.connect(_set_notice)
	if not PlayerData.profile_updated.is_connected(_refresh):
		PlayerData.profile_updated.connect(_refresh)
	visibility_changed.connect(_on_visibility_changed)
	_refresh()

func _on_visibility_changed() -> void:
	if visible:
		_set_notice("")
		_refresh()

func _set_notice(message: String) -> void:
	if _notice != null:
		_notice.text = message

func _refresh() -> void:
	if _money_label == null:
		return
	_money_label.text = "Money: $%.2f" % PlayerData.money
	var wage: float = PlayerData.staff_daily_wage()
	if wage > 0.0 and _notice != null and _notice.text.is_empty():
		_notice.text = "Tomorrow's wages if you leave them on: $%.2f." % wage
