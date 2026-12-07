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
## Strength range (0..1) the precipitation wanders between during the weather. Scales particles, splashes and sound.
@export var intensity := Vector2(1.0, 1.0)
@export var intensity_change_seconds := Vector2(15.0, 45.0) ## How often a new strength is picked, in this range.
@export var splash: PackedScene ## A one-shot particles scene played where drops land (ground or water). Empty = none.
@export var splashes_per_second := 40.0 ## At full intensity.

@export_group("Sound")
@export var sound: AudioStream ## Loops while precipitation falls. Muffled when the player is sheltered. Empty = silent.
@export var sound_volume_db := 0.0 ## At full intensity.
