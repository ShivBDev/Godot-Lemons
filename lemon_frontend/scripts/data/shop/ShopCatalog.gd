extends RefCounted
class_name ShopCatalog

# The shop's ingredient rows, loaded from ShopItem resources on first use.
# ShopMenu reads this catalog; nothing else in the game knows pack prices.

const ITEM_DIRECTORY: String = "res://scripts/data/shop/items"

static var _items: Array[ShopItem] = []
static var _items_by_field: Dictionary[String, ShopItem] = {}

static func _ensure_loaded() -> void:
	if not _items.is_empty():
		return
	for file_name: String in ResourceLoader.list_directory(ITEM_DIRECTORY):
		if file_name.get_extension() not in ["tres", "res"]:
			continue
		var item: ShopItem = ResourceLoader.load(ITEM_DIRECTORY.path_join(file_name)) as ShopItem
		if item == null or item.field.is_empty():
			continue
		_items.append(item)
		_items_by_field[item.field] = item
	_items.sort_custom(func(first: ShopItem, second: ShopItem) -> bool:
		return first.sort_order < second.sort_order)

static func all() -> Array[ShopItem]:
	_ensure_loaded()
	return _items

static func item_for_field(field: String) -> ShopItem:
	_ensure_loaded()
	return _items_by_field.get(field, null)

static func display_name_for(field: String) -> String:
	var item: ShopItem = item_for_field(field)
	return field if item == null else item.display_name

static func smallest_quantity_for(field: String) -> int:
	var item: ShopItem = item_for_field(field)
	return 0 if item == null else item.smallest_quantity()
