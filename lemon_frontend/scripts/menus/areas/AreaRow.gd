extends PanelContainer
class_name AreaRow

# One area card in the scene. It shows that area's numbers and its own
# popularity, and moves the stand when its button is pressed.

signal notice_requested(message: String)

@export var area_id: MapArea.AreaID = MapArea.AreaID.Neighborhood

const WARN_COLOR: Color = Color(0.55, 0.16, 0.10)
const FREE_COLOR: Color = Color(0.24, 0.42, 0.20)
const TIER_LOW_COLOR: Color = Color(0.45, 0.38, 0.30)
const TIER_MEDIUM_COLOR: Color = Color(0.72, 0.47, 0.08)
const TIER_HIGH_COLOR: Color = Color(0.20, 0.47, 0.22)

const TRAFFIC_LOW_MAX: float = 1.15
const TRAFFIC_MED_MAX: float = 1.60
const PRICE_LOW_MAX: float = 1.25
const PRICE_MED_MAX: float = 1.80

@onready var _icon: TextureRect = $Pad/Column/Head/Icon
@onready var _title_label: Label = $Pad/Column/Head/Title
@onready var _fee_badge: Label = $Pad/Column/Head/Fee
@onready var _blurb_label: Label = $Pad/Column/Blurb
@onready var _traffic_value: Label = $Pad/Column/Meta/TrafficPair/Value
@onready var _price_value: Label = $Pad/Column/Meta/PricePair/Value
@onready var _fee_value: Label = $Pad/Column/Meta/FeePair/Value
@onready var _popularity_label: Label = $Pad/Column/Popularity/Label
@onready var _popularity_bar: ProgressBar = $Pad/Column/Popularity/Bar
@onready var _move_button: Button = $Pad/Column/Move

var _area: MapArea = null

func _ready() -> void:
	_area = AreaCatalog.get_area(area_id)
	if _area == null:
		visible = false
		return
	if not _area.icon.is_empty():
		_icon.texture = load(_area.icon) as Texture2D
	_title_label.text = _area.display_name
	_blurb_label.text = _area.blurb
	_fee_badge.text = "Free" if _area.daily_fee <= 0.0 else "$%.2f / day" % _area.daily_fee
	_fee_badge.add_theme_color_override("font_color",
		FREE_COLOR if _area.daily_fee <= 0.0 else WARN_COLOR)
	_set_tier(_traffic_value, _tier_for(_area.traffic, TRAFFIC_LOW_MAX, TRAFFIC_MED_MAX))
	_set_tier(_price_value, _tier_for(_area.price_tolerance, PRICE_LOW_MAX, PRICE_MED_MAX))
	_fee_value.text = "free" if _area.daily_fee <= 0.0 else "$%.2f" % _area.daily_fee
	_fee_value.add_theme_color_override("font_color",
		FREE_COLOR if _area.daily_fee <= 0.0 else WARN_COLOR)
	_move_button.pressed.connect(_on_move_pressed)
	if not PlayerData.profile_updated.is_connected(refresh):
		PlayerData.profile_updated.connect(refresh)
	if not PlayerData.area_changed.is_connected(_on_area_changed):
		PlayerData.area_changed.connect(_on_area_changed)
	refresh()

func _on_area_changed(_area: MapArea.AreaID) -> void:
	refresh()

func refresh() -> void:
	var current: bool = area_id == PlayerData.current_area
	_move_button.text = "Working Here" if current else "Move Here"
	if not current and _area.daily_fee > 0.0:
		_move_button.text = "Move Here  ($%.2f / day)" % _area.daily_fee
	var unlocked: bool = _area_unlocked()
	# Moving has to leave enough in the till to still start the day.
	_move_button.disabled = current or not unlocked or not PlayerData.can_afford_area(area_id)
	if not current and not unlocked:
		_move_button.text = "Not Unlocked"
	_refresh_popularity()

func _area_unlocked() -> bool:
	match area_id:
		MapArea.AreaID.Neighborhood:
			return true
		MapArea.AreaID.City:
			return PlayerData.popularity_level(MapArea.AreaID.Neighborhood) >= 20
		MapArea.AreaID.Stadium:
			return PlayerData.popularity_level(MapArea.AreaID.City) >= 20
	return true

func _refresh_popularity() -> void:
	var level: int = PlayerData.popularity_level(area_id)
	var points: int = PlayerData.popularity_points(area_id)
	var goal: int = PlayerData.popularity_goal(area_id)
	if level >= Popularity.MAX_RANK or goal <= 0:
		_popularity_label.text = "Popularity  Rank %d / %d  -  top of this area" % [
			level, Popularity.MAX_RANK]
		_popularity_bar.max_value = 1.0
		_popularity_bar.value = 1.0
		return
	_popularity_label.text = "Popularity  Rank %d / %d  -  %d / %d points to next" % [
		level, Popularity.MAX_RANK, points, goal]
	_popularity_bar.max_value = float(goal)
	_popularity_bar.value = float(clampi(points, 0, goal))

func _on_move_pressed() -> void:
	if area_id == PlayerData.current_area:
		return
	if not PlayerData.can_afford_area(area_id):
		notice_requested.emit(
			"You cannot afford to set up in %s yet: $%.2f a day plus wages."
			% [_area.display_name, _area.daily_fee])
		return
	PlayerData.set_area(area_id)
	if _area.daily_fee > 0.0:
		notice_requested.emit(
			"Set up in %s. The $%.2f fee comes out up front when the day starts."
			% [_area.display_name, _area.daily_fee])
	else:
		notice_requested.emit("Set up in %s. No fee to work here." % _area.display_name)

func _tier_for(value: float, low_max: float, medium_max: float) -> String:
	if value < low_max:
		return "Low"
	if value < medium_max:
		return "Medium"
	return "High"

func _set_tier(label: Label, tier: String) -> void:
	label.text = tier
	label.add_theme_color_override("font_color", _tier_color(tier))

func _tier_color(tier: String) -> Color:
	if tier == "High":
		return TIER_HIGH_COLOR
	if tier == "Medium":
		return TIER_MEDIUM_COLOR
	return TIER_LOW_COLOR
