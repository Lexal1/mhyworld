class_name FlammableData extends Resource
## How a block burns. Set it on a Block (or BlockDef); leave it empty for non-flammable blocks.
## FireSystem runs the fire and reads these numbers.

@export var burn_time := 6.0 ## Seconds on fire before it turns to ash.
@export var catch_rate := 0.4 ## Chance per second, per burning neighbour, that this block catches.
@export var fade_time := 10.0 ## Seconds to fully recover if the fire is put out just before ash.
@export var ash_block: StringName = &"ash" ## What it leaves behind.
