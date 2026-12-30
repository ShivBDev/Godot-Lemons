extends Node

# Today's headlines. News items are NewsItem resources loaded once at startup.
# DaySimulation rolls one at day end, stores it on PlayerData.news_id, and it
# applies to the next day only.

const NEWS_DIRECTORY: String = "res://scripts/news/news_items"

var _news_items: Dictionary[String, NewsItem] = {}
var _news_list: Array[NewsItem] = []

func _init() -> void:
	for file_name: String in ResourceLoader.list_directory(NEWS_DIRECTORY):
		if file_name.get_extension() not in ["tres", "res"]:
			continue
		var news: NewsItem = ResourceLoader.load(NEWS_DIRECTORY.path_join(file_name)) as NewsItem
		if news != null:
			_news_items[news.news_id] = news
			_news_list.append(news)

func all() -> Dictionary[String, NewsItem]:
	return _news_items

func count() -> int:
	return _news_items.size()

func get_item(id: String) -> NewsItem:
	return _news_items.get(id, null)

func roll() -> String:
	if _news_items.is_empty():
		return ""
	var news: NewsItem = _news_list[randi() % _news_list.size()]
	return news.news_id

func headline(id: String) -> String:
	var news: NewsItem = get_item(id)
	return "" if news == null else news.text

func applies_to_area(id: String, area_id: MapArea.AreaID) -> bool:
	var news: NewsItem = get_item(id)
	if news == null:
		return false
	var target_area: String = str(news.data)
	return target_area.is_empty() or target_area.to_upper() == MapArea.ID2Str(area_id).to_upper()

func sale_multiplier(id: String, field: String) -> float:
	var news: NewsItem = get_item(id)
	if news == null or news.effect != NewsItem.EffectTarget.SALE:
		return 1.0
	var sale_field: String = str(news.data)
	if not sale_field.is_empty() and sale_field != field:
		return 1.0
	return maxf(0.1, news.value)

func recipe_shift(id: String) -> Dictionary:
	var news: NewsItem = get_item(id)
	if news == null or news.effect != NewsItem.EffectTarget.RECIPE:
		return {}
	if typeof(news.data) != TYPE_DICTIONARY:
		return {}
	return news.data
