class_name NewsItem
extends Resource

enum EffectTarget { TRAFFIC, PRICE, PATIENCE, LINE, TEMP, RAIN, RECIPE, SALE }

@export var news_id: String = ""
@export_multiline var text: String = ""
@export var effect: EffectTarget = EffectTarget.TRAFFIC
@export var value: float = 0.0
@export var data: Variant = null
# Weather the headline promises, on top of its main effect: 1 = hotter than the
# usual high, -1 = colder than the usual low, 0 = no promise. A TEMP headline
# takes its direction from the sign of value instead.
@export_range(-1, 1) var weather_push: int = 0
