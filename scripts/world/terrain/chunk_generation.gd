class_name ChunkGeneration extends RefCounted
## Fills a Chunk's blocks and fluid levels from its TerrainGenerator. Runs on worker threads.

const SX := Chunk.SX
const SY := Chunk.SY
const SZ := Chunk.SZ

var chunk: Chunk


func _init(owner_chunk: Chunk) -> void:
	chunk = owner_chunk


## Terrain height in world blocks. Only depends on world x and z.
func height_at(gx: int, gz: int) -> int:
	return chunk.terrain.sample_column(gx, gz).x


func generate() -> void:
	var c := chunk
	var terrain := c.terrain
	var blocks_mutex := c.blocksMutex # kept, in case the chunk is freed mid-generation
	blocks_mutex.lock()
	c.hasChunkGenerated = false

	var cp := c.chunk_position
	var origin := cp * Global.CHUNK_SIZE # world coords of this chunk's corner
	var new_blocks := PackedInt32Array()
	var new_fluid := PackedByteArray()
	new_blocks.resize(SX * SY * SZ)
	new_fluid.resize(SX * SY * SZ)

	for x in SX:
		for z in SZ:
			if Global.gameIsQuitting or not is_instance_valid(c):
				blocks_mutex.unlock()
				return
			# Height only depends on x and z, so compute it once per column.
			var col := terrain.sample_column(origin.x + x, origin.z + z)
			for y in SY:
				new_blocks[Chunk.block_index(x, y, z)] = terrain.block_at(
					origin.x + x, origin.y + y, origin.z + z, col)
	# Fluids the terrain places (the sea, snow on top of the ground) start full.
	var caps := PackedByteArray()
	caps.resize(BlockRegistry.count())
	var any_fluid := false
	for k in caps.size():
		var f := BlockRegistry.get_by_idx(k) as FluidBlock
		if f != null:
			caps[k] = f.capacity
			any_fluid = true
	if any_fluid:
		for k in new_blocks.size():
			var b := new_blocks[k]
			if b < caps.size() and caps[b] > 0: new_fluid[k] = caps[b]
	# After the sea fill, so structures can set their own fluid levels.
	var new_spawns := terrain.features.apply(new_blocks, origin, new_fluid)
	if not is_instance_valid(c):
		blocks_mutex.unlock()
		return

	c.generated_at = cp
	c.blocks = new_blocks
	c.fluid_levels = new_fluid
	c.spawns = new_spawns
	c.generation += 1
	blocks_mutex.unlock()
	c.hasChunkGenerated = true
