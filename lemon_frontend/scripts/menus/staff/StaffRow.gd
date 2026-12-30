extends HBoxContainer
class_name StaffRow

# One hire row in the scene. It fills itself from StaffCatalog and toggles the
# hire directly; the menu only shows the shared money and notice lines.

signal notice_requested(message: String)

@export var staff_id: StaffMember.STAFF_ID = StaffMember.STAFF_ID.SERVER

@onready var _icon: TextureRect = $Icon
@onready var _name_label: Label = $Info/Name
@onready var _blurb_label: Label = $Info/Blurb
@onready var _meta_label: Label = $Info/Meta
@onready var _hire_button: Button = $Hire

func _ready() -> void:
	var worker: StaffMember = StaffCatalog.get_def(staff_id)
	if worker != null:
		if not worker.icon.is_empty():
			_icon.texture = load(worker.icon) as Texture2D
		_name_label.text = worker.display_name
		_blurb_label.text = worker.blurb
	_hire_button.pressed.connect(_on_toggle_pressed)
	if not PlayerData.profile_updated.is_connected(refresh):
		PlayerData.profile_updated.connect(refresh)
	refresh()

func refresh() -> void:
	var hired: bool = PlayerData.is_hired(staff_id)
	var cost: float = StaffCatalog.daily_cost(staff_id)
	_hire_button.text = "Hired" if hired else "Hire"
	# Locked only when taking someone on is what you cannot afford; switching
	# an existing hire off is always allowed.
	_hire_button.disabled = not hired and not PlayerData.can_afford_hire(staff_id)
	_meta_label.text = "$%.2f / day - %s" % [cost, "on for tomorrow" if hired else "off"]

func _on_toggle_pressed() -> void:
	if not PlayerData.is_hired(staff_id) and not PlayerData.can_afford_hire(staff_id):
		notice_requested.emit("You cannot afford %s on top of today's costs."
			% StaffCatalog.name_of(staff_id))
		return
	var now_hired: bool = PlayerData.toggle_hire(staff_id)
	if now_hired:
		notice_requested.emit("%s is hired. Their wage comes out up front when the day starts."
			% StaffCatalog.name_of(staff_id))
	else:
		notice_requested.emit("%s is off the roster." % StaffCatalog.name_of(staff_id))
	refresh()
