extends Node3D
class_name DaySimulation

signal day_finished

@export var day_length: float = 120.0
@export var serve_time: float = 4.0
@export var brew_time: float = 8.0
@export var pitcher_capacity: int = 10
@export var spawn_min_interval: float = 4.0
@export var spawn_max_interval: float = 8.0
@export var spawn_stop_buffer: float = 25.0
@export var fast_forward_scale: float = 5.0

# Absolute floor for the upgrade-adjusted spawn interval. "advertising" and hot
# weather shorten the gap toward this, never below it.
@export var min_spawn_interval: float = 0.1
@export var max_spawn_interval: float = 7.0

const CustomerScene: PackedScene = preload("res://scenes/simulation_scenes/Customer.tscn")
const QUEUE_SPACING: float = 0.9
# How far apart the two window lines sit, left and right of the counter: one in
# front of the keeper, one in front of the hired server.
const QUEUE_LANE_GAP: float = 1.6
# How far a finished customer steps out sideways before walking off, so the
# way out never runs back down a lane.
const LANE_EXIT_STEP: float = 1.1
# How much closer to the counter the window spot sits than the head of the
# lane, so the customer being served and the next in line never share a spot.
const COUNTER_OFFSET: float = 0.55
# The next customer waits for the one just served to get this far from the
# window before stepping up, so the two never stand in one spot.
const COUNTER_CLEARANCE: float = 0.95
# Points of an arrival route closer than this to the front of the line are
# dropped when the route is walked back out: they sit beside the lanes.
const EXIT_SKIP_RADIUS: float = 3.0

# --- Crowd steering ------------------------------------------------------
# Everyone keeps a little personal space. Walkers are pushed away from anyone
# inside PERSONAL_SPACE, side-step whoever is ahead of them, and slow down to
# follow or yield; nobody is ever let closer than MIN_GAP centre to centre.
const PERSONAL_SPACE: float = 1.0
const MIN_GAP: float = 0.62
const STEER_LIMIT: float = 1.6

# --- Ambient crowd -------------------------------------------------------
# Passers-by walk the area's through-paths and never come to the stand. Their
# rate and head count scale with the area's own traffic, not with the day's
# demand, so the place looks lived in even when nobody wants lemonade.
const PASSBY_MIN_INTERVAL: float = 1.4
const PASSBY_MAX_INTERVAL: float = 3.4
const PASSBY_BASE_CAP: int = 8
const PASSBY_PREWARM: int = 7

# How far in front of the Stand node's origin the first customer stands. The
# counter sits 1.45 m down the stand's local -Z and the awning posts sit at
# 1.9 m, so 2.2 puts the front of the line just outside the posts rather than
# inside the counter.
const QUEUE_FRONT_OFFSET: float = 2.2
# Only used if the Stand node cannot be found, so the sim still has a sane line.
const APPROACH_Z: float = -2.0

# Weather art comes from the icon set in res://assets/ui/icons, preloaded so drawing a
# forecast never stalls on a disk read. Keyed by what kind_for_weather returns.
const WEATHER_ICONS: Dictionary = {
	"sun": preload("res://assets/ui/icons/sun.png"),
	"hot": preload("res://assets/ui/icons/hot.png"),
	"cold": preload("res://assets/ui/icons/cold.png"),
	"rain": preload("res://assets/ui/icons/rain.png"),
	"cloudy": preload("res://assets/ui/icons/cloudy.png"),
}

# The tally keys in card order. The card's rows live in DaySimulation.tscn;
# these two lists are the only bridge the script needs to fill them.
const REJECT_ROWS: Array[Array] = [
	["wait", "WaitRow"],
	["queue", "QueueRow"],
	["price", "PriceRow"],
	["stock", "StockRow"],
]
const TASTE_COLUMNS: Array[Array] = [
	["loved", "LovedColumn"],
	["neutral", "NeutralColumn"],
	["disliked", "DislikedColumn"],
]

# Arrival routes live in AreaCatalog now, one set per area, so the crowd walks
# in from the right streets wherever the stand is set up. Every route in every
# area still converges on the pavement in front of the counter and none of them
# crosses the stand, so the queue geometry below carries across unchanged.
#
# The level scenery for the current area is instanced under LevelHolder, which
# every level scene contributes to: the stand itself never moves, so switching
# areas swaps the world around it without touching the queue or the camera.

var running: bool = false
var spawning: bool = false
var day_remaining: float = 0.0
var spawn_timer: float = 0.0
var time_scale: float = 1.0
var fast_forward: bool = false

# Effective stats for the CURRENT day: base @export values run through
# PlayerData.upgrade_levels via UpgradeCatalog, plus today's weather on the
# spawn interval. Recomputed once at start_day(), so a purchase takes effect
# the next day.
var eff_pitcher_capacity: int = 10
var eff_brew_time: float = 8.0
var eff_serve_time: float = 4.0
var eff_spawn_min: float = 4.0
var eff_spawn_max: float = 9.0
# Area multipliers for the current day. Traffic shortens the gap between
# arrivals, and the price multiplier is how much the locals here will pay.
var eff_area_traffic: float = 1.0
var eff_price_mult: float = 1.0
# Ice the ice maker produces across one full day, and the fraction of a cube
# accrued so far today. Both stay at zero until the upgrade is bought.
var eff_ice_per_day: float = 0.0
var ice_made: float = 0.0

var cups_left: int = 0
var brewing: bool = false
var brew_remaining: float = 0.0
var serve_target: Customer = null
var serve_remaining: float = 0.0

var customers: Array[Customer] = []
var queue: Array[Customer] = []

# Where the line actually is. Derived from the Stand node rather than written
# down as numbers, so turning or moving the stand in the editor takes the queue
# with it instead of leaving customers standing inside the counter.
var _queue_front: Vector3 = Vector3(0.0, 0.0, APPROACH_Z)
var _queue_dir: Vector3 = Vector3(0.0, 0.0, -1.0)

var revenue: float = 0.0
var cups_sold: int = 0
var served_count: int = 0
var rejected_count: int = 0
var reject_reasons: Dictionary = {}
var perfect_cups: int = 0
var loved_count: int = 0
var neutral_count: int = 0
var disliked_count: int = 0
var opinion_lines: Array[String] = []
# Second window. Null unless a server is hired for this day.
var serve_target_b: Customer = null
var serve_remaining_b: float = 0.0
var queue_b: Array[Customer] = []
var _queue_front_b: Vector3 = Vector3(0.9, 0.0, APPROACH_Z)
var _queue_center: Vector3 = Vector3(0.0, 0.0, APPROACH_Z)
# Unit vector from lane A toward lane B, across the front of the counter.
var _lane_side: Vector3 = Vector3(1.0, 0.0, 0.0)
# The customer who last left each window, so the next one waits for them.
var _lane_leaver: Array[Customer] = [null, null]

# Everyone walking about who no longer matters to the day: passers-by, and
# customers on their way out. Kept apart from `customers` so the day can end
# while the last buyer is still walking off up the street.
var walkers: Array[Customer] = []
var _passby_timer: float = 0.0

@onready var _sun: DirectionalLight3D = $DirectionalLight3D
@onready var _rain: GPUParticles3D = $RainParticles
@onready var _snow: GPUParticles3D = get_node_or_null("SnowParticles")
@onready var _leaves: GPUParticles3D = get_node_or_null("LeafParticles")

const STARTING_LIGHT_ANGLE: float = 45.0
const ENDING_LIGHT_ANGLE: float = 125.0
const LIGHT_ANGLE_DELTA: float = ENDING_LIGHT_ANGLE - STARTING_LIGHT_ANGLE

func _update_weather_simulation() -> void:
	var weather: Dictionary = PlayerData.today_weather()
	var temp: int = int(weather["temp"])
	var season: Weather.Season = PlayerData.season()
	var precipitating: bool = bool(weather["raining"])
	_sun.light_energy = (float(temp) / 100) * 1.5
	# Rain in summer, fall and spring; winter turns the same precipitation into
	# snow. Leaves drift all through fall whether or not it is wet.
	if _rain != null:
		_rain.emitting = precipitating and season != Weather.Season.WINTER
	if _snow != null:
		_snow.emitting = precipitating and season == Weather.Season.WINTER
	if _leaves != null:
		_leaves.emitting = season == Weather.Season.FALL
	if precipitating:
		_sun.light_energy *= 0.7

@onready var stand: Node3D = get_node_or_null("Stand")
# The current area's scenery is instanced under this node and swapped for a
# different area's scene when the player moves the stand.
@onready var level_holder: Node3D = get_node_or_null("LevelHolder")
var _loaded_level_scene: String = ""
@onready var time_label: Label = $HUD/TopBar/DayTimeLabel
@onready var top_bar: Panel = $HUD/TopBar
@onready var status_money_label: Label = $HUD/StatusBar/MoneyLabel
@onready var status_lemon_count: Label = $HUD/StatusBar/CountLemon
@onready var status_sugar_count: Label = $HUD/StatusBar/CountSugar
@onready var status_ice_count: Label = $HUD/StatusBar/CountIce
@onready var status_cup_count: Label = $HUD/StatusBar/CountCup
@onready var status_weather_icon: TextureRect = $HUD/StatusBar/WeatherIcon
@onready var status_forecast_icon: TextureRect = $HUD/StatusBar/ForecastIcon
@onready var status_weather_label: Label = $HUD/StatusBar/WeatherLabel
@onready var status_forecast_label: Label = $HUD/StatusBar/ForecastLabel
@onready var status_label: Label = $HUD/TopBar/StatusLabel
@onready var revenue_label: Label = $HUD/TopBar/RevenueLabel
# The results card is scene nodes (Center/Card/Margin/Rows); the script only
# fills the labels. Every row exists already, so the card sizes itself.
@onready var results_panel: Control = $HUD/ResultsPanel
@onready var _results_rows: VBoxContainer = $HUD/ResultsPanel/Center/Card/Margin/Rows
@onready var _result_area: Label = $HUD/ResultsPanel/Center/Card/Margin/Rows/AreaLabel
@onready var _result_upfront: Label = $HUD/ResultsPanel/Center/Card/Margin/Rows/UpfrontLabel
@onready var _result_revenue: Label = $HUD/ResultsPanel/Center/Card/Margin/Rows/RevenueLabel
@onready var _result_profit: Label = $HUD/ResultsPanel/Center/Card/Margin/Rows/ProfitLabel
@onready var _result_losses: Label = $HUD/ResultsPanel/Center/Card/Margin/Rows/LossesLabel
@onready var _result_served: Label = $HUD/ResultsPanel/Center/Card/Margin/Rows/ServedRow/ServedLabel
@onready var _result_rejected: Label = $HUD/ResultsPanel/Center/Card/Margin/Rows/ServedRow/RejectedLabel
@onready var _finish_day_button: Button = $HUD/ResultsPanel/Center/Card/Margin/Rows/FinishDayButton
@onready var news_banner: Label = get_node_or_null("HUD/NewsBanner")
@onready var crew: Node3D = get_node_or_null("Stand/Crew")
# The player's name, painted on the stand sign on the line above the LEMONADE
# word. Optional: a scene without the label still runs, it just shows no name.
@onready var sign_user_label: Label3D = get_node_or_null("Stand/SignUserLabel")

func _ready() -> void:
	results_panel.visible = false
	_finish_day_button.pressed.connect(_on_finish_day_pressed)
	var speed_button: Button = get_node_or_null("HUD/SpeedButton")
	if speed_button != null:
		speed_button.pressed.connect(_on_speed_button_pressed)
	if not PlayerData.profile_updated.is_connected(_refresh_status_bar):
		PlayerData.profile_updated.connect(_refresh_status_bar)
	if not PlayerData.weather_changed.is_connected(_refresh_status_bar):
		PlayerData.weather_changed.connect(_refresh_status_bar)
	if not PlayerData.area_changed.is_connected(_on_area_changed):
		PlayerData.area_changed.connect(_on_area_changed)
	if not PlayerData.weather_changed.is_connected(_update_weather_simulation):
		PlayerData.weather_changed.connect(_update_weather_simulation)
	_apply_effective_stats()
	_refresh_level()
	_refresh_queue_anchor()
	update_hud()
	_update_speed_button()
	_refresh_status_bar()
	_update_weather_simulation()

func is_running() -> bool:
	return running

func start_day() -> void:
	if running:
		return
	# Manually save user setup, enable response requeue in case autosave was running
	print("Starting day, saving...")
	GameNet.sync_user_data(true)

	running = true
	# The pitch fee and the wages are paid up front, before the first customer
	# walks up, so the day can never end with the till in the red.
	PlayerData.pay_day_start_costs()
	spawning = true
	day_remaining = day_length
	spawn_timer = 2.0
	revenue = 0.0
	cups_sold = 0
	served_count = 0
	rejected_count = 0
	reject_reasons = {}
	perfect_cups = 0
	loved_count = 0
	neutral_count = 0
	disliked_count = 0
	opinion_lines = []
	serve_target_b = null
	serve_remaining_b = 0.0
	queue_b.clear()
	_lane_leaver = [null, null]
	PlayerData.reset_opinions()
	PlayerData.ensure_news()
	fast_forward = false
	time_scale = 1.0
	cups_left = 0
	ice_made = 0.0
	brewing = false
	brew_remaining = 0.0
	serve_target = null
	serve_remaining = 0.0
	for customer: Customer in customers:
		if is_instance_valid(customer):
			customer.queue_free()
	customers.clear()
	queue.clear()
	results_panel.visible = false
	if PlayerData.current_area == MapArea.AreaID.Stadium:
		AreaCatalog.roll_new_team_themes()
	_apply_effective_stats()
	_refresh_level()
	# Re-read the stand, so moving or turning it in the editor lands on the next
	# day rather than only after a scene reload.
	_refresh_queue_anchor()
	_try_start_brewing()
	update_hud()
	_update_speed_button()
	_refresh_status_bar()
	_sun.rotation.y = STARTING_LIGHT_ANGLE

func _process(_delta: float) -> void:
	# The ambient crowd walks whether or not a day is running, so the street
	# looks lived in while the player shops too.
	_ambient_step(_delta * time_scale)
	if not running:
		_crowd_step()
		return
	var delta: float = _delta * time_scale
	day_remaining -= delta
	if day_remaining <= 0.0:
		day_remaining = 0.0
		spawning = false
	elif day_remaining <= spawn_stop_buffer:
		spawning = false
	_sun.rotation.y = deg_to_rad(STARTING_LIGHT_ANGLE + (1.0 - day_remaining / day_length) * LIGHT_ANGLE_DELTA)
	if spawning:
		spawn_timer -= delta
		if spawn_timer <= 0.0:
			_spawn_customer()
			# Weather-scaled, upgrade-scaled gap between customers.
			spawn_timer = randf_range(eff_spawn_min, eff_spawn_max)
	# Passive ice: the ice maker runs while the day runs, so a full played day
	# hands over exactly eff_ice_per_day cubes, drip fed rather than in one lump.
	if eff_ice_per_day > 0.0:
		ice_made += eff_ice_per_day * (delta / maxf(day_length, 0.0001))
		var whole: int = int(floor(ice_made))
		if whole > 0:
			ice_made -= float(whole)
			var stored: int = PlayerData.add_stock("ice_stock", whole)
			if stored < whole:
				# The freezer is full: drop what will not fit instead of
				# banking it for a day when there is room again.
				ice_made = 0.0
	if brewing:
		brew_remaining -= delta
		if brew_remaining <= 0.0:
			brewing = false
			brew_remaining = 0.0
			cups_left = eff_pitcher_capacity
	# Service time only runs once the customer has actually stepped up to the
	# window, so nobody is served from halfway down the pavement.
	if serve_target != null:
		if not is_instance_valid(serve_target):
			serve_target = null
		elif serve_target.at_counter:
			serve_remaining -= delta
			if serve_remaining <= 0.0:
				_finish_service()
	if serve_target_b != null:
		if not is_instance_valid(serve_target_b):
			serve_target_b = null
		elif serve_target_b.at_counter:
			serve_remaining_b -= delta
			if serve_remaining_b <= 0.0:
				_finish_service_b()
	_update_queue_slots()
	_process_queue_front()
	_crowd_step()
	update_hud()
	# The bell has rung. Waiting for the last customers to finish strolling off
	# meant the results card turned up long after the clock ran out, so the day
	# now closes the moment the timer does: whoever is mid-service is served at
	# once, and the rest of the line is sent home without it counting against
	# them. The walkers keep drifting off behind the results card and are
	# cleared away when the next day starts.
	if day_remaining <= 0.0:
		_close_day()

# --- Area scenery ---------------------------------------------------------

# Instances the current area's level scene under LevelHolder, replacing whatever
# is already there. Called at boot and at the start of every day, so moving the
# stand to another area lands before the first customer walks in.
func _refresh_level() -> void:
	if level_holder == null or not is_instance_valid(level_holder):
		return
	var scene_path: String = AreaCatalog.get_area(PlayerData.current_area).level
	if scene_path.is_empty():
		return
	if scene_path == _loaded_level_scene and level_holder.get_child_count() > 0:
		return
	var packed: PackedScene = load(scene_path)
	if packed == null:
		push_warning("[day] could not load area scene: %s" % scene_path)
		return
	# Swap the old scenery out before the new scene goes in, so the two never
	# overlap for a frame.
	for child: Node in level_holder.get_children():
		level_holder.remove_child(child)
		child.queue_free()
	level_holder.add_child(packed.instantiate())
	_loaded_level_scene = scene_path
	# New streets, new crowd: the old passers-by were walking the last area's
	# paths and would cut straight through the new scenery.
	_reset_passersby()

# Moving the stand lands immediately, even mid-shop: the scenery swaps under the
# HUD so the player can see where they just set up. The day's numbers and the
# fee are read at start_day() and _end_day(), so they pick it up on their own.
func _on_area_changed(_area_id: MapArea.AreaID) -> void:
	_apply_effective_stats()
	_refresh_level()
	_refresh_status_bar()

# --- Queue geometry --------------------------------------------------------

# Reads the Stand node once and turns its transform into the queue. The counter
# faces along the stand's local -Z, so that single axis gives both the direction
# the line runs and the direction customers face while they are being served.
func _refresh_queue_anchor() -> void:
	if stand == null or not is_instance_valid(stand):
		return
	var facing: Vector3 = -stand.global_transform.basis.z
	facing.y = 0.0
	if facing.length() < 0.0001:
		return
	facing = facing.normalized()
	_queue_dir = facing
	var side: Vector3 = stand.global_transform.basis.x
	side.y = 0.0
	if side.length() < 0.0001:
		side = Vector3(1.0, 0.0, 0.0)
	else:
		side = side.normalized()
	_lane_side = side
	var center: Vector3 = stand.global_position + facing * QUEUE_FRONT_OFFSET
	center.y = 0.0
	_queue_center = center
	# Two starts, side by side in front of the counter. Lane A is left of the
	# counter, lane B right; a hired server opens the right-hand one.
	_queue_front = center - side * (QUEUE_LANE_GAP * 0.5)
	_queue_front_b = center + side * (QUEUE_LANE_GAP * 0.5)

# Direction a customer faces while waiting at or being served at the counter:
# straight back at the stand, whichever way it was turned.
func get_queue_facing() -> Vector3:
	return -_queue_dir

# The point on the pavement the two lines open from, midway between the lanes.
func queue_center() -> Vector3:
	return _queue_center

func queue_lane_gap() -> float:
	return QUEUE_LANE_GAP

# Back of the line, where the next arrival stops before the queue takes over.
func get_line_end_point() -> Vector3:
	return _queue_front + _queue_dir * (float(queue.size()) * QUEUE_SPACING)

func _server_hired() -> bool:
	return PlayerData.is_hired(StaffMember.STAFF_ID.SERVER)

func get_line_end_point_b() -> Vector3:
	return _queue_front_b + _queue_dir * (float(queue_b.size()) * QUEUE_SPACING)

func get_line_end_z() -> float:
	return get_line_end_point().z

# Whether one cup could actually be handed over right now: a cup on the rack,
# the ice the recipe puts in it, and either a cup already poured or a batch that
# can still be brewed. Any one of the three missing is a hard stop, so a dry
# tray or an empty cup shelf turns people away exactly like an empty jug.
func _can_serve_a_cup() -> bool:
	if PlayerData.ice_stock < PlayerData.recipe_ice:
		return false
	if PlayerData.cup_stock < 1:
		return false
	if cups_left > 0:
		return true
	return brewing or _can_brew()

func on_customer_arrived(customer: Customer) -> void:
	# Nobody joins the line when not even one cup could be served.
	if not _can_serve_a_cup():
		_reject_customer(customer, "Out of stock!")
		return
	# With two windows open the customer joins the shorter line and is told
	# which lane it is; with one window, the keeper's lane. Both lanes are
	# real queue arrays, so the two lines stand side by side and never merge.
	var use_b: bool = _server_hired() and _line_length(queue_b, serve_target_b) < _line_length(queue, serve_target)
	var line: Array[Customer] = queue_b if use_b else queue
	var serving: Customer = serve_target_b if use_b else serve_target
	if _line_length(line, serving) > customer.line_tolerance:
		_reject_customer(customer, "Line too long!")
		return
	line.append(customer)
	customer.queue_lane = 1 if use_b else 0
	customer.enter_queue()

func on_customer_gave_up(customer: Customer) -> void:
	queue.erase(customer)
	queue_b.erase(customer)
	_reject_customer(customer, "Gotta go!")

func _line_length(line: Array[Customer], serving: Customer) -> int:
	return line.size() + (1 if serving != null else 0)

# A customer who has reached the end of their leave route. They are already
# out of the queue by then; this only frees the model.
func on_customer_finished(customer: Customer) -> void:
	walkers.erase(customer)
	customers.erase(customer)
	queue.erase(customer)
	queue_b.erase(customer)
	if is_instance_valid(customer):
		customer.queue_free()

# A passer-by finished their through-path.
func on_passerby_done(customer: Customer) -> void:
	walkers.erase(customer)
	if is_instance_valid(customer):
		customer.queue_free()

func _spawn_customer() -> void:
	PlayerData.note_customer_arrival()
	var customer: Customer = CustomerScene.instantiate()
	# Routes come from the area, so the crowd walks in off the right streets
	# for wherever the stand is set up today.
	var area_routes: Array[PackedVector3Array] = PlayerData.area_routes()
	var route: PackedVector3Array = area_routes[randi() % area_routes.size()]
	# Start on the route's first waypoint: the customer is already walking in
	# from the edge of the block rather than appearing in front of the stand.
	customer.position = route[0]
	# Weather is handed over before the customer enters the tree, because
	# _ready() rolls the ideals with the weather bias baked in.
	customer.spawn(self, PlayerData.today_weather(), route)
	add_child(customer)
	customers.append(customer)

# --- Ambient crowd -------------------------------------------------------
# People who are not customers: they walk a through-path end to end and are
# freed. They make the block look lived in, and because the steering pass knows
# about them they also part around the queue instead of cutting through it.

func _reset_passersby() -> void:
	for walker: Customer in walkers:
		if is_instance_valid(walker):
			walker.queue_free()
	walkers.clear()
	_passby_timer = 0.0
	for i: int in PASSBY_PREWARM:
		_spawn_passerby(true)

func _ambient_step(delta: float) -> void:
	# Seeded once so the streets are already busy the moment the scene opens,
	# rather than filling up over the first few seconds.
	_passby_timer -= delta
	if _passby_timer <= 0.0:
		_spawn_passerby(false)
		_passby_timer = randf_range(PASSBY_MIN_INTERVAL, PASSBY_MAX_INTERVAL)

func _spawn_passerby(spread_out: bool) -> void:
	var paths: Array[PackedVector3Array] = PlayerData.area_passby_paths()
	if paths.is_empty():
		return
	var path: PackedVector3Array = paths[randi() % paths.size()]
	if path.size() < 2:
		return
	# A prewarmed walker starts partway along so the first wave is spread over
	# the whole street instead of stepping off the same corner together.
	if spread_out and randf() < 0.6:
		var start: int = randi_range(1, path.size() - 1)
		_spawn_walker(path, start)
		return
	# Alternate the direction so paths are used both ways.
	if randf() < 0.5:
		var reversed_path := PackedVector3Array(path)
		reversed_path.reverse()
		_spawn_walker(reversed_path, 0)
	else:
		_spawn_walker(path, 0)

func _spawn_walker(path: PackedVector3Array, start_index: int) -> void:
	var walker: Customer = CustomerScene.instantiate()
	walker.position = path[start_index]
	walker.spawn_passerby(self, path, start_index)
	add_child(walker)
	walkers.append(walker)

# --- Crowd steering ------------------------------------------------------
# One pass each frame gives every walker a push away from whoever is too close
# and a speed factor that drops to zero behind someone ahead. Queued people and
# counter people are on rails, so they only ever act as obstacles.

func _crowd_step() -> void:
	var movers: Array[Customer] = []
	for customer: Customer in customers:
		if is_instance_valid(customer) and customer.is_steered():
			movers.append(customer)
	for walker: Customer in walkers:
		if is_instance_valid(walker):
			movers.append(walker)
	# Anyone standing still matters as an obstacle: queued people, people at
	# the counter, and any walker that is not currently moving.
	var solids: Array[Customer] = []
	for customer: Customer in customers:
		if is_instance_valid(customer) and not customer.is_steered():
			solids.append(customer)
	for walker: Customer in walkers:
		if is_instance_valid(walker) and not walker.is_steered():
			solids.append(walker)
	for mover: Customer in movers:
		var push := Vector3.ZERO
		var slow: float = 1.0
		for other: Customer in solids:
			var d: Vector3 = mover.position - other.position
			d.y = 0.0
			var dist: float = d.length()
			if dist < 0.0001:
				# Exactly overlapped: shove apart on a stable axis so the two
				# never stay pinned on the same spot.
				push += Vector3(1.0, 0.0, 0.0)
				continue
			if dist < PERSONAL_SPACE:
				var away: Vector3 = d / dist
				var strength: float = (PERSONAL_SPACE - dist) / PERSONAL_SPACE
				push += away * strength
				# Nearer than MIN_GAP is more than a nudge: yield to a stop.
				if dist < MIN_GAP:
					slow = minf(slow, clampf(dist / MIN_GAP, 0.0, 1.0))
		for other: Customer in movers:
			if other == mover:
				continue
			var d: Vector3 = mover.position - other.position
			d.y = 0.0
			var dist: float = d.length()
			if dist >= 0.0001 and dist < PERSONAL_SPACE:
				var away: Vector3 = d / dist
				var strength: float = (PERSONAL_SPACE - dist) / PERSONAL_SPACE
				push += away * strength * 0.6
		# Fade out if too many pushes stack up, so nobody snaps around.
		if push.length() > STEER_LIMIT:
			push = push.normalized() * STEER_LIMIT
		mover.steer = push
		mover.speed_factor = slow

# A batch eats lemons and sugar. Ice is deliberately NOT here: the recipe's
# ice count is what one CUP holds, and it is spent when that cup is sold, so a
# batch can be brewed with a dry tray and it is the sale that refuses.
func _can_brew() -> bool:
	return PlayerData.lemon_stock >= PlayerData.recipe_lemons \
		and PlayerData.sugar_stock >= PlayerData.recipe_sugar

func _try_start_brewing() -> void:
	if brewing:
		return
	if cups_left > 0:
		return
	if not _can_brew():
		return
	# consume_stock() refuses a partial spend and takes lemons from the crate
	# closest to going off first, so a stale crate is used before fresh fruit.
	# _can_brew() above already checked both, so these are all-or-nothing.
	if not PlayerData.consume_stock("lemon_stock", PlayerData.recipe_lemons):
		return
	if not PlayerData.consume_stock("sugar_stock", PlayerData.recipe_sugar):
		return
	brewing = true
	brew_remaining = eff_brew_time

# --- Reactions ------------------------------------------------------------

# Pops a badge above a customer's head. It is parented to the sim and runs on
# real time, so it survives fast forward and the customer being freed mid-float.
func spawn_reaction(customer: Customer, kind: String) -> void:
	if customer == null or not is_instance_valid(customer) or kind.is_empty():
		return
	var badge: ReactionIcon = ReactionIcon.make(kind)
	if badge == null:
		return
	add_child(badge)
	# Hand over the person, not a fixed spot: the badge rides above their head
	# as they walk off, which is where the sip actually happens.
	badge.follow(customer)

# --- Leaving --------------------------------------------------------------

# The way out for a customer. Someone who was standing in a lane steps out
# sideways first, clear of the line, and then retraces the route they came in
# on, so the way out never crosses the people still queueing. Anyone turned
# away out on the pavement just carries on past the stand.
func leave_route_for(customer: Customer, from_line: bool) -> PackedVector3Array:
	var route := PackedVector3Array()
	if customer == null or not is_instance_valid(customer):
		return route
	var here: Vector3 = Vector3(customer.position.x, 0.0, customer.position.z)
	if from_line:
		# Step out to the outer edge of the queue, away from the other lane.
		var outward: Vector3 = _lane_side if customer.queue_lane == 0 else -_lane_side
		route.append(here + outward * LANE_EXIT_STEP)
	var arrival: PackedVector3Array = customer.arrival_route()
	for i: int in range(arrival.size() - 1, -1, -1):
		var p: Vector3 = arrival[i]
		if here.distance_to(p) < EXIT_SKIP_RADIUS:
			continue
		if not route.is_empty() and route[route.size() - 1].distance_to(p) < 0.05:
			continue
		route.append(p)
	if route.size() < 2:
		# Nothing usable to retrace: head away from the stand, and the sim frees
		# them once they are out of shot.
		route.append(here - _queue_dir * 14.0)
	return route

func _reject_customer(customer: Customer, reason: String) -> void:
	rejected_count += 1
	if reject_reasons.has(reason):
		reject_reasons[reason] += 1
	else:
		reject_reasons[reason] = 1
	PlayerData.note_customer_skip(reason)
	customer.reject(reason)

# Writes each lane's queue slots, then decides who, if anyone, is standing at
# each window this frame.
func _update_queue_slots() -> void:
	_write_slots(queue, _queue_front)
	_write_slots(queue_b, _queue_front_b)
	_age_lane_leavers()
	_clear_window_flags(queue)
	_clear_window_flags(queue_b)
	_assign_window(queue, serve_target, _queue_front, 0)
	_assign_window(queue_b, serve_target_b, _queue_front_b, 1)

func _clear_window_flags(line: Array[Customer]) -> void:
	for customer: Customer in line:
		if is_instance_valid(customer):
			customer.at_window = false

func _write_slots(line: Array[Customer], front: Vector3) -> void:
	for i: int in line.size():
		if not is_instance_valid(line[i]):
			continue
		var slot: Vector3 = front + _queue_dir * (float(i) * QUEUE_SPACING)
		slot.y = 0.0
		line[i].queue_slot_pos = slot

# Whoever the window belongs to: the customer being served, or, with the window
# free, the head of the line. The head only steps up once the last customer has
# walked COUNTER_CLEARANCE away, which is what stops the two sharing a spot.
func _assign_window(line: Array[Customer], serving: Customer, window_pos: Vector3, lane: int) -> void:
	if serving != null and is_instance_valid(serving):
		_place_at_window(serving, window_pos)
		return
	var leaver: Customer = _lane_leaver[lane]
	if leaver != null and is_instance_valid(leaver) \
			and leaver.position.distance_to(window_pos) < COUNTER_CLEARANCE:
		return
	if line.is_empty():
		return
	var head: Customer = line[0]
	if not is_instance_valid(head):
		return
	_place_at_window(head, window_pos)

func _place_at_window(walker: Customer, window_pos: Vector3) -> void:
	if walker.counter_pos.distance_to(window_pos) > 0.0001:
		walker.counter_pos = window_pos
		walker.at_counter = false
	walker.at_window = true

# Drops each lane's leaver once it has stepped clear, so the next customer is
# allowed to take the window.
func _age_lane_leavers() -> void:
	for i: int in 2:
		var leaver: Customer = _lane_leaver[i]
		if leaver == null or not is_instance_valid(leaver):
			_lane_leaver[i] = null
			continue
		var win: Vector3 = _queue_front_b if i == 1 else _queue_front
		if leaver.position.distance_to(win) >= COUNTER_CLEARANCE:
			_lane_leaver[i] = null

func _process_queue_front() -> void:
	_serve_from(queue, false)
	if _server_hired():
		_serve_from(queue_b, true)

func _serve_from(line: Array[Customer], second: bool) -> void:
	if line.is_empty():
		return
	if second and serve_target_b != null:
		return
	if not second and serve_target != null:
		return
	if brewing:
		return
	if cups_left <= 0:
		# An empty jug is only fatal when another batch cannot be brewed.
		if not _can_brew():
			var waiting: Customer = line[0]
			line.pop_front()
			_reject_customer(waiting, "Out of stock!")
		return
	var front: Customer = line[0]
	line.pop_front()
	var window: Vector3 = _queue_front_b if second else _queue_front
	if second:
		serve_target_b = front
		serve_remaining_b = eff_serve_time
	else:
		serve_target = front
		serve_remaining = eff_serve_time
	front.begin_service(window)

func _finish_service() -> void:
	_end_service(serve_target, 0)

func _finish_service_b() -> void:
	_end_service(serve_target_b, 1)

func _end_service(customer: Customer, lane: int) -> void:
	if lane == 1:
		serve_target_b = null
		serve_remaining_b = 0.0
	else:
		serve_target = null
		serve_remaining = 0.0
	if customer == null or not is_instance_valid(customer):
		return
	# Remember who just left this window: the next customer waits for them to
	# step clear before taking the spot.
	_lane_leaver[lane] = customer
	_resolve_sale(customer, lane)

func _resolve_sale(customer: Customer, _lane: int) -> void:
	if customer == null or not is_instance_valid(customer):
		return
	# Every cup needs ice and a cup of its own. Running out of either turns the
	# customer away exactly like an empty rack, and the cup is only struck off
	# the shelf once the sale is actually made.
	if PlayerData.ice_stock < PlayerData.recipe_ice or PlayerData.cup_stock < 1:
		_reject_customer(customer, "Out of stock!")
		return
	if customer.evaluate_purchase():
		cups_left -= 1
		cups_sold += 1
		revenue += PlayerData.sale_price
		served_count += 1
		PlayerData.cup_stock = maxi(0, PlayerData.cup_stock - 1)
		# The ice this cup is made of leaves the tray with the cup.
		PlayerData.consume_stock("ice_stock", PlayerData.recipe_ice)
		PlayerData.note_sale(PlayerData.sale_price)
		AudioManager.play_sale()
		# The cup is scored once, and that one score drives both the popularity
		# tally and the reaction above the customer's head, so the badge on
		# screen and the points behind it can never disagree. Nobody tastes
		# before they buy, so a recipe that misses the ideal costs popularity
		# here instead of costing the sale.
		var opinion: Dictionary = customer.score_recipe()
		_record_opinion(opinion)
		customer.buy(str(opinion.get("verdict", RecipeOpinion.NEUTRAL)))
		if cups_left <= 0:
			_try_start_brewing()
	else:
		_reject_customer(customer, customer.reason)

func _record_opinion(opinion: Dictionary) -> void:
	PlayerData.note_opinion(opinion)
	var band: String = str(opinion.get("band", RecipeOpinion.NEUTRAL))
	if band == RecipeOpinion.LOVE:
		loved_count += 1
	elif band == RecipeOpinion.DISLIKE:
		disliked_count += 1
	else:
		neutral_count += 1
	var earned: int = Popularity.points_for_verdict(str(opinion.get("verdict", opinion.get("band", RecipeOpinion.NEUTRAL))))
	if bool(opinion.get("perfect", false)):
		perfect_cups += 1
	if PlayerData.note_popularity_points(earned, PlayerData.current_area):
		opinion_lines.append("Popularity up")
	var note: String = RecipeOpinion.summary_line(opinion)
	if not note.is_empty():
		opinion_lines.append(note)

# Pays out the fraction of a cube the day happened to end on, so a full played
# day yields the ice maker's whole output instead of stopping one cube short.
func _flush_ice_maker() -> void:
	if ice_made < 1.0:
		ice_made = 0.0
		return
	var whole: int = int(floor(ice_made))
	ice_made = 0.0
	PlayerData.add_stock("ice_stock", whole)

# Closes the day out promptly. Anyone mid-service is paid out at once, and
# everyone still standing in a line is sent home through the ordinary leave
# walk without it counting as a rejection, so the results card appears the
# moment the clock runs out instead of waiting on half the street to disperse.
func _close_day() -> void:
	if not running:
		return
	if serve_target != null:
		_finish_service()
	if serve_target_b != null:
		_finish_service_b()
	for customer: Customer in customers.duplicate():
		if is_instance_valid(customer):
			customer.dismiss_out()
	_end_day()

func _end_day() -> void:
	running = false
	spawning = false
	fast_forward = false
	time_scale = 1.0
	_update_speed_button()
	PlayerData.money += revenue
	# The pitch fee and the wages were already taken at start_day(), so day end
	# only settles the stock and the calendar.
	_flush_ice_maker()
	# Tomorrow's headline is rolled and folded into tomorrow's forecast BEFORE
	# the calendar rolls over. resolve_day_end() then promotes that forecast to
	# today, so the headline lands on the day the ticker promised instead of
	# the one after it.
	PlayerData.roll_next_news()
	PlayerData.apply_news_to_forecast()
	PlayerData.resolve_day_end()
	# One career-stat entry per played day, filed against the area it was
	# worked in and weighed against the best day so far.
	PlayerData.note_day_finished(revenue, cups_sold)
	PlayerData.profile_updated.emit()
	print("Day Finished, saving...")
	GameNet.sync_user_data()
	_show_results()
	_sun.rotation.y = deg_to_rad(STARTING_LIGHT_ANGLE)
	_refresh_status_bar()

# Fills the scene card: the day's books top to bottom (where the stand was and
# what it cost up front, revenue, profit, what the night ate), the served and
# rejected totals, one row per reason a customer walked away, and the recipe
# verdicts. Every row already exists in the scene; only the text changes.
func _show_results() -> void:
	# Profit is what the day actually made once the fee and the wages taken at
	# start_day() are off it, so the headline figure is the honest one.
	var profit: float = revenue - PlayerData.last_area_fee - PlayerData.last_staff_wage
	_result_area.text = AreaCatalog.get_area(PlayerData.current_area).display_name
	_result_upfront.text = "Upfront Cost: Area Fee ($%.2f), Staff ($%.2f)" % [
		PlayerData.last_area_fee, PlayerData.last_staff_wage]
	_result_revenue.text = "Revenue: $%.2f" % revenue
	_result_profit.text = "Profit: $%.2f" % profit
	_result_losses.text = "Losses: %d ice melted, %d lemons spoiled" % [
		PlayerData.last_ice_melted, PlayerData.last_lemons_spoiled]
	_result_served.text = "Customers Served: %d" % served_count
	_result_rejected.text = "Customers Rejected: %d" % rejected_count
	# Rejections read from the same SKIP_* buckets that were tallied.
	var skips: Dictionary = PlayerData.opinion_totals.get("skips", {})
	for entry: Array in REJECT_ROWS:
		var row: Control = _results_rows.get_node_or_null(str(entry[1])) as Control
		if row == null:
			continue
		(row.get_node("CountLabel") as Label).text = ": %d" % int(skips.get(str(entry[0]), 0))
	var totals: Dictionary = PlayerData.opinion_totals
	for entry: Array in TASTE_COLUMNS:
		var column: Control = _results_rows.get_node_or_null("TasteRow/" + str(entry[1])) as Control
		if column == null:
			continue
		(column.get_node("Top/CountLabel") as Label).text = "%d" % int(totals.get(str(entry[0]), 0))
	results_panel.visible = true

func _on_finish_day_pressed() -> void:
	results_panel.visible = false
	day_finished.emit()

func _on_speed_button_pressed() -> void:
	toggle_fast_forward()

func toggle_fast_forward() -> void:
	set_fast_forward(not fast_forward)

func set_fast_forward(enabled: bool) -> void:
	fast_forward = enabled
	time_scale = fast_forward_scale if fast_forward else 1.0
	_update_speed_button()

func is_fast_forward() -> bool:
	return fast_forward

func _update_speed_button() -> void:
	var speed_button: Button = get_node_or_null("HUD/SpeedButton") as Button
	if speed_button == null:
		return
	speed_button.visible = running
	speed_button.disabled = not running
	speed_button.text = "Fast Forward ON" if fast_forward \
		else "Fast Forward x%d" % int(fast_forward_scale)

func update_hud() -> void:
	if time_label == null:
		return
	time_label.text = "Day Time: %.1fs" % day_remaining
	revenue_label.text = "Revenue: $%.2f" % revenue
	if brewing:
		status_label.text = "Brewing... %.1fs" % brew_remaining
	elif PlayerData.ice_stock < PlayerData.recipe_ice:
		status_label.text = "Out of ice"
	elif cups_left > 0:
		status_label.text = "%d cups ready" % cups_left
	elif _can_brew():
		status_label.text = "Brewing..."
	else:
		status_label.text = "Out of stock"
	_refresh_status_bar()

# --- Effective stats -----------------------------------------------------

# Folds PlayerData.upgrade_levels and today's weather into the day's numbers.
# Runs once at start_day(), so a purchase bought while shopping -- or a new
# day's weather -- applies from the next day onward.
func _apply_effective_stats() -> void:
	var levels: Dictionary = PlayerData.upgrade_levels
	eff_pitcher_capacity = UpgradeCatalog.effective_pitcher_capacity(float(pitcher_capacity), levels)
	eff_brew_time = UpgradeCatalog.effective_brew_time(brew_time, levels)
	eff_serve_time = UpgradeCatalog.effective_serve_time(serve_time, levels)
	eff_ice_per_day = Inventory.ice_per_day(levels)
	# The catalog describes a multiplier on the base interval; weather then
	# divides it (hot = shorter gap = more traffic, rain = longer gap).
	var interval_scale: float = UpgradeCatalog.stat_value("spawn_interval", 1.0, levels)
	# Area foot traffic multiplies demand, so the stadium stays busy on a quiet
	# day and the neighbourhood stays calm on a hot one. The area's price
	# multiplier goes to the crowd only: it raises the ceiling a customer will
	# pay, and never the price the cup actually sells for.
	eff_area_traffic = PlayerData.area_traffic() * PlayerData.popularity_traffic()
	if PlayerData.is_hired(StaffMember.STAFF_ID.ADVERTISER):
		eff_area_traffic *= StaffCatalog.AD_TRAFFIC
	var news_item: NewsItem = NewsCatalog.get_item(PlayerData.current_news())
	if news_item != null and news_item.effect == NewsItem.EffectTarget.TRAFFIC \
			and NewsCatalog.applies_to_area(news_item.news_id, PlayerData.current_area):
		eff_area_traffic *= news_item.value
	eff_price_mult = PlayerData.area_price_multiplier() * PlayerData.popularity_price()
	var demand: float = Weather.demand_for(PlayerData.today_weather()) * eff_area_traffic
	if demand <= 0.0:
		demand = 1.0
	eff_spawn_min = maxf(min_spawn_interval, spawn_min_interval * interval_scale / demand)
	eff_spawn_max = clampf(spawn_max_interval * interval_scale / demand, eff_spawn_min, max_spawn_interval)

# --- Status bar ----------------------------------------------------------

# Always-on top strip: money, inventory, today's weather and tomorrow's
# forecast. Visible while shopping and while a day runs.
func _refresh_status_bar() -> void:
	if not is_inside_tree() or status_money_label == null:
		return
	PlayerData.ensure_weather_rolled()
	# The sign shows the player's name. This method already listens to
	# profile_updated, which is what a rename emits, so the board follows along.
	if sign_user_label != null:
		sign_user_label.text = "%s's" % PlayerData.username
	status_money_label.text = "Money: $%.2f" % PlayerData.money
	# One icon + number per ingredient, so the strip reads at a glance.
	# Count over capacity, so the strip shows both what is on the stand and how
	# much more will fit there.
	status_lemon_count.text = "%d/%d" % [PlayerData.lemon_stock, PlayerData.capacity_for("lemon_stock")]
	status_sugar_count.text = "%d/%d" % [PlayerData.sugar_stock, PlayerData.capacity_for("sugar_stock")]
	status_ice_count.text = "%d/%d" % [PlayerData.ice_stock, PlayerData.capacity_for("ice_stock")]
	status_cup_count.text = "%d/%d" % [PlayerData.cup_stock, PlayerData.capacity_for("cup_stock")]
	var today: Dictionary = PlayerData.today_weather()
	var tomorrow: Dictionary = PlayerData.next_forecast()
	_set_weather_icon(status_weather_icon, kind_for_weather(int(today["temp"]), bool(today["raining"])))
	_set_weather_icon(status_forecast_icon, kind_for_weather(int(tomorrow["temp"]), bool(tomorrow["raining"])))
	# Icon, day word and temperature only. The icon already says which sky it
	# is, so repeating "warm sunny" beside it just crowds the strip.
	status_weather_label.text = "%s %dF" % [PlayerData.season_name(), int(today["temp"])]
	status_forecast_label.text = "Tomorrow %dF" % int(tomorrow["temp"])
	# The day bar only carries live numbers while a day is running.
	if top_bar != null:
		top_bar.visible = running

# Which icon suits a weather dictionary. Rain wins over temperature, and the
# mild middle band is plain sun.
static func kind_for_weather(temp: int, raining: bool) -> String:
	if raining:
		return "rain"
	if temp >= 90:
		return "hot"
	if temp <= 60:
		return "cold"
	return "sun"

# Swaps a status-bar weather icon onto the texture for its kind, skipping a
# reload when the icon is already showing the right art. Optional-safe: a stale
# scene without the node just goes without an icon.
func _set_weather_icon(node: TextureRect, icon_kind: String) -> void:
	if node == null or not is_instance_valid(node):
		return
	var texture: Texture2D = WEATHER_ICONS.get(icon_kind)
	if texture == null or node.texture == texture:
		return
	node.texture = texture
