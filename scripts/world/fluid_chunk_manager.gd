class_name FluidChunkManager extends Node
## The link between chunks and the fluid simulation. FluidSystem is a child node (set in the scene).

@export var system: FluidSystem

var _chunks: ChunkManager


func setup(world: World, chunks: ChunkManager) -> void:
	_chunks = chunks
	system.world = world


## Call inside the chunk lock after changing block `i`.
func apply_edit(chunk: Chunk, i: int, old_idx: int, new_idx: int) -> void:
	system.apply_edit(chunk, i, old_idx, new_idx)


func forget_chunk(chunk: Chunk) -> void:
	system.forget_chunk(chunk)


## True if `pos` is below the fluid surface of its cell.
func fluid_fill_at(pos: Vector3) -> float:
	var b := Vector3i(pos.floor())
	var chunk := _chunks.get_chunk(_chunks.chunk_of_block(b))
	if chunk == null or not chunk.hasChunkGenerated or not chunk.blocksMutex.try_lock(): return 0.0
	var l: Vector3i = _chunks.local_in_chunk(b)
	var i := Chunk.block_index(l.x, l.y, l.z)
	var fluid := BlockRegistry.get_by_idx(chunk.blocks[i]) as FluidBlock
	var fill := 0.0
	if fluid != null: fill = float(chunk.fluid_levels[i]) / fluid.capacity
	chunk.blocksMutex.unlock()
	if fluid == null: return 0.0
	if _chunks.get_block_at(pos + Vector3.UP) == fluid: return 1.0
	return fill

func is_in_fluid(pos: Vector3) -> bool:
	var fill := fluid_fill_at(pos)
	if fill <= 0.0: return false
	return fill >= 1.0 or pos.y - floorf(pos.y) < fill
