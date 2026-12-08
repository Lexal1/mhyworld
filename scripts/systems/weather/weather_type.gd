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

@export_group("Climate")
## Chance multipliers from the climate of the biome under a cell (Biome.temperature / humidity, -1..1,
## shifted by the season, see Seasons.climate).
## A biome at 0 gets 1 (no change); toward -1 / 1 it blends to these (on a sqrt curve).
@export var dry_weight := 1.0 ## At humidity -1.
@export var wet_weight := 1.0 ## At humidity 1.
@export var cold_weight := 1.0 ## At temperature -1.
@export var hot_weight := 1.0 ## At temperature 1.
## Can't happen above this temperature (e.g. snow). Toward it, its chance and precipitation fade out
## over `temperature_fade`, so a warming season ends it smoothly. 1 = no limit.
@export_range(-1.0, 1.0) var max_temperature := 1.0
@export_range(0.01, 1.0) var temperature_fade := 0.15

@export_group("Precipitation")
@export var precipitation: PackedScene ## A particles scene that falls around the player. Empty = none.
@export_range(0.0, 1.0) var precipitation_min_cover := 0.7 ## Only falls once clouds have thickened this much.
@export var wind_influence := 1.0 ## How much the wind pushes the particles sideways.
## Wind -> starting sideways speed of the particles, so they fall slanted (and the rain scene's
## streaks tilt with them). 0 = straight down.
@export var wind_tilt := 4.0
## Fog distance in blocks at full intensity; the fog closes in as the precipitation gets heavier. 0 = no extra fog.
@export var fog_end := 0.0
## Strength range (0..1) the precipitation wanders between during the weather. Scales particles, splashes and sound.
@export var intensity := Vector2(1.0, 1.0)
@export var intensity_change_seconds := Vector2(15.0, 45.0) ## How often a new strength is picked, in this range.
@export var splash: PackedScene ## A one-shot particles scene played where drops land (ground or water). Empty = none.
@export var splashes_per_second := 40.0 ## At full intensity.

@export_group("Accumulation")
@export var accumulates: StringName = &"" ## Id of a fluid block that builds up on open ground while it falls (e.g. &"snow"). Empty = none.
@export var accumulation_per_second := 0.0 ## Units added per second around the player, at full intensity.

@export_group("Sound")
@export var sound: AudioStream ## Loops while precipitation falls. Muffled when the player is sheltered. Empty = silent.
@export var sound_volume_db := 0.0 ## At full intensity.


## How much more (or less) likely this is in a biome with this climate.
func climate_weight(temperature: float, humidity: float) -> float:
	# sqrt: most biomes sit around +-0.5, so the blend leans toward the extremes early.
	var wet := lerpf(1.0, wet_weight if humidity > 0.0 else dry_weight, sqrt(absf(humidity)))
	var heat := lerpf(1.0, hot_weight if temperature > 0.0 else cold_weight, sqrt(absf(temperature)))
	return maxf(wet * heat, 0.0) * temperature_scale(temperature)


## 1 well below max_temperature, fading to 0 at it.
func temperature_scale(temperature: float) -> float:
	if max_temperature >= 1.0: return 1.0
	return 1.0 - smoothstep(max_temperature - temperature_fade, max_temperature, temperature)
