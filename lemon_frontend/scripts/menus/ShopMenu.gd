extends Control

# Shop menu. The rows live in the scene, one per ShopItem resource; this script
# fills them from PlayerData and applies the day's headline sale to each price.

# One buy button on a row.
class PackView:
	var quantity: int
	var base_price: float
	var button: Button

# One ingredient row: its stock field, the labels to fill, and three packs.
class RowView:
	var field: String
	var stock_label: Label
	var note_label: Label
	var packs: Array[PackView] = []

@onready var _money_label: Label = $Layout/Column/Header/Money
@onready var _notice: Label = $Layout/Column/Notice
@onready var _rows_box: VBoxContainer = $Layout/Column/Scroll/Rows

var _rows: Array[RowView] = []
# One free rescue pack per ingredient per day, stamped with the day it was used.
var _free_used: Dictionary[String, int] = {}

func _ready() -> void:
	_build_rows()
	if not PlayerData.profile_updated.is_connected(_refresh):
		PlayerData.profile_updated.connect(_refresh)
	# A headline that re-prices the packs must redraw them the moment it rolls.
	if not PlayerData.news_changed.is_connected(_refresh):
		PlayerData.news_changed.connect(_refresh)
	visibility_changed.connect(_on_visibility_changed)
	_refresh()

func _on_visibility_changed() -> void:
	if not visible:
		return
	# Drop any notice from last time, so a stale "shelf is full" does not greet
	# the player after they bought storage.
	_set_notice("")
	_refresh()

# Binds the scene's rows to the ShopCatalog. The first pack is the smallest
# one, and is the only one the rescue rule can hand over free.
func _build_rows() -> void:
	for item: ShopItem in ShopCatalog.all():
		var row: Control = _rows_box.get_node_or_null(item.row_name) as Control
		if row == null:
			continue
		var view: RowView = RowView.new()
		view.field = item.field
		view.stock_label = row.get_node("Info/Stock") as Label
		view.note_label = row.get_node("Info/Note") as Label
		for index: int in ShopItem.PACK_COUNT:
			var pack: PackView = PackView.new()
			pack.quantity = item.quantity_at(index)
			pack.base_price = item.base_price_at(index)
			pack.button = row.get_node("Buy%d" % (index + 1)) as Button
			pack.button.pressed.connect(
				_buy_item.bind(view.field, pack.quantity, pack.base_price, index == 0))
			view.packs.append(pack)
		_rows.append(view)

# --- State -> UI ---------------------------------------------------------

func _refresh() -> void:
	if _money_label == null:
		return
	_money_label.text = "Money: $%.2f" % PlayerData.money
	for row: RowView in _rows:
		var capacity: int = PlayerData.capacity_for(row.field)
		var held: int = PlayerData.stock_of(row.field)
		if row.stock_label != null:
			row.stock_label.text = "In stock: %d / %d" % [held, capacity]
		if row.note_label != null:
			row.note_label.text = _note_for(row.field, held, capacity)
		for index: int in row.packs.size():
			_refresh_pack(row, row.packs[index], index == 0, held, capacity)

func _refresh_pack(row: RowView, pack: PackView, is_smallest: bool, held: int, capacity: int) -> void:
	if pack.button == null:
		return
	# Only the smallest pack of a short ingredient can be free, and only while
	# the whole day is unreachable. Decided here so label and click agree.
	var free: bool = is_smallest and _is_free_pack(row.field, pack.quantity)
	var add_quantity: int = _free_grant(row.field, pack.quantity) if free else pack.quantity
	# Locked as soon as THIS pack would overfill the shelf, not only once the
	# shelf is already full.
	pack.button.disabled = held + add_quantity > capacity
	if free:
		pack.button.text = "Free %d\nRescue" % add_quantity
	else:
		# Re-priced from the base on every refresh, so the row always shows
		# today's headline sale and nothing older.
		pack.button.text = "Buy %d\n$%.2f" % [pack.quantity, _sale_price(row.field, pack.base_price)]

# What the night will cost and how much room is left for another pack.
func _note_for(field: String, held: int, capacity: int) -> String:
	var parts: PackedStringArray = []
	if field == "lemon_stock":
		if held <= 0:
			parts.append("Nothing on the shelf.")
		else:
			var days: int = Inventory.days_left(PlayerData.lemon_lots, PlayerData.day_count)
			parts.append("Oldest crate keeps %d more day%s." % [days, "" if days == 1 else "s"])
	if field == "ice_stock" and held > 0:
		var melted: int = Inventory.ice_melted(held,
			Inventory.melt_save(PlayerData.upgrade_levels), PlayerData.today_weather())
		if melted <= 0:
			parts.append("Too small a holding to melt.")
		else:
			parts.append("Tonight will melt about %d." % melted)
	var room: int = maxi(0, capacity - held)
	if room <= 0:
		parts.append("The shelf is full. Buy more storage in Upgrades.")
	else:
		parts.append("Room for %d more." % room)
	return " ".join(parts)

func _sale_price(field: String, base_price: float) -> float:
	return base_price * NewsCatalog.sale_multiplier(PlayerData.current_news(), field)

func _set_notice(text: String) -> void:
	if _notice != null and is_instance_valid(_notice):
		_notice.text = text

# --- Input ---------------------------------------------------------------

# Purchases go through PlayerData.add_stock(), which only accepts what fits on
# the stand, so money can never buy stock the shelves cannot hold.
func _buy_item(field: String, quantity: int, base_price: float, can_be_free: bool = false) -> void:
	if can_be_free and _is_free_pack(field, quantity):
		_take_free_pack(field, quantity)
		return
	# Priced at the click, from the base, so the charge is always the sale the
	# button is showing at that moment.
	var price: float = _sale_price(field, base_price)
	if price > PlayerData.money:
		_set_notice("Not enough money for that pack.")
		return
	var accepted: int = PlayerData.add_stock(field, quantity)
	if accepted <= 0:
		_set_notice("No room left for %s. Buy more storage in Upgrades." % ShopCatalog.display_name_for(field))
		return
	PlayerData.money -= price
	PlayerData.note_spend(price)
	if accepted < quantity:
		_set_notice("Only %d of %d fit on the shelf, so the rest stayed at the store."
			% [accepted, quantity])
	else:
		_set_notice("%d %s added." % [accepted, ShopCatalog.display_name_for(field).to_lower()])
	PlayerData.profile_updated.emit()

# --- Rescue packs --------------------------------------------------------

# True while this pack is the free way back into the day: the till cannot buy
# its way to one pitcher, this ingredient is below that floor, the free pack has
# not been taken today, and this is the smallest pack on the row.
func _is_free_pack(field: String, quantity: int) -> bool:
	if _free_used.get(field, 0) == PlayerData.day_count:
		return false
	var need: int = PlayerData.pitcher_need(field)
	if need <= 0 or PlayerData.stock_of(field) >= need:
		return false
	if quantity > ShopCatalog.smallest_quantity_for(field):
		return false
	return not _can_afford_pitcher_materials()

# How much a rescue pack delivers: the pack's own size, or enough of the
# shortfall to reach the pitcher floor when the pack alone is smaller than it.
func _free_grant(field: String, quantity: int) -> int:
	var need: int = maxi(0, PlayerData.pitcher_need(field))
	return maxi(quantity, need - PlayerData.stock_of(field))

# Hands over the rescue pack through PlayerData.add_stock(), the same door a
# paid pack uses, so it can never push a shelf past its limit.
func _take_free_pack(field: String, quantity: int) -> void:
	var grant: int = _free_grant(field, quantity)
	var accepted: int = PlayerData.add_stock(field, grant)
	_free_used[field] = PlayerData.day_count
	if accepted <= 0:
		_set_notice("The %s shelf is already full, so no free pack was needed."
			% ShopCatalog.display_name_for(field).to_lower())
	elif accepted < grant:
		_set_notice("Free pack: only %d of %d fit, and nothing was charged." % [accepted, grant])
	else:
		_set_notice("Free %s pack: %d added, no charge."
			% [ShopCatalog.display_name_for(field).to_lower(), accepted])
	PlayerData.profile_updated.emit()

# True when the till covers the cheapest pack of every ingredient the stand is
# short of for one pitcher.
func _can_afford_pitcher_materials() -> bool:
	var cost: float = 0.0
	for field: String in PlayerData.pitcher_fields():
		var need: int = PlayerData.pitcher_need(field)
		if need <= 0 or PlayerData.stock_of(field) >= need:
			continue
		cost += _cheapest_pack_price(field)
	return PlayerData.money >= cost

# Sale-adjusted price of the cheapest pack on an ingredient's row.
func _cheapest_pack_price(field: String) -> float:
	var item: ShopItem = ShopCatalog.item_for_field(field)
	if item == null:
		return 0.0
	var best: float = -1.0
	for index: int in ShopItem.PACK_COUNT:
		var price: float = _sale_price(field, item.base_price_at(index))
		if best < 0.0 or price < best:
			best = price
	return maxf(0.0, best)
