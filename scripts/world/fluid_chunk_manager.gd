class_name FluidChunkManager extends Node
## The link between chunks and the fluid simulation. FluidSystem is a child node (set in the scene).

@export var system: FluidSystem

var _chunks: ChunkManager


func setup(world: World, chunks: ChunkManager) -> void:
	_chunks = chunks
	system.world = world


## Call inside the chunk lock after changing block `i`. `displace` = false deletes the old fluid
## instead of pushing it into nearby cells.
func apply_edit(chunk: Chunk, i: int, old_idx: int, new_idx: int, displace := true) -> void:
	system.apply_edit(chunk, i, old_idx, new_idx, displace)


func forget_chunk(chunk: Chunk) -> void:
	system.forget_chunk(chunk)


## How full (0..1) the fluid cell at `pos` is, 1 if the same fluid is above it. 0 = no fluid.
## `swimmable_only` ignores walkable fluids (e.g. snow), which are stood on rather than swum in.
func fluid_fill_at(pos: Vector3, swimmable_only := false) -> float:
	var b := Vector3i(pos.floor())
	var chunk := _chunks.get_chunk(_chunks.chunk_of_block(b))
	if chunk == null or not chunk.hasChunkGenerated or not chunk.blocksMutex.try_lock(): return 0.0
	var l: Vector3i = _chunks.local_in_chunk(b)
	var i := Chunk.block_index(l.x, l.y, l.z)
	var fluid := BlockRegistry.get_by_idx(chunk.blocks[i]) as FluidBlock
	var fill := 0.0
	if fluid != null: fill = float(chunk.fluid_levels[i]) / fluid.capacity
	chunk.blocksMutex.unlock()
	if fluid == null or (swimmable_only and fluid.walkable): return 0.0
	if _chunks.get_block_at(pos + Vector3.UP) == fluid: return 1.0
	return fill


## True if `pos` is below the fluid surface of its cell.
func is_in_fluid(pos: Vector3, swimmable_only := false) -> bool:
	var fill := fluid_fill_at(pos, swimmable_only)
	if fill <= 0.0: return false
	return fill >= 1.0 or pos.y - floorf(pos.y) < fill


## Takes up to `amount` units of fluid `fluid_idx` out of the cell at `pos`. Returns how many were taken.
func remove_fluid(pos: Vector3i, fluid_idx: int, amount: int) -> int:
	return system.remove_at(pos, fluid_idx, amount)


## How much walking through the fluid at `pos` is slowed, 0..1 (FluidBlock.max_slowdown scaled by how full it is).
func walk_slowdown_at(pos: Vector3) -> float:
	var b := Vector3i(pos.floor())
	var chunk := _chunks.get_chunk(_chunks.chunk_of_block(b))
	if chunk == null or not chunk.hasChunkGenerated or not chunk.blocksMutex.try_lock(): return 0.0
	var l: Vector3i = _chunks.local_in_chunk(b)
	var i := Chunk.block_index(l.x, l.y, l.z)
	var fluid := BlockRegistry.get_by_idx(chunk.blocks[i]) as FluidBlock
	var slow := 0.0
	if fluid != null: slow = fluid.max_slowdown * float(chunk.fluid_levels[i]) / fluid.capacity
	chunk.blocksMutex.unlock()
	return slow


## Puts up to `amount` units of fluid `fluid_idx` into the cell at `pos`. Returns how many went in.
func add_fluid(pos: Vector3i, fluid_idx: int, amount: int) -> int:
	return system.add_at(pos, fluid_idx, amount)
