@tool
class_name Chunk extends StaticBody3D

signal on_chunk_ready

const SX := Global.CHUNK_SIZE.x
const SY := Global.CHUNK_SIZE.y
const SZ := Global.CHUNK_SIZE.z
const LAYER := SX * SZ ## Index distance between a block and the one above it.
const NEIGHBOR_DIRS: Array[Vector3i] = [
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
	Vector3i(0, 1, 0), Vector3i(0, -1, 0),
	Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const FLUID_MATERIAL := preload("res://assets/resources/water_material.tres")

@export var shaderMaterial: ShaderMaterial
@export var auto_generate := true ## World turns this off and schedules generation itself.

# blocks[block_index(x, y, z)] = block index. Guarded by blocksMutex.
var blocks := PackedInt32Array()
var blocksMutex := Mutex.new()
var hasChunkGenerated := false
var collision_wanted := false ## Set by World: true only near the player.

# Remesh bookkeeping
var _mesh_lock := Mutex.new()   # one meshing at a time (the buffers are shared)
var _state_mutex := Mutex.new() # guards _meshing and _dirty
var _meshing := false
var _dirty := false        # full remesh wanted (terrain + fluid)
var _fluid_dirty := false  # fluid-only remesh wanted
var generated_at := Vector3i.ZERO # chunk position the current `blocks` were generated for
var _world: Node
var _neighbor_snaps: Array[PackedInt32Array] = [] # parallel to NEIGHBOR_DIRS, empty = not available

var solid_table: PackedByteArray
var hook_table: PackedByteArray
var block_defs: Array[Block] = [] ## block index -> Block, so meshing skips the registry call.
var air_idx: int

var terrain: TerrainGenerator
var _terrain_buf := BlockMesh.Buffers.new()
var mesh_instance: MeshInstance3D = null
var block_tags: Dictionary[Vector3, Variant] = {} # LightBlock stores its light here
var block_components := {} ## local block pos (Vector3i) -> {component id -> units}. Guarded by blocksMutex.
var generation := 0 ## Bumped each time new terrain is generated into this chunk.
var spawns: Array[Dictionary] = [] ## Entities the last generation's features asked for. Guarded by blocksMutex.

var fluid_levels := PackedByteArray() ## Parallel to `blocks`. Guarded by blocksMutex.
var fluid_instance: MeshInstance3D = null ## Fluid surface. No collision on purpose (walkable fluids are in mesh_instance).
var _fluid_buf := BlockMesh.Buffers.new()
var _neighbor_fluid_snaps: Array[PackedByteArray] = [] # parallel to _neighbor_snaps
## Walkable fluids (snow) are drawn as part of the terrain mesh, in their own surface,
## and their collision is their surface lowered by FluidBlock.sink_depth.
var _solid_fluid_buf := BlockMesh.Buffers.new()
var _solid_fluid_collision := PackedVector3Array()

var _chunk_position := Vector3i.ZERO
var chunk_position := Vector3i.ZERO:
	get:
		return _chunk_position
	set(value):
		_chunk_position = value
		position = Vector3(value * Global.CHUNK_SIZE)
		self.visible = false

static func block_index(x: int, y: int, z: int) -> int:
	return (y * SZ + z) * SX + x


func _ready() -> void:
	_world = get_parent()
	solid_table = BlockRegistry.solid_table
	hook_table = BlockRegistry.hook_table
	block_defs.clear()
	for i in solid_table.size():
		block_defs.push_back(BlockRegistry.get_by_idx(i))
	air_idx = BlockRegistry.get_idx_of(&"air")
	terrain = TerrainGenerator.for_seed(128 if Engine.is_editor_hint() else Global.world_seed)

	if Engine.is_editor_hint():
		# Noise seed is fixed in the editor, so this lands on the surface.
		chunk_position.y = _height_at(0, 0) / Global.CHUNK_SIZE.y

	var task := generate_and_update() if auto_generate else -1
	if task >= 0:
		Global.Tasks.add_task(task)


## Generates and meshes on a worker thread. Returns the task id (-1 in the editor, where it runs inline).
func generate_and_update() -> int:
	if Engine.is_editor_hint():
		_generate_and_update()
		return -1
	return WorkerThreadPool.add_task(_generate_and_update)


func _generate_and_update() -> void:
	destroy_blocks() # the old terrain goes away, so its blocks get their destroy hooks
	_generate()
	update()


## Runs on_block_destroyed for every block that could have something to clean up
## (components, or additions), then drops all per-block data. For regenerating or unloading.
func destroy_blocks() -> void:
	blocksMutex.lock()
	var table := BlockRegistry.hook_table # empty in the editor: only additions run there
	for i in blocks.size():
		var b := blocks[i]
		@warning_ignore("integer_division")
		var local := Vector3i(i % SX, i / LAYER, (i / SX) % SZ)
		if (b < table.size() and table[b] == 1) or block_components.has(local):
			BlockRegistry.get_by_idx(b).on_block_destroyed(local, chunk_position, self)
	# Anything a hook didn't clean up (e.g. state from a component that was switched off).
	for key in block_tags:
		var obj: Variant = block_tags[key]
		if obj is Node: (obj as Node).queue_free.call_deferred()
	block_tags = {}
	block_components = {}
	blocksMutex.unlock()


#region TerrainGen

## Terrain height in world blocks. Only depends on world x and z.
func _height_at(gx: int, gz: int) -> int:
	return terrain.sample_column(gx, gz).x

func _generate() -> void:
	blocksMutex.lock()
	hasChunkGenerated = false

	var origin := _chunk_position * Global.CHUNK_SIZE # world coords of this chunk's corner
	var new_blocks := PackedInt32Array()
	var new_fluid := PackedByteArray()
	new_blocks.resize(SX * SY * SZ)
	new_fluid.resize(SX * SY * SZ)

	for x in SX:
		for z in SZ:
			if Global.gameIsQuitting:
				blocksMutex.unlock()
				return
			# Height only depends on x and z, so compute it once per column.
			var col := terrain.sample_column(origin.x + x, origin.z + z)
			for y in SY:
				new_blocks[block_index(x, y, z)] = terrain.block_at(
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

	generated_at = _chunk_position
	blocks = new_blocks
	fluid_levels = new_fluid
	spawns = new_spawns
	generation += 1
	blocksMutex.unlock()
	hasChunkGenerated = true

#endregion

#region Meshing

func update() -> void:
	_mesh_lock.lock()
	_update_mesh()
	_mesh_lock.unlock()


func _update_mesh() -> void:
	if Global.gameIsQuitting: return

	_snapshot_neighbors()

	blocksMutex.lock()
	var snap := blocks.duplicate() # the only time the lock is held
	var fluid_snap := fluid_levels.duplicate()
	blocksMutex.unlock()

	var old_instance := mesh_instance # freed last, so collision never disappears
	var old_fluid := fluid_instance
	_terrain_buf.clear()
	_fluid_buf.clear()
	_solid_fluid_buf.clear()
	_solid_fluid_collision = PackedVector3Array()

	for y in SY:
		var y_inner := y > 0 and y < SY - 1
		for z in SZ:
			if Global.gameIsQuitting: return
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
	var terrain_mesh := _terrain_buf.to_mesh(shaderMaterial)
	terrain_mesh = _solid_fluid_buf.to_mesh(shaderMaterial, terrain_mesh)
	if terrain_mesh:
		new_instance = MeshInstance3D.new()
		new_instance.mesh = terrain_mesh
		var faces := _terrain_buf.collision_faces()
		faces.append_array(_solid_fluid_collision)
		new_instance.set_meta(&"collision_faces", faces)
	mesh_instance = new_instance
	_terrain_buf.clear() # don't keep a second copy of the geometry around
	_solid_fluid_buf.clear()
	_solid_fluid_collision = PackedVector3Array()

	var new_fluid := _build_fluid_instance()

	if old_instance: old_instance.queue_free.call_deferred()
	if old_fluid: old_fluid.queue_free.call_deferred()
	if new_instance:
		add_child.call_deferred(new_instance)
		# Only chunks near the player get collision (World toggles it via collision_wanted).
		_apply_collision.call_deferred(new_instance)
	if new_fluid: add_child.call_deferred(new_fluid)
	set_visible.call_deferred(true)
	on_chunk_ready.emit.call_deferred(self)


func _build_fluid_instance() -> MeshInstance3D:
	var fluid_mesh := _fluid_buf.to_mesh(FLUID_MATERIAL)
	_fluid_buf.clear()
	var inst: MeshInstance3D = null
	if fluid_mesh:
		inst = MeshInstance3D.new()
		inst.mesh = fluid_mesh
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fluid_instance = inst
	return inst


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
		else: update_fluid()


func _is_transparent(snap: PackedInt32Array, x: int, y: int, z: int) -> bool:
	if x < 0 or x >= SX or y < 0 or y >= SY or z < 0 or z >= SZ:
		if Engine.is_editor_hint(): return true
		var d := Vector3i(
			-1 if x < 0 else (1 if x >= SX else 0),
			-1 if y < 0 else (1 if y >= SY else 0),
			-1 if z < 0 else (1 if z >= SZ else 0))
		var ns := _neighbor_snaps[NEIGHBOR_DIRS.find(d)]
		if not ns.is_empty():
			return solid_table[ns[block_index(posmod(x, SX), posmod(y, SY), posmod(z, SZ))]] == 0
		# Neighbour not loaded or busy: fall back to the noise like before.
		var origin := _chunk_position * Global.CHUNK_SIZE
		return not terrain.is_solid(origin.x + x, origin.y + y, origin.z + z)
	return solid_table[snap[block_index(x, y, z)]] == 0


## `inner` = not on the chunk's edge, so all 6 neighbours are in `snap` at idx +- 1/SX/LAYER.
func _create_block(snap: PackedInt32Array, fluid_snap: PackedByteArray, pos: Vector3i, idx: int, inner: bool, block: int) -> void:
	var block_data := block_defs[block]
	if block_data is FluidBlock:
		_create_fluid(snap, fluid_snap, pos, block, block_data)
		return

	if block_data.render_cube:
		var atlas := block_data.atlas_position
		var e := block_data.emission
		var p := Vector3(pos)
		var buf := _terrain_buf
		var r := BlockMesh.block_random(_chunk_position * Global.CHUNK_SIZE + pos) # when its seasonal tiles switch
		var g := _chunk_position * Global.CHUNK_SIZE + pos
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
		block_data.on_block_created(pos, chunk_position, self)

func _create_fluid(snap: PackedInt32Array, fluid_snap: PackedByteArray, pos: Vector3i, block: int, fluid: FluidBlock) -> void:
	if fluid_snap.is_empty() or fluid_snap[block_index(pos.x, pos.y, pos.z)] <= 0: return
	var c := PackedFloat32Array()
	c.resize(4)
	var full := true
	for cz in 2:
		for cx in 2:
			var h := _corner_height(snap, fluid_snap, pos, cx, cz, block, fluid.capacity)
			c[cx + 2 * cz] = h
			if h < 1.0: full = false

	var above := _block_at(snap, pos.x, pos.y + 1, pos.z)
	var a := fluid.atlas_position
	var buf := _solid_fluid_buf if fluid.walkable else _fluid_buf
	if above != block and (above < 0 or solid_table[above] == 0 or not full):
		buf.add_face_corners(BlockMesh.TOP, Vector3(pos), c, a.TOP)
		if fluid.walkable: _add_sunk_top(pos, c, fluid.sink_depth)
	# Walls only face air. Same-fluid neighbours share corner heights, so they need none.
	_fluid_side(buf, snap, BlockMesh.BOTTOM, pos, Vector3i(0, -1, 0), a.BOTTOM, block, c)
	_fluid_side(buf, snap, BlockMesh.NORTH, pos, Vector3i(0, 0, 1), a.NORTH, block, c)
	_fluid_side(buf, snap, BlockMesh.SOUTH, pos, Vector3i(0, 0, -1), a.SOUTH, block, c)
	_fluid_side(buf, snap, BlockMesh.EAST, pos, Vector3i(1, 0, 0), a.EAST, block, c)
	_fluid_side(buf, snap, BlockMesh.WEST, pos, Vector3i(-1, 0, 0), a.WEST, block, c)


## Shown only against non-solid, non-identical neighbours. Solids draw their own face.
func _fluid_side(buf: BlockMesh.Buffers, snap: PackedInt32Array, face: Array, pos: Vector3i, dir: Vector3i, atlas: Vector2, block: int, corners: PackedFloat32Array) -> void:
	var n := _block_at(snap, pos.x + dir.x, pos.y + dir.y, pos.z + dir.z)
	if n >= 0 and n != block and solid_table[n] == 0:
		buf.add_face_corners(face, Vector3(pos), corners, atlas)


## Collision for a walkable fluid's surface: the drawn top, `sink` lower. Under that you stand on what's below.
func _add_sunk_top(pos: Vector3i, corners: PackedFloat32Array, sink: float) -> void:
	var v: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	var any := false
	for k in 4:
		var p: Vector3 = BlockMesh.VERTICES[BlockMesh.TOP[k]]
		var h := maxf(corners[int(p.x) + 2 * int(p.z)] - sink, 0.0)
		if h > 0.001: any = true
		v[k] = Vector3(p.x, h, p.z) + Vector3(pos)
	if not any: return
	_solid_fluid_collision.append_array(PackedVector3Array([v[0], v[1], v[2], v[0], v[2], v[3]]))


## Fluid level at a spot that may be just outside this chunk. -1 if unknown.
func _level_at(fluid_snap: PackedByteArray, x: int, y: int, z: int) -> int:
	if x < 0 or x >= SX or y < 0 or y >= SY or z < 0 or z >= SZ:
		if Engine.is_editor_hint(): return -1
		var d := Vector3i(
			-1 if x < 0 else (1 if x >= SX else 0),
			-1 if y < 0 else (1 if y >= SY else 0),
			-1 if z < 0 else (1 if z >= SZ else 0))
		var k := NEIGHBOR_DIRS.find(d)
		if k < 0: return -1 # diagonal chunk, not snapshotted
		var fs := _neighbor_fluid_snaps[k]
		if fs.is_empty(): return -1
		return fs[block_index(posmod(x, SX), posmod(y, SY), posmod(z, SZ))]
	return fluid_snap[block_index(x, y, z)]


func update_fluid() -> void:
	_mesh_lock.lock() # same lock as update(): they share the buffers/_neighbor_snaps
	_update_fluid_mesh()
	_mesh_lock.unlock()


@warning_ignore("integer_division")
func _update_fluid_mesh() -> void:
	if Global.gameIsQuitting: return
	_snapshot_neighbors()

	blocksMutex.lock()
	var snap := blocks.duplicate()
	var fluid_snap := fluid_levels.duplicate()
	blocksMutex.unlock()

	var old_fluid := fluid_instance
	_fluid_buf.clear()
	for idx in snap.size():
		var block := snap[idx]
		var def := block_defs[block]
		if def is FluidBlock and not def.walkable: # walkable ones are in the terrain mesh
			var pos := Vector3i(idx % SX, idx / LAYER, (idx / SX) % SZ)
			_create_fluid(snap, fluid_snap, pos, block, def)

	var new_fluid := _build_fluid_instance()

	if old_fluid: old_fluid.queue_free.call_deferred()
	if new_fluid: add_child.call_deferred(new_fluid)


## Copies each neighbour's blocks, or leaves an empty array if it can't be used right now.
func _snapshot_neighbors() -> void:
	_neighbor_snaps.clear()
	_neighbor_fluid_snaps.clear()
	var can_look := not Engine.is_editor_hint() and _world != null and _world.has_method("lookup_chunk")
	for d in NEIGHBOR_DIRS:
		var snap := PackedInt32Array()
		var fsnap := PackedByteArray()
		if can_look:
			var n: Chunk = _world.lookup_chunk(_chunk_position + d)
			if n != null and n != self and n.hasChunkGenerated:
				n.blocksMutex.lock()
				if n.generated_at == n._chunk_position:
					snap = n.blocks.duplicate()
					fsnap = n.fluid_levels.duplicate()
				n.blocksMutex.unlock()
		_neighbor_snaps.push_back(snap)
		_neighbor_fluid_snaps.push_back(fsnap)


## Height (0..1) of one top corner: the average of the cells touching it.
## Fluid above any of them means full. Solid cells are ignored, air counts as 0.
func _corner_height(snap: PackedInt32Array, fluid_snap: PackedByteArray, pos: Vector3i, cx: int, cz: int, block: int, cap: int) -> float:
	var sum := 0.0
	var count := 0
	for dx in 2:
		for dz in 2:
			var x := pos.x + cx - 1 + dx
			var z := pos.z + cz - 1 + dz
			var b := _block_at(snap, x, pos.y, z)
			if b == block:
				if _block_at(snap, x, pos.y + 1, z) == block: return 1.0
				var lv := _level_at(fluid_snap, x, pos.y, z)
				if lv < 0: continue
				sum += float(lv) / cap
				count += 1
			elif b >= 0 and solid_table[b] == 0:
				count += 1
	return sum / count if count > 0 else 0.0


## Called by World when the player gets near or leaves.
func set_collision_enabled(on: bool) -> void:
	collision_wanted = on
	if mesh_instance != null: _apply_collision(mesh_instance)


## Makes the mesh's collision match collision_wanted. Runs on the main thread, so it also
## covers a remesh finishing after the flag changed.
func _apply_collision(inst: MeshInstance3D) -> void:
	if not is_instance_valid(inst) or inst.is_queued_for_deletion(): return
	var has := inst.get_child_count() > 0 # the collision body is the mesh's only child
	if collision_wanted and not has:
		# Faces were gathered on the worker, so nothing is read back from the GPU here.
		var faces: PackedVector3Array = inst.get_meta(&"collision_faces", PackedVector3Array())
		if faces.is_empty():
			inst.create_trimesh_collision()
			return
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		var col := CollisionShape3D.new()
		col.shape = shape
		var body := StaticBody3D.new()
		body.add_child(col)
		inst.add_child(body)
	elif not collision_wanted and has:
		for c in inst.get_children(): c.queue_free()


## Block index at a spot that may be just outside this chunk. -1 if unknown.
func _block_at(snap: PackedInt32Array, x: int, y: int, z: int) -> int:
	if x < 0 or x >= SX or y < 0 or y >= SY or z < 0 or z >= SZ:
		if Engine.is_editor_hint(): return -1
		var d := Vector3i(
			-1 if x < 0 else (1 if x >= SX else 0),
			-1 if y < 0 else (1 if y >= SY else 0),
			-1 if z < 0 else (1 if z >= SZ else 0))
		var k := NEIGHBOR_DIRS.find(d)
		if k < 0: return -1 # diagonal chunk, not snapshotted
		var ns := _neighbor_snaps[k]
		if ns.is_empty(): return -1
		return ns[block_index(posmod(x, SX), posmod(y, SY), posmod(z, SZ))]
	return snap[block_index(x, y, z)]

#endregion
