class_name ChunkMesher extends RefCounted
## Builds a Chunk's terrain mesh (and, through ChunkFluids, its fluid mesh) on worker threads,
## and schedules remeshes.

const SX := Chunk.SX
const SY := Chunk.SY
const SZ := Chunk.SZ
const LAYER := Chunk.LAYER

var chunk: Chunk ## Can be freed while a worker still runs: check is_instance_valid after long loops.
var fluids: ChunkFluids
var terrain: TerrainGenerator ## Cached so workers don't read it through `chunk`.

var solid_table: PackedByteArray
var hook_table: PackedByteArray
var block_defs: Array[Block] = [] ## block index -> Block, so meshing skips the registry call.
var air_idx: int

## One per BlockSurfaces class (opaque, cutout, blend), so only translucent tiles are drawn as transparent.
var _terrain_bufs: Array[BlockMesh.Buffers] = [BlockMesh.Buffers.new(), BlockMesh.Buffers.new(), BlockMesh.Buffers.new()]
var surface_materials: Array = [] ## Chunk.shaderMaterial's variant per BlockSurfaces class.
var surface_class := PackedByteArray() ## block index -> BlockSurfaces class. A copy, so workers never touch BlockSurfaces.

# Remesh bookkeeping
var mesh_lock := Mutex.new()    # one meshing at a time (the buffers are shared)
var _state_mutex := Mutex.new() # guards _meshing and the dirty flags
var _meshing := false
var _dirty := false       # full remesh wanted (terrain + fluid)
var _fluid_dirty := false # fluid-only remesh wanted

var neighbor_snaps: Array[PackedInt32Array] = [] # parallel to Chunk.NEIGHBOR_DIRS, empty = not available
var neighbor_fluid_snaps: Array[PackedByteArray] = [] # parallel to neighbor_snaps

var _cp := Vector3i.ZERO     # chunk position for the mesh being built
var _origin := Vector3i.ZERO # world coords of its corner


func _init(owner_chunk: Chunk) -> void:
	chunk = owner_chunk


## Main thread, from Chunk._ready.
func setup(shader_material: ShaderMaterial) -> void:
	fluids = chunk.fluids
	terrain = chunk.terrain
	solid_table = BlockRegistry.solid_table
	hook_table = BlockRegistry.hook_table
	block_defs.clear()
	for i in solid_table.size():
		block_defs.push_back(BlockRegistry.get_by_idx(i))
	air_idx = BlockRegistry.get_idx_of(&"air")
	surface_materials = BlockSurfaces.prepare(shader_material) # reads the atlas once
	surface_class = BlockSurfaces.classes()


func update() -> void:
	mesh_lock.lock()
	_update_mesh()
	mesh_lock.unlock()


## Remeshes on a worker thread. Requests made mid-mesh are merged into one extra pass.
## fluid_only = true skips the terrain mesh and its collision.
func request_remesh(fluid_only := false) -> void:
	_state_mutex.lock()
	if fluid_only: _fluid_dirty = true
	else: _dirty = true
	if _meshing: # the running worker will loop again
		_state_mutex.unlock()
		return
	_meshing = true
	_state_mutex.unlock()
	Global.Tasks.add_task(WorkerThreadPool.add_task(_remesh_loop, true))


func _remesh_loop() -> void:
	while true:
		_state_mutex.lock()
		var full := _dirty
		var fluid := _fluid_dirty
		if not full and not fluid:
			_meshing = false
			_state_mutex.unlock()
			return
		_dirty = false
		_fluid_dirty = false
		_state_mutex.unlock()
		if full: update() # already rebuilds the fluid too
		else: fluids.update()


func _update_mesh() -> void:
	if Global.gameIsQuitting or not is_instance_valid(chunk): return

	snapshot_neighbors()

	chunk.blocksMutex.lock()
	var snap := chunk.blocks.duplicate() # the only time the lock is held
	var fluid_snap := chunk.fluid_levels.duplicate()
	chunk.blocksMutex.unlock()

	_cp = chunk.chunk_position
	_origin = _cp * Global.CHUNK_SIZE
	var old_instance := chunk.mesh_instance # freed last, so collision never disappears
	var old_fluid := chunk.fluid_instance
	for b in _terrain_bufs: b.clear()
	fluids.clear()

	for y in SY:
		var y_inner := y > 0 and y < SY - 1
		for z in SZ:
			if Global.gameIsQuitting or not is_instance_valid(chunk): return
			var yz_inner := y_inner and z > 0 and z < SZ - 1
			var row := (y * SZ + z) * SX
			for x in SX:
				var idx := row + x
				var block := snap[idx]
				if block == air_idx: continue
				# Interior blocks can be checked against `snap` directly.
				var inner := yz_inner and x > 0 and x < SX - 1
				# `and` stops at the first non-solid neighbour, so exposed blocks exit fast.
				if inner and hook_table[block] == 0 \
						and solid_table[snap[idx - 1]] == 1 and solid_table[snap[idx + 1]] == 1 \
						and solid_table[snap[idx - SX]] == 1 and solid_table[snap[idx + SX]] == 1 \
						and solid_table[snap[idx - LAYER]] == 1 and solid_table[snap[idx + LAYER]] == 1:
					continue
				_create_block(snap, fluid_snap, Vector3i(x, y, z), idx, inner, block)

	# All-air or fully buried chunks have no faces, so no mesh (and no collision) is built.
	var new_instance: MeshInstance3D = null
	var terrain_mesh: ArrayMesh = null
	for k in _terrain_bufs.size():
		terrain_mesh = _terrain_bufs[k].to_mesh(surface_materials[k], terrain_mesh)
	terrain_mesh = fluids.solid_fluid_buf.to_mesh(surface_materials[fluids.solid_fluid_class], terrain_mesh)
	if terrain_mesh:
		new_instance = MeshInstance3D.new()
		new_instance.mesh = terrain_mesh
		var faces := PackedVector3Array()
		for b in _terrain_bufs: faces.append_array(b.collision_faces())
		faces.append_array(fluids.solid_fluid_collision)
		new_instance.set_meta(&"collision_faces", faces)
	chunk.mesh_instance = new_instance
	for b in _terrain_bufs: b.clear() # don't keep a second copy of the geometry around
	fluids.clear_solid()

	var new_fluid := fluids.build_instance()

	if old_instance: old_instance.queue_free.call_deferred()
	if old_fluid: old_fluid.queue_free.call_deferred()
	if new_instance:
		chunk.add_child.call_deferred(new_instance)
		# Only chunks near the player get collision (World toggles it via collision_wanted).
		chunk.apply_collision.call_deferred(new_instance)
	if new_fluid: chunk.add_child.call_deferred(new_fluid)
	chunk.set_visible.call_deferred(true)
	chunk.on_chunk_ready.emit.call_deferred(chunk)


## Copies each neighbour's blocks, or leaves an empty array if it can't be used right now.
func snapshot_neighbors() -> void:
	neighbor_snaps.clear()
	neighbor_fluid_snaps.clear()
	var world := chunk._world
	var can_look := not Engine.is_editor_hint() and world != null and world.has_method("lookup_chunk")
	var cp := chunk.chunk_position
	for d in Chunk.NEIGHBOR_DIRS:
		var snap := PackedInt32Array()
		var fsnap := PackedByteArray()
		if can_look:
			var n: Chunk = world.lookup_chunk(cp + d)
			if n != null and n != chunk and n.hasChunkGenerated:
				n.blocksMutex.lock()
				if n.generated_at == n.chunk_position:
					snap = n.blocks.duplicate()
					fsnap = n.fluid_levels.duplicate()
				n.blocksMutex.unlock()
		neighbor_snaps.push_back(snap)
		neighbor_fluid_snaps.push_back(fsnap)


## Block index at a spot that may be just outside this chunk. -1 if unknown.
func block_at(snap: PackedInt32Array, x: int, y: int, z: int) -> int:
	if x < 0 or x >= SX or y < 0 or y >= SY or z < 0 or z >= SZ:
		if Engine.is_editor_hint(): return -1
		var d := Vector3i(
			-1 if x < 0 else (1 if x >= SX else 0),
			-1 if y < 0 else (1 if y >= SY else 0),
			-1 if z < 0 else (1 if z >= SZ else 0))
		var k := Chunk.NEIGHBOR_DIRS.find(d)
		if k < 0: return -1 # diagonal chunk, not snapshotted
		var ns := neighbor_snaps[k]
		if ns.is_empty(): return -1
		return ns[Chunk.block_index(posmod(x, SX), posmod(y, SY), posmod(z, SZ))]
	return snap[Chunk.block_index(x, y, z)]


func _is_transparent(snap: PackedInt32Array, x: int, y: int, z: int) -> bool:
	if x < 0 or x >= SX or y < 0 or y >= SY or z < 0 or z >= SZ:
		if Engine.is_editor_hint(): return true
		var d := Vector3i(
			-1 if x < 0 else (1 if x >= SX else 0),
			-1 if y < 0 else (1 if y >= SY else 0),
			-1 if z < 0 else (1 if z >= SZ else 0))
		var ns := neighbor_snaps[Chunk.NEIGHBOR_DIRS.find(d)]
		if not ns.is_empty():
			return solid_table[ns[Chunk.block_index(posmod(x, SX), posmod(y, SY), posmod(z, SZ))]] == 0
		# Neighbour not loaded or busy: fall back to the noise like before.
		return not terrain.is_solid(_origin.x + x, _origin.y + y, _origin.z + z)
	return solid_table[snap[Chunk.block_index(x, y, z)]] == 0


## `inner` = not on the chunk's edge, so all 6 neighbours are in `snap` at idx +- 1/SX/LAYER.
func _create_block(snap: PackedInt32Array, fluid_snap: PackedByteArray, pos: Vector3i, idx: int, inner: bool, block: int) -> void:
	var block_data := block_defs[block]
	if block_data is FluidBlock:
		fluids.create_fluid(snap, fluid_snap, pos, block, block_data)
		return

	if block_data.render_cube:
		var atlas := block_data.atlas_position
		var e := block_data.emission
		var p := Vector3(pos)
		var buf := _terrain_bufs[surface_class[block]]
		var g := _origin + pos
		var r := BlockMesh.block_random(g) # when its seasonal tiles switch
		var tint := terrain.grass_tint_at(g.x, g.z) if block_data.tinted else -1.0 # one shade per block
		if inner:
			if solid_table[snap[idx + LAYER]] == 0: buf.add_face(BlockMesh.TOP,    p, atlas.TOP, e, block, 0, r, tint)
			if solid_table[snap[idx - LAYER]] == 0: buf.add_face(BlockMesh.BOTTOM, p, atlas.BOTTOM, e, block, 1, r)
			if solid_table[snap[idx + SX]] == 0:    buf.add_face(BlockMesh.NORTH,  p, atlas.NORTH, e, block, 2, r)
			if solid_table[snap[idx - SX]] == 0:    buf.add_face(BlockMesh.SOUTH,  p, atlas.SOUTH, e, block, 3, r)
			if solid_table[snap[idx + 1]] == 0:     buf.add_face(BlockMesh.EAST,   p, atlas.EAST, e, block, 4, r)
			if solid_table[snap[idx - 1]] == 0:     buf.add_face(BlockMesh.WEST,   p, atlas.WEST, e, block, 5, r)
		else:
			if _is_transparent(snap, pos.x, pos.y + 1, pos.z): buf.add_face(BlockMesh.TOP,    p, atlas.TOP, e, block, 0, r, tint)
			if _is_transparent(snap, pos.x, pos.y - 1, pos.z): buf.add_face(BlockMesh.BOTTOM, p, atlas.BOTTOM, e, block, 1, r)
			if _is_transparent(snap, pos.x, pos.y, pos.z + 1): buf.add_face(BlockMesh.NORTH,  p, atlas.NORTH, e, block, 2, r)
			if _is_transparent(snap, pos.x, pos.y, pos.z - 1): buf.add_face(BlockMesh.SOUTH,  p, atlas.SOUTH, e, block, 3, r)
			if _is_transparent(snap, pos.x + 1, pos.y, pos.z): buf.add_face(BlockMesh.EAST,   p, atlas.EAST, e, block, 4, r)
			if _is_transparent(snap, pos.x - 1, pos.y, pos.z): buf.add_face(BlockMesh.WEST,   p, atlas.WEST, e, block, 5, r)

	if hook_table[block] == 1 and not Engine.is_editor_hint():
		block_data.on_block_created(pos, _cp, chunk)
