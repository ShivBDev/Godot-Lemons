extends RefCounted
class_name Inventory

# Every rule about stand supplies: how much fits, what melts overnight, and how
# long lemons stay usable. PlayerData, ShopMenu, UpgradesMenu and DaySimulation
# all read these numbers from here.
#
# Lemons are tracked twice on purpose: lemon_stock is the counter every UI
# reads, and lemon_lots is the list of day-stamped crates ({count, expires,
# life}). PlayerData keeps the two in step; brewing eats the crate closest to
# going off first.

# --- Base storage limits -------------------------------------------------
const BASE_LEMON_CAPACITY: int = 60
const BASE_SUGAR_CAPACITY: int = 60
const BASE_ICE_CAPACITY: int = 200
const BASE_CUP_CAPACITY: int = 300

# --- Ice -----------------------------------------------------------------
const ICE_KEEP_FLOOR: int = 10
const ICE_MELT_RATE: float = 0.20
const ICE_PER_DAY_BASE: float = 24.0

# --- Lemons --------------------------------------------------------------
const LEMON_SHELF_LIFE_DAYS: int = 7

# Stock field name -> the capacity stat that raises its limit.
const CAPACITY_STATS: Dictionary[String, String] = {
	"lemon_stock": "lemon_capacity",
	"sugar_stock": "sugar_capacity",
	"ice_stock": "ice_capacity",
	"cup_stock": "cup_capacity",
}
const FIELD_TO_BASE_CAPACITY: Dictionary[String, int] = {
	"lemon_stock": BASE_LEMON_CAPACITY,
	"sugar_stock": BASE_SUGAR_CAPACITY,
	"ice_stock": BASE_ICE_CAPACITY,
	"cup_stock": BASE_CUP_CAPACITY,
}

# The pitcher floor: lemons and sugar for one batch, and the ice for one cup.
const PITCHER_FIELDS: Array[String] = ["lemon_stock", "sugar_stock", "ice_stock"]

# --- Capacities ----------------------------------------------------------

# Storage limit for one ingredient, upgrades included. Unknown fields give 0.
static func capacity_for(field: String, levels: Dictionary) -> int:
	var stat: String = CAPACITY_STATS.get(field, "")
	if stat.is_empty():
		return 0
	var value: float = UpgradeCatalog.stat_value(stat, float(FIELD_TO_BASE_CAPACITY[field]), levels)
	return maxi(1, roundi(value))

# Space left on the stand for one ingredient.
static func room_for(field: String, current: int, levels: Dictionary) -> int:
	return maxi(0, capacity_for(field, levels) - maxi(0, current))

# Single-word lowercase name for a stock field, for messages.
static func field_label(field: String) -> String:
	match field:
		"lemon_stock":
			return "lemons"
		"sugar_stock":
			return "sugar"
		"ice_stock":
			return "ice"
		"cup_stock":
			return "cups"
	return field

# What the floor asks of one stock field, read from the recipe. Ice is spent
# per cup, so it asks for one cup's amount; anything else asks for nothing.
static func pitcher_amount(field: String, recipe_lemons: int, recipe_sugar: int,
		recipe_ice: int) -> int:
	match field:
		"lemon_stock":
			return maxi(0, recipe_lemons)
		"sugar_stock":
			return maxi(0, recipe_sugar)
		"ice_stock":
			return maxi(0, recipe_ice)
	return 0

# How much of each pitcher ingredient the stocks are short of, keyed by field.
static func pitcher_shortfall(stocks: Dictionary, recipe_lemons: int,
		recipe_sugar: int, recipe_ice: int) -> Dictionary:
	var short: Dictionary = {}
	for field: String in PITCHER_FIELDS:
		var need: int = pitcher_amount(field, recipe_lemons, recipe_sugar, recipe_ice)
		var have: int = int(stocks.get(field, 0))
		if have < need:
			short[field] = need - have
	return short

static func can_brew_pitcher(stocks: Dictionary, recipe_lemons: int,
		recipe_sugar: int, recipe_ice: int) -> bool:
	return pitcher_shortfall(stocks, recipe_lemons, recipe_sugar, recipe_ice).is_empty()

# --- Ice -----------------------------------------------------------------

# Share of the overnight melt the player has bought off, 0.0 to 0.9.
static func melt_save(levels: Dictionary) -> float:
	return clampf(UpgradeCatalog.stat_value("ice_melt_save", 0.0, levels), 0.0, 0.9)

# Cubes one full day of ice making produces. Zero until the ice maker is owned:
# ICE_PER_DAY_BASE is that machine's level 1 output, not a passive baseline.
static func ice_per_day(levels: Dictionary) -> float:
	if UpgradeCatalog.level_of(levels, UpgradeCatalog.ICE_MAKER_ID) <= 0:
		return 0.0
	return maxf(0.0, UpgradeCatalog.stat_value("ice_per_day", ICE_PER_DAY_BASE, levels))

# How much faster ice goes in warm weather. Rain cools things off.
static func ice_melt_multiplier(weather: Dictionary) -> float:
	var clean: Dictionary = Weather.sanitize(weather)
	var temperature: int = int(clean["temp"])
	var multiplier: float = 1.0
	if temperature >= 95:
		multiplier = 2.0
	elif temperature >= 85:
		multiplier = 1.5
	elif temperature >= 60:
		multiplier = 0.75 if temperature < 70 else 1.0
	else:
		multiplier = 0.5
	return multiplier * 0.85 if bool(clean["raining"]) else multiplier

# Cubes lost over one night for a given stock, with the resolved save share.
static func ice_melted(stock: int, melt_save_value: float, weather: Dictionary) -> int:
	if stock <= ICE_KEEP_FLOOR:
		return 0
	var saved: float = clampf(melt_save_value, 0.0, 0.9)
	var melted: float = float(stock) * ICE_MELT_RATE * ice_melt_multiplier(weather) * (1.0 - saved)
	return clampi(roundi(melted), 0, stock)

# Ice left the next morning, trimmed to what the freezer still holds.
static func ice_after_night(stock: int, capacity: int, melt_save_value: float,
		weather: Dictionary) -> int:
	var left: int = maxi(0, stock - ice_melted(stock, melt_save_value, weather))
	return clampi(left, 0, maxi(1, capacity))

# --- Lemons --------------------------------------------------------------

static func lemon_shelf_life(levels: Dictionary) -> int:
	var value: float = UpgradeCatalog.stat_value("lemon_shelf_life",
		float(LEMON_SHELF_LIFE_DAYS), levels)
	return maxi(1, roundi(value))

# --- Lemon crates --------------------------------------------------------

static func lots_total(lots: Array[Dictionary]) -> int:
	var total: int = 0
	for lot: Dictionary in lots:
		total += maxi(0, int(lot.get("count", 0)))
	return total

# Adds a crate packed today that expires shelf_life days from ref_day, merging
# into an existing crate with the same expiry so the list stays short.
static func add_to_lots(lots: Array[Dictionary], amount: int, ref_day: int, shelf_life: int) -> void:
	if amount <= 0:
		return
	var life: int = maxi(1, shelf_life)
	var expires_at: int = ref_day + life
	for lot: Dictionary in lots:
		if int(lot.get("expires", 0)) == expires_at and int(lot.get("life", 0)) == life:
			lot["count"] = int(lot.get("count", 0)) + amount
			return
	lots.append({"count": amount, "expires": expires_at, "life": life})

# Eats the shortest-dated crates first. Silent when there is not enough stock.
static func consume_from_lots(lots: Array[Dictionary], amount: int) -> int:
	var remaining: int = maxi(0, amount)
	var taken: int = 0
	while remaining > 0:
		var index: int = _soonest_index(lots)
		if index < 0:
			break
		var crate: Dictionary = lots[index]
		var have: int = maxi(0, int(crate.get("count", 0)))
		var take: int = mini(have, remaining)
		remaining -= take
		taken += take
		if have - take <= 0:
			lots.remove_at(index)
		else:
			crate["count"] = have - take
	return taken

static func _soonest_index(lots: Array[Dictionary]) -> int:
	var best: int = -1
	var best_expiry: int = 0
	for index: int in lots.size():
		var crate: Dictionary = lots[index]
		if int(crate.get("count", 0)) <= 0:
			continue
		var expires_at: int = int(crate.get("expires", 0))
		if best < 0 or expires_at < best_expiry:
			best = index
			best_expiry = expires_at
	return best

# Validates crates from a save or the server. A crate with no expiry is treated
# as packed today, and one with no recorded life as packed under the current
# shelf life, so an older save never gets a retroactive cooler bonus.
static func sanitize_lots(raw: Variant, shelf_life: int = LEMON_SHELF_LIFE_DAYS,
		ref_day: int = 1) -> Array[Dictionary]:
	var clean: Array[Dictionary] = []
	if typeof(raw) != TYPE_ARRAY:
		return clean
	var current_life: int = maxi(1, shelf_life)
	for entry: Variant in raw:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var crate: Dictionary = entry
		var count: int = int(crate.get("count", 0))
		if count <= 0:
			continue
		var expires_at: int = int(crate.get("expires", 0))
		if expires_at <= ref_day:
			expires_at = ref_day + current_life
		var life: int = int(crate.get("life", 0))
		if life <= 0:
			life = mini(current_life, maxi(1, expires_at - ref_day))
		clean.append({"count": count, "expires": expires_at, "life": life})
	return clean

# The freshness pass: drop expired crates, grant a better cooler's extra days
# once per crate, trim to the shelf limit, and back-fill a fresh crate when a
# legacy save has a lemon counter but no crates.
static func refresh_lots(lots: Variant, shelf_life: int, ref_day: int, capacity: int,
		fallback_stock: int = -1) -> Array[Dictionary]:
	var working: Array[Dictionary] = sanitize_lots(lots, shelf_life, ref_day)
	var life: int = maxi(1, shelf_life)
	for lot: Dictionary in working:
		var packed_life: int = maxi(1, int(lot.get("life", life)))
		if packed_life < life:
			lot["expires"] = mini(int(lot["expires"]) + (life - packed_life), ref_day + life)
			lot["life"] = life
	if working.is_empty() and fallback_stock > 0:
		working.append({"count": fallback_stock, "expires": ref_day + life, "life": life})
	var total: int = lots_total(working)
	var cap: int = maxi(1, capacity)
	while total > cap:
		var index: int = _soonest_index(working)
		if index < 0:
			break
		var crate: Dictionary = working[index]
		var have: int = maxi(0, int(crate.get("count", 0)))
		var drop: int = mini(have, total - cap)
		total -= drop
		if have - drop <= 0:
			working.remove_at(index)
		else:
			crate["count"] = have - drop
	return _merge_same_expiry(working)

# Folds crates that expire on the same day into one.
static func _merge_same_expiry(lots: Array[Dictionary]) -> Array[Dictionary]:
	var merged_lots: Array[Dictionary] = []
	for lot: Dictionary in lots:
		var count: int = int(lot.get("count", 0))
		if count <= 0:
			continue
		var expires_at: int = int(lot.get("expires", 0))
		var life: int = int(lot.get("life", 0))
		var merged: bool = false
		for kept: Dictionary in merged_lots:
			if int(kept["expires"]) == expires_at and int(kept["life"]) == life:
				kept["count"] = int(kept["count"]) + count
				merged = true
				break
		if not merged:
			merged_lots.append({"count": count, "expires": expires_at, "life": life})
	return merged_lots

# Days until the shortest-dated crate expires. 0 means the shelf is empty.
static func days_left(lots: Array[Dictionary], ref_day: int) -> int:
	var best: int = 0
	for lot: Dictionary in lots:
		if int(lot.get("count", 0)) <= 0:
			continue
		var days: int = maxi(0, int(lot.get("expires", 0)) - ref_day)
		if best == 0 or days < best:
			best = days
	return best
