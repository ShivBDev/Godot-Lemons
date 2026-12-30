class_name ShopItem
extends Resource

# One ingredient row in the shop. Every row has exactly three packs, matching
# the three buy buttons in the scene, so the data stays flat and typed.
# Prices here are base prices; the day's headline sale is applied live.

const PACK_COUNT: int = 3

@export var field: String = ""
@export var row_name: String = ""
@export var display_name: String = ""
@export var sort_order: int = 0
@export var small_quantity: int = 0
@export var small_price: float = 0.0
@export var medium_quantity: int = 0
@export var medium_price: float = 0.0
@export var large_quantity: int = 0
@export var large_price: float = 0.0

func quantity_at(pack_index: int) -> int:
	match pack_index:
		0: return small_quantity
		1: return medium_quantity
		2: return large_quantity
	return 0

func base_price_at(pack_index: int) -> float:
	match pack_index:
		0: return small_price
		1: return medium_price
		2: return large_price
	return 0.0

func smallest_quantity() -> int:
	return mini(small_quantity, mini(medium_quantity, large_quantity))
