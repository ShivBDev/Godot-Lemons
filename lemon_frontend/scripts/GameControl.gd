extends Control
class_name GameControl

# The game panel: routes the bottom tabs, owns Start Day, and keeps the day's
# up-front cost line in step with PlayerData.

enum MENU { RECIPE, SHOP, SETTINGS, UPGRADES, AREAS, STAFF }

const AUTOSAVE_SECONDS: float = 30.0

@onready var menu_bar: BottomMenuBar = $MenuBar
@onready var menu_panels: Control = $Menus
@onready var recipe_menu: Control = $Menus/RecipeMenu
@onready var shop_menu: Control = $Menus/ShopMenu
@onready var settings_menu: Control = $Menus/SettingsMenu
@onready var upgrades_menu: Control = $Menus/UpgradesMenu
@onready var areas_menu: Control = $Menus/AreasMenu
@onready var staff_menu: Control = $Menus/StaffMenu
@onready var autosave_timer: Timer = $AutoSave
@onready var day_simulator: SubViewportContainer = $DaySimulator
@onready var start_day_button: Button = $StartDayButton
# Optional: a scene without the cost line still runs, it just stays quiet.
@onready var start_day_cost: Label = get_node_or_null("StartDayCost")
@onready var day_sim: DaySimulation = $DaySimulator/SubViewport/DaySimulation

const _music_low : float = 0.65
const _music_high : float = 0.95

# Set to "cost" or "stock" when a click is turned down, so the label can say
# the same thing again instead of just sitting on text the player may be
# reading. Cleared on the very next refresh.
var _start_block_notice: String = ""

func _ready() -> void:
	AudioManager.pitch_music(_music_low)
	visibility_changed.connect(_on_game_panel_visibility_changed)
	menu_bar.menu_changed.connect(_on_menu_changed)
	_on_menu_changed(MENU.RECIPE)
	autosave_timer.one_shot = false
	autosave_timer.wait_time = AUTOSAVE_SECONDS
	autosave_timer.timeout.connect(_on_autosave_timeout)
	start_day_button.pressed.connect(_on_start_day_pressed)
	if not PlayerData.profile_updated.is_connected(_refresh_start_button):
		PlayerData.profile_updated.connect(_refresh_start_button)
	if not PlayerData.area_changed.is_connected(_on_area_changed):
		PlayerData.area_changed.connect(_on_area_changed)
	call_deferred("_connect_day_sim")
	_refresh_start_button()

func _on_autosave_timeout() -> void:
	print("Autosaving...")
	GameNet.sync_user_data()

func _on_game_panel_visibility_changed() -> void:
	if visible:
		autosave_timer.start()
		_refresh_start_button()
		return
	autosave_timer.stop()
	AudioManager.set_crowd_active(false)

func _on_menu_changed(menu: MENU) -> void:
	for panel: Control in _menu_panels():
		panel.visible = false
	match menu:
		MENU.RECIPE: recipe_menu.visible = true
		MENU.SHOP: shop_menu.visible = true
		MENU.SETTINGS: settings_menu.visible = true
		MENU.UPGRADES: upgrades_menu.visible = true
		MENU.AREAS: areas_menu.visible = true
		MENU.STAFF: staff_menu.visible = true

func _menu_panels() -> Array[Control]:
	return [recipe_menu, shop_menu, settings_menu, upgrades_menu, areas_menu, staff_menu]

func _on_area_changed(_area_id: MapArea.AreaID) -> void:
	_refresh_start_button()

func _connect_day_sim() -> void:
	if day_sim == null or not is_instance_valid(day_sim):
		return
	if not day_sim.day_finished.is_connected(_on_day_finished):
		day_sim.day_finished.connect(_on_day_finished)
	_refresh_start_button()

# Quadruple duty: shows the cost, locks the button, greets a no-op click, and
# reports the shortfall. Everything comes from PlayerData so the button and the
# charge start_day() makes can never disagree.
func _refresh_start_button() -> void:
	if start_day_button == null or not is_instance_valid(start_day_button):
		return
	var running: bool = day_sim != null and is_instance_valid(day_sim) and day_sim.is_running()
	var afford: bool = PlayerData.can_afford_day_start()
	var stocked: bool = PlayerData.can_brew_pitcher()
	start_day_button.disabled = running or not afford or not stocked
	if not _start_block_notice.is_empty():
		_warn_start_block()
		_start_block_notice = ""
		return
	if start_day_cost == null or not is_instance_valid(start_day_cost):
		return
	if running:
		start_day_cost.text = ""
		return
	var cost: float = PlayerData.day_start_cost()
	if not afford:
		start_day_cost.text = "Locked: today costs $%.2f, you have $%.2f" % [cost, PlayerData.money]
	elif not stocked:
		start_day_cost.text = _stock_shortfall_text()
	else:
		start_day_cost.text = "No up-front cost today" if cost <= 0.0 else "Today costs $%.2f up front" % cost

# What one pitcher is missing, in the player's words. Comes straight from
# PlayerData, so the lock line and the Shop's rescue packs can never disagree
# about which ingredients are short.
func _stock_shortfall_text() -> String:
	return "Locked: Need at least %s to start day." % PlayerData.pitcher_shortfall_text()

# Says the shortfall again when a click is turned down. Money is reported first
# when both are short, because a free pack cannot fix an unpaid pitch fee.
func _warn_start_block() -> void:
	if start_day_cost == null or not is_instance_valid(start_day_cost):
		return
	if not PlayerData.can_afford_day_start():
		start_day_cost.text = "Locked: today costs $%.2f, you have $%.2f" % [
			PlayerData.day_start_cost(), PlayerData.money]
	elif _start_block_notice == "stock":
		start_day_cost.text = _stock_shortfall_text()

func _on_start_day_pressed() -> void:
	if day_sim == null or not is_instance_valid(day_sim) or day_sim.is_running():
		return
	# Belt and braces over the disabled state: never open a day that cannot be
	# paid for or brewed. The notice says which of the two is short.
	if not PlayerData.can_start_day():
		_start_block_notice = "stock" if PlayerData.can_afford_day_start() else "cost"
		_refresh_start_button()
		return
	# The simulation saves before the day starts, so the autosave rests.
	autosave_timer.stop()
	_set_shopping_visible(false)
	day_simulator.visible = true
	AudioManager.set_crowd_active(true)
	AdManager.show_lower_banner()
	day_sim.start_day()
	AudioManager.pitch_music(_music_high)

func _on_day_finished() -> void:
	AudioManager.set_crowd_active(false)
	AudioManager.pitch_music(_music_low)
	AdManager.hide_lower_banner()
	autosave_timer.start()
	day_simulator.visible = true
	_set_shopping_visible(true)
	_refresh_start_button()

func _set_shopping_visible(show_shopping: bool) -> void:
	start_day_button.visible = show_shopping
	start_day_button.disabled = not show_shopping
	menu_panels.visible = show_shopping
	menu_bar.visible = show_shopping
	if start_day_cost == null or not is_instance_valid(start_day_cost):
		return
	start_day_cost.visible = show_shopping
