extends Node

# Every area is a MapArea resource in AREA_DIRECTORY, loaded once at startup.
# Nothing in the game reads the .tres files directly. Autoloaded as AreaCatalog.

const AREA_DIRECTORY: String = "res://scripts/data/areas/areas"

var _areas: Dictionary[MapArea.AreaID, MapArea] = {}
var _area_list: Array[MapArea] = []
var _team_pair: Array[int] = [0, 1]

func _init() -> void:
	for file_name: String in ResourceLoader.list_directory(AREA_DIRECTORY):
		if file_name.get_extension() not in ["tres", "res"]:
			continue
		var area: MapArea = ResourceLoader.load(AREA_DIRECTORY.path_join(file_name)) as MapArea
		if area != null:
			_areas[area.id] = area
			_area_list.append(area)
	_area_list.sort_custom(func(first: MapArea, second: MapArea) -> bool: return first.id < second.id)
	roll_new_team_themes()

func all() -> Array[MapArea]:
	return _area_list

func get_area(id: MapArea.AreaID) -> MapArea:
	return _areas.get(id, null)

func has_area(id: MapArea.AreaID) -> bool:
	return _areas.has(id)

# Draws the two stadium kits the crowd wears today.
func roll_new_team_themes() -> void:
	var theme_count: int = MapArea.TEAM_THEMES.size()
	_team_pair[0] = randi() % theme_count
	_team_pair[1] = randi() % theme_count
	while _team_pair[1] == _team_pair[0]:
		_team_pair[1] = randi() % theme_count

func get_team_theme() -> Array[Dictionary]:
	var themes: Array[Dictionary] = []
	for theme_index: int in _team_pair:
		themes.append(MapArea.TEAM_THEMES[theme_index])
	return themes
