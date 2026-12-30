extends HBoxContainer
class_name BottomMenuBar

signal menu_changed(menu: GameControl.MENU)
@onready var recipeMenuButton: Button = $RecipeMenu
@onready var shopMenuButton: Button = $ShopMenu
@onready var settingsMenuButton: Button = $Settings
@onready var upgradesMenuButton: Button = $Upgrades
@onready var areasMenuButton: Button = $Areas
@onready var staffMenuButton: Button = get_node_or_null("Staff")

func _ready() -> void:
	# The tabs are laid out in the scene (TabLayout -> Icon + Word). This only
	# routes each press and asks the audio manager for the softer menu sound.
	recipeMenuButton.pressed.connect(menu_changed.emit.bind(GameControl.MENU.RECIPE))
	shopMenuButton.pressed.connect(menu_changed.emit.bind(GameControl.MENU.SHOP))
	settingsMenuButton.pressed.connect(menu_changed.emit.bind(GameControl.MENU.SETTINGS))
	upgradesMenuButton.pressed.connect(menu_changed.emit.bind(GameControl.MENU.UPGRADES))
	areasMenuButton.pressed.connect(menu_changed.emit.bind(GameControl.MENU.AREAS))
	if staffMenuButton != null:
		staffMenuButton.pressed.connect(menu_changed.emit.bind(GameControl.MENU.STAFF))
	var tabs: Array[Button] = [recipeMenuButton, shopMenuButton, settingsMenuButton,
		upgradesMenuButton, areasMenuButton, staffMenuButton]
	for tab: Button in tabs:
		if tab != null:
			tab.set_meta("audio_switch", true)
