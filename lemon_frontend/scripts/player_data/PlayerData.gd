extends Node

const VERSION : String = "0.1.0 Beta"

signal profile_updated
signal weather_changed
signal area_changed(area_id: MapArea.AreaID)
signal news_changed

# The player's profile, its money and stock rules, and the save round trip.
# One autoload owns all of it so every menu edits the same state. The save keys
# in serialize_for_sync() are the backend contract and must not change.

# Career stat defaults. _ensure_stats() fills in whatever an older save lacks.
const STAT_DEFAULTS: Dictionary = {
	"days_total": 0,
	"days_by_area": {},
	"cups_sold": 0,
	"sales_money": 0.0,
	"spend_money": 0.0,
	"best_day_money": 0.0,
	"best_day_cups": 0,
	"best_day_day": 0,
}
const CUPS_PER_SALE: int = 1

# --- Profile -------------------------------------------------------------

var username: String = "New Player"
# Money can never go below zero. The setter is the one choke point, so a server
# load, a purchase and a charge all land on the same floor.
var money: float = 100.00:
	set(value):
		money = maxf(0.0, value)
var day_count: int = 1

# --- Supplies ------------------------------------------------------------

var lemon_stock: int = 0
var sugar_stock: int = 0
var ice_stock: int = 0
var cup_stock: int = 0
# Day-stamped crates, kept in step with lemon_stock by add_stock(),
# consume_stock() and refresh_lemon_lots(). See Inventory for the rules.
var lemon_lots: Array[Dictionary] = []
# What the last night cost, so the results card can show the loss.
var last_ice_melted: int = 0
var last_lemons_spoiled: int = 0

# --- Recipe --------------------------------------------------------------

var recipe_lemons: int = 4
var recipe_sugar: int = 4
var recipe_ice: int = 4
var sale_price: float = 1.00

# --- World ---------------------------------------------------------------

# Today's weather drives the running day; forecast previews the next one.
var weather: Dictionary = {}
var forecast: Dictionary = {}
var current_area: MapArea.AreaID = MapArea.AreaID.Neighborhood
var last_area_fee: float = 0.0
var news_id: String = ""

# --- Progression ---------------------------------------------------------

var upgrade_levels: Dictionary = {}
# {area_id: {level, points}}. A loved cup is 3 points, a neutral cup 1.
var popularity: Dictionary = {}
# {worker_id: true}. Wages are charged at day start and settled in the results.
var hired_staff: Dictionary = {}
var last_staff_wage: float = 0.0
# Taste tallies for the day that just ended, reset at start_day().
var opinion_totals: Dictionary = {}
var stats: Dictionary = {}

func _on_logged_out() -> void:
	username = "New Player"
	money = 100.00
	day_count = 1
	lemon_stock = 0
	sugar_stock = 0
	ice_stock = 0
	cup_stock = 0
	lemon_lots = []
	recipe_lemons = 4
	recipe_sugar = 4
	recipe_ice = 4
	sale_price = 3.50
	weather = {}
	forecast = {}
	current_area = MapArea.AreaID.Neighborhood
	upgrade_levels = {}
	popularity = {}
	hired_staff = {}
	stats = {}

# --- Save round trip -----------------------------------------------------

func update_from_server_payload(profile_dict: Dictionary) -> void:
	username = str(profile_dict.get("name", username))
	money = float(profile_dict.get("money", money))
	day_count = int(profile_dict.get("dayCount", day_count))
	lemon_stock = int(profile_dict.get("lemonStock", lemon_stock))
	sugar_stock = int(profile_dict.get("sugarStock", sugar_stock))
	ice_stock = int(profile_dict.get("iceStock", ice_stock))
	cup_stock = int(profile_dict.get("cupStock", cup_stock))
	recipe_lemons = int(profile_dict.get("recipeLemons", recipe_lemons))
	recipe_sugar = int(profile_dict.get("recipeSugar", recipe_sugar))
	recipe_ice = int(profile_dict.get("recipeIce", recipe_ice))
	sale_price = float(profile_dict.get("salePrice", sale_price))
	# Loose on the way in, so a headline-pushed day stays that day after a
	# reload instead of snapping back into the usual band.
	if profile_dict.has("weather"):
		weather = Weather.sanitize_loose(profile_dict["weather"])
	if profile_dict.has("forecast"):
		forecast = Weather.sanitize_loose(profile_dict["forecast"])
	if profile_dict.has("upgradeLevels"):
		_read_upgrade_levels(profile_dict["upgradeLevels"])
	if profile_dict.has("currentArea"):
		current_area = MapArea.Str2ID(str(profile_dict["currentArea"]))
	if profile_dict.has("popularity"):
		popularity = _read_popularity(profile_dict["popularity"])
	if profile_dict.has("hiredStaff"):
		hired_staff = _read_hired(profile_dict["hiredStaff"])
	news_id = str(profile_dict.get("newsId", news_id))
	if profile_dict.has("stats"):
		stats = _read_stats(profile_dict["stats"])
	# Storage limits and crates settle last: a save can carry more stock than
	# the stand now holds, so every counter is trimmed to fit.
	if profile_dict.has("lemonLots"):
		lemon_lots = Inventory.sanitize_lots(
			profile_dict["lemonLots"], Inventory.lemon_shelf_life(upgrade_levels), day_count)
	_clamp_stocks()
	refresh_lemon_lots()
	last_ice_melted = 0
	last_lemons_spoiled = 0
	profile_updated.emit()
	weather_changed.emit()
	news_changed.emit()
	area_changed.emit(current_area)

func serialize_for_sync() -> Dictionary:
	return {
		"name": username,
		"state": {
			"money": money,
			"dayCount": day_count,
			"lemonStock": lemon_stock,
			"sugarStock": sugar_stock,
			"iceStock": ice_stock,
			"cupStock": cup_stock,
			"recipeLemons": recipe_lemons,
			"recipeSugar": recipe_sugar,
			"recipeIce": recipe_ice,
			"salePrice": sale_price,
			"weather": weather,
			"forecast": forecast,
			"lemonLots": lemon_lots,
			"upgradeLevels": upgrade_levels,
			"currentArea": MapArea.ID2Str(current_area),
			"popularity": popularity,
			"hiredStaff": hired_staff,
			"newsId": news_id,
			"stats": stats,
		},
	}

# --- Weather -------------------------------------------------------------

func ensure_weather_rolled() -> void:
	if weather.is_empty():
		weather = Weather.roll_for_day(day_count)
	if forecast.is_empty():
		forecast = Weather.roll_for_day(day_count + 1)

func season() -> Weather.Season:
	return Weather.season_for_day(day_count)

func season_name() -> String:
	return Weather.season_name(season())

# Read loose: a headline can push the temperature outside the normal band, and
# the sim and HUD must act on the value the headline promised.
func today_weather() -> Dictionary:
	ensure_weather_rolled()
	return Weather.sanitize_loose(weather)

func next_forecast() -> Dictionary:
	ensure_weather_rolled()
	return Weather.sanitize_loose(forecast)

# The forecast becomes today, and a fresh forecast is rolled. Promoted loose so
# a headline's pushed temperature survives into the day it announced.
func advance_weather() -> void:
	weather = Weather.sanitize_loose(forecast)
	forecast = Weather.roll_for_day(day_count + 1)
	weather_changed.emit()

# --- Supplies ------------------------------------------------------------

func capacity_for(field: String) -> int:
	return Inventory.capacity_for(field, upgrade_levels)

# The plain integer behind a stock field.
func _raw_stock(field: String) -> int:
	var value: Variant = get(field)
	return int(value) if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT else 0

# Lemons report the crates actually on the shelf, not the counter.
func stock_of(field: String) -> int:
	return Inventory.lots_total(lemon_lots) if field == "lemon_stock" else _raw_stock(field)

# Adds as much of quantity as fits and returns how many were accepted.
func add_stock(field: String, quantity: int) -> int:
	if quantity <= 0:
		return 0
	if field == "lemon_stock":
		var lemon_taken: int = _add_lemon_lots(quantity)
		if lemon_taken > 0:
			profile_updated.emit()
		return lemon_taken
	var taken: int = clampi(quantity, 0, maxi(capacity_for(field) - stock_of(field), 0))
	if taken <= 0:
		return 0
	set(field, stock_of(field) + taken)
	profile_updated.emit()
	return taken

# Takes quantity off the shelf and reports whether all of it was there. Refuses
# the whole request when it cannot be filled, so a brew never half spends.
func consume_stock(field: String, quantity: int) -> bool:
	if quantity <= 0:
		return true
	if field == "lemon_stock":
		if Inventory.lots_total(lemon_lots) < quantity:
			return false
		Inventory.consume_from_lots(lemon_lots, quantity)
		lemon_stock = Inventory.lots_total(lemon_lots)
		profile_updated.emit()
		return true
	if stock_of(field) < quantity:
		return false
	set(field, stock_of(field) - quantity)
	profile_updated.emit()
	return true

func _clamp_stocks() -> void:
	for field: String in Inventory.CAPACITY_STATS.keys():
		set(field, clampi(_raw_stock(field), 0, capacity_for(field)))

# --- Lemon freshness -----------------------------------------------------

# Lines the crates up with the counter: drops expired fruit, applies a better
# cooler once per crate, trims to the shelf limit, and back-fills a legacy save
# that has a lemon counter but no crates.
func refresh_lemon_lots() -> void:
	lemon_lots = Inventory.refresh_lots(lemon_lots, Inventory.lemon_shelf_life(upgrade_levels),
		day_count, capacity_for("lemon_stock"), lemon_stock)
	lemon_stock = Inventory.lots_total(lemon_lots)

func _add_lemon_lots(quantity: int) -> int:
	var taken: int = clampi(quantity, 0, maxi(capacity_for("lemon_stock")
		- Inventory.lots_total(lemon_lots), 0))
	if taken <= 0:
		return 0
	Inventory.add_to_lots(lemon_lots, taken, day_count, Inventory.lemon_shelf_life(upgrade_levels))
	lemon_stock = Inventory.lots_total(lemon_lots)
	return taken

# --- The pitcher floor ---------------------------------------------------

# The least a day can open with and still sell something: one pitcher's worth
# of lemons, sugar and ice, plus one cup to pour it into.
func pitcher_fields() -> Array[String]:
	var fields: Array[String] = []
	for field: String in Inventory.PITCHER_FIELDS:
		fields.append(field)
	fields.append("cup_stock")
	return fields

func pitcher_need(field: String) -> int:
	if field == "cup_stock":
		return CUPS_PER_SALE
	return Inventory.pitcher_amount(field, recipe_lemons, recipe_sugar, recipe_ice)

func pitcher_shortfall() -> Dictionary:
	var short: Dictionary = Inventory.pitcher_shortfall(
		{"lemon_stock": stock_of("lemon_stock"), "sugar_stock": sugar_stock, "ice_stock": ice_stock},
		recipe_lemons, recipe_sugar, recipe_ice)
	if cup_stock < CUPS_PER_SALE:
		short["cup_stock"] = CUPS_PER_SALE - cup_stock
	return short

func can_brew_pitcher() -> bool:
	return pitcher_shortfall().is_empty()

# Readable shortfall for the locked Start Day line, e.g. "4 lemons, 2 sugar".
func pitcher_shortfall_text() -> String:
	var short: Dictionary = pitcher_shortfall()
	var parts: PackedStringArray = []
	for field: String in pitcher_fields():
		if short.has(field):
			parts.append("%d %s" % [int(short[field]), Inventory.field_label(field)])
	return ", ".join(parts)

# --- Day costs and settlement --------------------------------------------

# The pitch fee for the current area plus a day's wage for everyone on.
func staff_daily_wage() -> float:
	var total: float = 0.0
	for staff_key: Variant in hired_staff.keys():
		var id: StaffMember.STAFF_ID = int(staff_key) as StaffMember.STAFF_ID
		if bool(hired_staff[staff_key]):
			total += StaffCatalog.daily_cost(id)
	return total

func day_start_cost() -> float:
	return area_daily_fee() + staff_daily_wage()

func can_afford_day_start() -> bool:
	return money >= day_start_cost()

func can_start_day() -> bool:
	return can_afford_day_start() and can_brew_pitcher()

# Takes the day's costs out of the till up front and records them for the
# results card. Money is floored at zero, so a day never opens in debt.
func pay_day_start_costs() -> float:
	last_area_fee = area_daily_fee()
	last_staff_wage = staff_daily_wage()
	var total: float = last_area_fee + last_staff_wage
	note_spend(minf(total, money))
	money = maxf(0.0, money - total)
	profile_updated.emit()
	return total

# Settles the night in the order that matters: melt the ice, advance the day,
# then age the crates. Runs once, from DaySimulation, at day end.
func resolve_day_end() -> void:
	var settled_day: int = day_count
	var ice_before: int = ice_stock
	var lemons_before: int = lemon_stock
	ice_stock = Inventory.ice_after_night(ice_stock, capacity_for("ice_stock"),
		Inventory.melt_save(upgrade_levels), today_weather())
	last_ice_melted = maxi(0, ice_before - ice_stock)
	day_count += 1
	refresh_lemon_lots()
	last_lemons_spoiled = maxi(0, lemons_before - lemon_stock)
	advance_weather()
	print("[day] day %d settled: ice %d -> %d (melted %d), lemons %d -> %d (spoiled %d, %d crates)" % [
		settled_day, ice_before, ice_stock, last_ice_melted,
		lemons_before, lemon_stock, last_lemons_spoiled, lemon_lots.size()])
	profile_updated.emit()

# --- Upgrades ------------------------------------------------------------

func get_upgrade_level(id: String) -> int:
	return UpgradeCatalog.level_of(upgrade_levels, id)

func set_upgrade_level(id: String, level: int) -> void:
	upgrade_levels[id] = clampi(level, 0, UpgradeCatalog.max_level_of(id))
	profile_updated.emit()

func upgrade_cost(id: String) -> float:
	return UpgradeCatalog.cost_for(id, get_upgrade_level(id))

func can_buy_upgrade(id: String) -> bool:
	if not UpgradeCatalog.has_def(id):
		return false
	# Supplies are gated on the stand's reputation in the city; The Stand and
	# Storage are open immediately.
	if not UpgradeCatalog.upgrade_unlocked(id, popularity_level(UpgradeCatalog.SUPPLIES_UNLOCK_AREA)):
		return false
	return not UpgradeCatalog.is_maxed(id, get_upgrade_level(id)) and money >= upgrade_cost(id)

func buy_upgrade(id: String) -> bool:
	if not can_buy_upgrade(id):
		return false
	var cost: float = upgrade_cost(id)
	money -= cost
	note_spend(cost)
	set_upgrade_level(id, get_upgrade_level(id) + 1)
	# Storage and shelf-life upgrades must show on the stocks the player is
	# looking at, not only on what is bought afterwards.
	_clamp_stocks()
	refresh_lemon_lots()
	profile_updated.emit()
	return true

func _read_upgrade_levels(raw: Variant) -> void:
	if typeof(raw) != TYPE_DICTIONARY:
		return
	var stored: Dictionary = raw
	for key: Variant in stored.keys():
		var id: String = str(key)
		if UpgradeCatalog.has_def(id):
			upgrade_levels[id] = UpgradeCatalog.level_of(stored, id)

# --- Areas ---------------------------------------------------------------

# Moves the stand. Returns true when it actually changed, so callers can tell a
# real move from tapping the area already in use.
func set_area(target_area: MapArea.AreaID) -> bool:
	if target_area == current_area or not can_afford_area(target_area):
		return false
	current_area = target_area
	profile_updated.emit()
	area_changed.emit(current_area)
	return true

func area_price_multiplier() -> float:
	return AreaCatalog.get_area(current_area).price_tolerance

func area_traffic() -> float:
	return AreaCatalog.get_area(current_area).traffic

func area_daily_fee() -> float:
	return AreaCatalog.get_area(current_area).daily_fee

func area_attire() -> MapArea.Attire:
	return AreaCatalog.get_area(current_area).attire

func area_routes() -> Array[PackedVector3Array]:
	return AreaCatalog.get_area(current_area).route

func area_passby_paths() -> Array[PackedVector3Array]:
	return AreaCatalog.get_area(current_area).passby_paths

# Moving has to leave the day startable: the new fee plus the wages on the books.
func can_afford_area(id: MapArea.AreaID) -> bool:
	if not AreaCatalog.has_area(id):
		return false
	return money >= AreaCatalog.get_area(id).daily_fee + staff_daily_wage()

# --- Popularity ----------------------------------------------------------

func popularity_level(area_id: MapArea.AreaID) -> int:
	return int(_popularity_entry(area_id).get("level", 0))

func popularity_points(area_id: MapArea.AreaID) -> int:
	return int(_popularity_entry(area_id).get("points", 0))

func popularity_goal(area_id: MapArea.AreaID) -> int:
	return Popularity.cups_to_next(area_id, popularity_level(area_id))

# Files opinion points in the area being worked. Returns true when a rank was
# gained, so the results card can say so.
func note_popularity_points(earned: int, area_id: MapArea.AreaID) -> bool:
	if earned <= 0:
		return false
	var level: int = popularity_level(area_id)
	var points: int = popularity_points(area_id) + earned
	var leveled: bool = false
	while level < Popularity.MAX_RANK and points >= Popularity.points_needed(area_id, level):
		points -= Popularity.points_needed(area_id, level)
		level += 1
		leveled = true
	popularity[MapArea.ID2Str(area_id)] = {"level": level, "points": points}
	return leveled

func popularity_traffic() -> float:
	return Popularity.traffic_bonus(popularity_level(current_area))

func popularity_price() -> float:
	return Popularity.price_bonus(popularity_level(current_area))

func popularity_patience() -> float:
	return Popularity.patience_bonus(popularity_level(current_area))

func popularity_line() -> int:
	return Popularity.line_bonus(popularity_level(current_area))

func _popularity_entry(area_id: MapArea.AreaID) -> Dictionary:
	var raw: Variant = popularity.get(MapArea.ID2Str(area_id), {})
	return raw if typeof(raw) == TYPE_DICTIONARY else {"level": 0, "points": 0}

func _read_popularity(raw: Variant) -> Dictionary:
	if typeof(raw) != TYPE_DICTIONARY:
		return {}
	var clean: Dictionary = {}
	for key: Variant in (raw as Dictionary).keys():
		var entry: Variant = (raw as Dictionary)[key]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var stored: Dictionary = entry
		# "perfects" is the old save key, read as points.
		clean[str(key)] = {
			"level": clampi(int(stored.get("level", 0)), 0, Popularity.MAX_RANK),
			"points": maxi(0, int(stored.get("points", stored.get("perfects", 0)))),
		}
	return clean

# --- Staff ---------------------------------------------------------------

func is_hired(id: StaffMember.STAFF_ID) -> bool:
	return bool(hired_staff.get(id, false))

func toggle_hire(id: StaffMember.STAFF_ID) -> bool:
	if not StaffCatalog.has_worker(id):
		return false
	var now_on: bool = not is_hired(id)
	# Taking someone on must leave the day startable.
	if now_on and not can_afford_hire(id):
		return false
	if now_on:
		hired_staff[id] = true
	else:
		hired_staff.erase(id)
	profile_updated.emit()
	return now_on

# A new hire has to leave the day startable; turning someone off is always allowed.
func can_afford_hire(id: StaffMember.STAFF_ID) -> bool:
	if not StaffCatalog.has_worker(id):
		return false
	return is_hired(id) or money >= day_start_cost() + StaffCatalog.daily_cost(id)

func _read_hired(raw: Variant) -> Dictionary:
	if typeof(raw) != TYPE_DICTIONARY:
		return {}
	var clean: Dictionary = {}
	for key: Variant in (raw as Dictionary).keys():
		var id: StaffMember.STAFF_ID = int(key) as StaffMember.STAFF_ID
		if StaffCatalog.has_worker(id):
			clean[id] = bool((raw as Dictionary)[key])
	return clean

# --- News ----------------------------------------------------------------

func ensure_news() -> void:
	if not news_id.is_empty():
		return
	news_id = NewsCatalog.roll()
	# The first headline of a session has no finished day behind it, and the day
	# it applies to is already in `weather`, so fold it in there.
	if _fold_news_weather(news_id, weather):
		weather_changed.emit()
	news_changed.emit()

func current_news() -> String:
	ensure_news()
	return news_id

func roll_next_news() -> void:
	news_id = NewsCatalog.roll()
	news_changed.emit()

# Folds the current headline into tomorrow's forecast. Called BEFORE the
# calendar rolls over, so the headline lands on the day the ticker promised.
func apply_news_to_forecast() -> void:
	if _fold_news_weather(current_news(), forecast):
		weather_changed.emit()

# The one place a headline's weather is written into a day.
func _fold_news_weather(news: String, target: Dictionary) -> bool:
	var item: NewsItem = NewsCatalog.get_item(news)
	if item == null:
		return false
	# A hot or cold headline is a promise about the temperature, so it is SET
	# outside the usual band rather than added to the forecast.
	var push: int = item.weather_push
	if item.effect == NewsItem.EffectTarget.TEMP:
		push = 1 if item.value >= 0.0 else -1
	if push > 0:
		target["temp"] = Weather.headline_hot_temp()
		target["raining"] = false
		return true
	if push < 0:
		target["temp"] = Weather.headline_cold_temp()
		return true
	if item.effect == NewsItem.EffectTarget.RAIN:
		target["raining"] = item.value >= 0.5
		return true
	return false

# --- Career stats --------------------------------------------------------

func note_day_finished(day_revenue: float, cups: int) -> void:
	_ensure_stats()
	stats["days_total"] = int(stats["days_total"]) + 1
	var by_area: Dictionary = stats["days_by_area"]
	var id: String = MapArea.ID2Str(current_area)
	by_area[id] = int(by_area.get(id, 0)) + 1
	if day_revenue > float(stats["best_day_money"]):
		stats["best_day_money"] = day_revenue
		stats["best_day_cups"] = cups
		stats["best_day_day"] = day_count

func note_sale(amount: float) -> void:
	_ensure_stats()
	stats["cups_sold"] = int(stats["cups_sold"]) + 1
	stats["sales_money"] = float(stats["sales_money"]) + amount

# Money leaving the till: shop packs, upgrades, the area fee, wages.
func note_spend(amount: float) -> void:
	if amount <= 0.0:
		return
	_ensure_stats()
	stats["spend_money"] = float(stats["spend_money"]) + amount

func stats_lines() -> PackedStringArray:
	_ensure_stats()
	var lines := PackedStringArray()
	lines.append("Days played: %d" % int(stats["days_total"]))
	lines.append("By area: %s" % _area_days_line())
	lines.append("Total sales: %d cups  |  $%.2f" % [
		int(stats["cups_sold"]), float(stats["sales_money"])])
	lines.append("Total spent: $%.2f" % float(stats["spend_money"]))
	if int(stats["best_day_day"]) <= 0:
		lines.append("Best day: none yet")
	else:
		lines.append("Best day: $%.2f  |  %d cups (day %d)" % [
			float(stats["best_day_money"]), int(stats["best_day_cups"]), int(stats["best_day_day"])])
	return lines

func _area_days_line() -> String:
	var by_area: Dictionary = stats["days_by_area"]
	var parts := PackedStringArray()
	for area: MapArea in AreaCatalog.all():
		parts.append("%s: %d" % [area.display_name, int(by_area.get(MapArea.ID2Str(area.id), 0))])
	return " | ".join(parts)

func _ensure_stats() -> void:
	for key: String in STAT_DEFAULTS:
		if stats.has(key):
			continue
		var default_value: Variant = STAT_DEFAULTS[key]
		stats[key] = default_value.duplicate(true) if default_value is Dictionary else default_value
	if typeof(stats.get("days_by_area")) != TYPE_DICTIONARY:
		stats["days_by_area"] = {}

func _read_stats(raw: Variant) -> Dictionary:
	var clean: Dictionary = STAT_DEFAULTS.duplicate(true)
	if typeof(raw) != TYPE_DICTIONARY:
		return clean
	var stored: Dictionary = raw
	clean["days_total"] = maxi(0, int(stored.get("days_total", 0)))
	clean["cups_sold"] = maxi(0, int(stored.get("cups_sold", 0)))
	clean["sales_money"] = maxf(0.0, float(stored.get("sales_money", 0.0)))
	clean["spend_money"] = maxf(0.0, float(stored.get("spend_money", 0.0)))
	clean["best_day_money"] = maxf(0.0, float(stored.get("best_day_money", 0.0)))
	clean["best_day_cups"] = maxi(0, int(stored.get("best_day_cups", 0)))
	clean["best_day_day"] = maxi(0, int(stored.get("best_day_day", 0)))
	var by_area: Dictionary = {}
	var stored_areas: Variant = stored.get("days_by_area", {})
	if typeof(stored_areas) == TYPE_DICTIONARY:
		for key: Variant in (stored_areas as Dictionary).keys():
			by_area[str(key)] = maxi(0, int((stored_areas as Dictionary)[key]))
	clean["days_by_area"] = by_area
	return clean

# --- Opinions ------------------------------------------------------------

func reset_opinions() -> void:
	opinion_totals = RecipeOpinion.empty_totals()

func note_opinion(opinion: Dictionary) -> void:
	_ensure_opinions()
	RecipeOpinion.add_totals(opinion_totals, opinion)

func note_customer_arrival() -> void:
	_ensure_opinions()
	RecipeOpinion.note_arrival(opinion_totals)

func note_customer_skip(reason: String) -> void:
	_ensure_opinions()
	RecipeOpinion.note_skip(opinion_totals, reason)

func _ensure_opinions() -> void:
	if opinion_totals.is_empty():
		opinion_totals = RecipeOpinion.empty_totals()
