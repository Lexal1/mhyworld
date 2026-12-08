class_name Biome extends Resource
## One terrain type. Any Biome .tres in BIOME_DIR is picked up automatically.

@export var id: StringName = &""

@export_group("Climate") # Where it appears. Both range -1..1.
@export_range(-1, 1) var temperature := 0.0
@export_range(-1, 1) var humidity := 0.0
## How strongly seasons (and their day-to-day wobble) shift this climate at runtime. 0 = never changes.
## Only affects things that react to the climate (weather), never terrain generation.
@export_range(0.0, 2.0) var seasonal_swing := 1.0

@export_group("Shape") # Fractions of Global.world_height, so biomes scale with it.
@export_range(0.0, 1.0) var base_height := 0.35 ## Average ground level.
@export_range(0.0, 1.0) var amplitude := 0.15   ## How far the ground swings around that level.

@export_group("Blocks")
@export var surface_block: StringName = &"grass"
@export var filler_block: StringName = &"dirt"
@export var filler_depth := 4 ## Layers of filler under the surface, then stone.

@export_group("Map")
@export var map_color := Color("63b31dff") ## Colour on the planet picture.

@export_group("Weather")
@export var weather: WeatherTable ## Empty = the Weather node's default table.

@export_group("Audio")
@export var ambience: AudioStream ## Loops while the player is in this biome. Empty = silence.
@export_range(-40.0, 0.0) var ambience_volume_db := 0.0
