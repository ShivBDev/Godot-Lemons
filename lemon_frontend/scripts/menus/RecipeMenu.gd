extends Control

# Recipe tab. A row per recipe field lives in the scene, named after the
# PlayerData field it edits, with its own step/min/max/money metadata. This
# script binds the two step buttons and keeps the readouts in step.

class RowView:
	var field: String
	var step: float
	var minimum: float
	var maximum: float
	var is_money: bool
	var value_label: Label

@onready var _money_label: Label = $Layout/Column/Header/Money
@onready var _rows_box: VBoxContainer = $Layout/Column/Scroll/Rows

var _rows: Array[RowView] = []

func _ready() -> void:
	_bind_rows()
	if not PlayerData.profile_updated.is_connected(_refresh):
		PlayerData.profile_updated.connect(_refresh)
	visibility_changed.connect(_on_visibility_changed)
	_refresh()

func _on_visibility_changed() -> void:
	if visible:
		_refresh()

func _bind_rows() -> void:
	for child: Node in _rows_box.get_children():
		if not (child is HBoxContainer):
			continue
		var row: HBoxContainer = child as HBoxContainer
		var view: RowView = RowView.new()
		view.field = String(row.name)
		view.step = float(row.get_meta("step", 1.0))
		view.minimum = float(row.get_meta("min", 0.0))
		view.maximum = float(row.get_meta("max", 1.0))
		view.is_money = bool(row.get_meta("money", false))
		view.value_label = row.get_node("Value") as Label
		(row.get_node("Decrease") as Button).pressed.connect(_step.bind(view, -1.0))
		(row.get_node("Increase") as Button).pressed.connect(_step.bind(view, 1.0))
		_rows.append(view)

# --- State -> UI ---------------------------------------------------------

func _refresh() -> void:
	if _money_label == null:
		return
	_money_label.text = "Money: $%.2f" % PlayerData.money
	for row: RowView in _rows:
		if row.value_label == null:
			continue
		if row.is_money:
			row.value_label.text = "$%.2f" % float(PlayerData[row.field])
		else:
			row.value_label.text = str(int(PlayerData[row.field]))

# --- Input ---------------------------------------------------------------

func _step(row: RowView, direction: float) -> void:
	var current: float = float(PlayerData[row.field])
	var new_value: float = clampf(current + row.step * direction, row.minimum, row.maximum)
	if row.is_money:
		new_value = snappedf(new_value, 0.01)
	if is_equal_approx(current, new_value):
		return
	PlayerData[row.field] = new_value if row.is_money else int(round(new_value))
	PlayerData.profile_updated.emit()
