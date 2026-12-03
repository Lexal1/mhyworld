class_name FluidBlock extends Block
## A block that holds fluid. How much each cell holds lives in Chunk.fluid_levels,
## never here (this resource is shared by every cell). FluidSystem runs the flow.

@export_range(1, 255) var capacity := 8 ## Units a full cell holds.
@export_range(1, 255) var flow_rate := 4 ## Most units one cell can push out per tick.
@export_range(1, 10) var ticks_per_flow := 1 ## Higher = thicker, slower fluid.
