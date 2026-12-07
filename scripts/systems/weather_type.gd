class_name WeatherType extends Resource
## One kind of weather (clear, rain, ...). Biomes pick from these through a WeatherTable.

@export var id: StringName = &""

@export_group("Sky")
@export var cover := Vector2(0.1, 0.35) ## Cloud cover range this fades to (0 = clear, 1 = overcast).

@export_group("Timing")
@export var min_duration := 120.0 ## Seconds it lasts, picked randomly in this range.
@export var max_duration := 300.0
## Ids of weathers this may directly follow. Empty = can follow anything.
## Ignored when the player walks into a biome (or hour) where the current weather isn't allowed.
@export var can_follow: Array[StringName] = []

@export_group("Precipitation")
@export var precipitation: PackedScene ## A particles scene that falls around the player. Empty = none.
@export_range(0.0, 1.0) var precipitation_min_cover := 0.7 ## Only falls once clouds have thickened this much.
@export var wind_influence := 1.0 ## How much the wind pushes the particles sideways.
