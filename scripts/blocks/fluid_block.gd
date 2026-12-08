class_name FluidBlock extends Block
## A block that holds fluid. How much each cell holds lives in Chunk.fluid_levels,
## never here (this resource is shared by every cell). FluidSystem runs the flow.

@export_range(1, 255) var capacity := 8 ## Units a full cell holds.
@export_range(1, 255) var flow_rate := 4 ## Most units one cell can push out per tick.
@export_range(1, 20) var ticks_per_flow := 1 ## Higher = thicker, slower fluid.
## How far (in blocks) a cell looks along flat ground for a spot to fall into, and flows toward it. 0 = off.
@export_range(0, 16) var drop_search_range := 5
## A settled pool shares its units evenly across its surface instead of piling up where it landed.
@export var levels_out := true
## Average seconds a cell holding a single unit lasts before it evaporates. 0 = never.
@export var evaporate_seconds := 20.0

@export_group("Solid fluid")
## Stood on instead of swum in (e.g. snow): its surface gets collision `sink_depth` below what is drawn,
## and it is drawn with the terrain material as part of the terrain mesh instead of the water material.
@export var walkable := false
@export_range(0.0, 1.0) var sink_depth := 0.35 ## How far into a walkable fluid's surface you sink, in blocks.
@export var dig_tool: StringName = &"" ## Tool id that can clear it (e.g. &"shovel"). Empty = can't be dug out.
## Slows walking through it by up to this fraction, in a full cell (less the less there is). 0 = no slowdown.
@export_range(0.0, 1.0) var max_slowdown := 0.0

@export_group("Melting")
## Melts away (see MeltSystem) where the biome's temperature (-1..1, shifted by the season) is above this.
@export_range(-1.0, 1.0) var melt_above := 1.0
## Units melted per second in one column, per 1.0 of temperature above melt_above. 0 = never melts.
@export var melt_speed := 0.0
