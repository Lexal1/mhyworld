class_name Season extends Resource
## One season. Seasons lists these in order; each lasts one in-game day:
## midnight to noon is early [season], noon to midnight is late [season].

@export var id: StringName = &""

@export_group("Climate")
## Added to every biome's temperature / humidity (scaled by Biome.seasonal_swing).
## These are the values at the season's midpoint (noon); between seasons they blend smoothly.
@export_range(-1.0, 1.0) var temperature := 0.0
@export_range(-1.0, 1.0) var humidity := 0.0

@export_group("Weather")
## Weather id -> chance multiplier while this season lasts. Missing ids = 1 (no change).
@export var weather_weights: Dictionary[StringName, float] = {}

@export_group("Sky")
## How strong cloud shadows are during this season (0 = none). Crossfades with the neighbouring
## seasons overnight, so it never changes while the sun is up.
@export_range(0.0, 1.0) var cloud_shadows := 0.0

@export_group("Textures")
## Block id -> the atlas tiles it uses during early [season]. Missing blocks keep their own.
@export var early_textures: Dictionary[StringName, BlockAtlasPosition] = {}
## Same, for late [season]. A block missing here falls back to early_textures.
@export var late_textures: Dictionary[StringName, BlockAtlasPosition] = {}


func weather_weight(weather_id: StringName) -> float:
	return weather_weights.get(weather_id, 1.0)


## The atlas override for `block_id`, or null to keep the block's own tiles.
func texture_for(block_id: StringName, late: bool) -> BlockAtlasPosition:
	if late and late_textures.has(block_id): return late_textures[block_id]
	return early_textures.get(block_id)
