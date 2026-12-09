class_name ChunkFluids extends RefCounted
## Fluid meshing for one Chunk. Non-walkable fluids get their own MeshInstance3D (no collision);
## walkable fluids (snow) go into solid_fluid_buf, which ChunkMesher adds to the terrain mesh.

const SX := Chunk.SX
const SY := Chunk.SY
const SZ := Chunk.SZ
const LAYER := Chunk.LAYER
const FLUID_MATERIAL := preload("res://assets/resources/water_material.tres")

var chunk: Chunk
var mesher: ChunkMesher ## For the neighbour snapshots and the mesh lock.

var solid_table: PackedByteArray
var block_defs: Array[Block] = []
var surface_class := PackedByteArray()

var fluid_buf := BlockMesh.Buffers.new()
## Walkable fluids are drawn as part of the terrain mesh, in their own surface,
## and their collision is their surface lowered by FluidBlock.sink_depth.
var solid_fluid_buf := BlockMesh.Buffers.new()
var solid_fluid_class := 0 ## BlockSurfaces.OPAQUE. Most transparent class among the walkable fluids in solid_fluid_buf.
var solid_fluid_collision := PackedVector3Array()


func _init(owner_chunk: Chunk) -> void:
	chunk = owner_chunk


## Call after ChunkMesher.setup(): the tables are shared with it.
func setup() -> void:
	mesher = chunk.mesher
	solid_table = mesher.solid_table
	block_defs = mesher.block_defs
	surface_class = mesher.surface_class


func clear() -> void:
	fluid_buf.clear()
	clear_solid()


func clear_solid() -> void:
	solid_fluid_buf.clear()
	solid_fluid_class = 0
	solid_fluid_collision = PackedVector3Array()


## Turns fluid_buf into the chunk's new fluid_instance (null if empty) and clears the buffer.
func build_instance() -> MeshInstance3D:
	var fluid_mesh := fluid_buf.to_mesh(FLUID_MATERIAL)
	fluid_buf.clear()
	var inst: MeshInstance3D = null
	if fluid_mesh:
		inst = MeshInstance3D.new()
		inst.mesh = fluid_mesh
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	chunk.fluid_instance = inst
	return inst


## Rebuilds only the non-walkable fluid mesh.
func update() -> void:
	mesher.mesh_lock.lock() # same lock as ChunkMesher.update(): they share the neighbour snapshots
	_update_mesh()
	mesher.mesh_lock.unlock()


@warning_ignore("integer_division")
func _update_mesh() -> void:
	if Global.gameIsQuitting or not is_instance_valid(chunk): return
	mesher.snapshot_neighbors()

	chunk.blocksMutex.lock()
	var snap := chunk.blocks.duplicate()
	var fluid_snap := chunk.fluid_levels.duplicate()
	chunk.blocksMutex.unlock()

	var old_fluid := chunk.fluid_instance
	fluid_buf.clear()
	for idx in snap.size():
		var block := snap[idx]
		var def := block_defs[block]
		if def is FluidBlock and not def.walkable: # walkable ones are in the terrain mesh
			var pos := Vector3i(idx % SX, idx / LAYER, (idx / SX) % SZ)
			create_fluid(snap, fluid_snap, pos, block, def)

	if not is_instance_valid(chunk): return # freed while meshing
	var new_fluid := build_instance()

	if old_fluid: old_fluid.queue_free.call_deferred()
	if new_fluid: chunk.add_child.call_deferred(new_fluid)


func create_fluid(snap: PackedInt32Array, fluid_snap: PackedByteArray, pos: Vector3i, block: int, fluid: FluidBlock) -> void:
	if fluid_snap.is_empty() or fluid_snap[Chunk.block_index(pos.x, pos.y, pos.z)] <= 0: return
	var c := PackedFloat32Array()
	c.resize(4)
	var full := true
	for cz in 2:
		for cx in 2:
			var h := _corner_height(snap, fluid_snap, pos, cx, cz, block, fluid.capacity)
			c[cx + 2 * cz] = h
			if h < 1.0: full = false

	var above := mesher.block_at(snap, pos.x, pos.y + 1, pos.z)
	var a := fluid.atlas_position
	var buf := solid_fluid_buf if fluid.walkable else fluid_buf
	if fluid.walkable: solid_fluid_class = maxi(solid_fluid_class, surface_class[block])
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
	var n := mesher.block_at(snap, pos.x + dir.x, pos.y + dir.y, pos.z + dir.z)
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
	solid_fluid_collision.append_array(PackedVector3Array([v[0], v[1], v[2], v[0], v[2], v[3]]))


## Fluid level at a spot that may be just outside this chunk. -1 if unknown.
func _level_at(fluid_snap: PackedByteArray, x: int, y: int, z: int) -> int:
	if x < 0 or x >= SX or y < 0 or y >= SY or z < 0 or z >= SZ:
		if Engine.is_editor_hint(): return -1
		var d := Vector3i(
			-1 if x < 0 else (1 if x >= SX else 0),
			-1 if y < 0 else (1 if y >= SY else 0),
			-1 if z < 0 else (1 if z >= SZ else 0))
		var k := Chunk.NEIGHBOR_DIRS.find(d)
		if k < 0: return -1 # diagonal chunk, not snapshotted
		var fs := mesher.neighbor_fluid_snaps[k]
		if fs.is_empty(): return -1
		return fs[Chunk.block_index(posmod(x, SX), posmod(y, SY), posmod(z, SZ))]
	return fluid_snap[Chunk.block_index(x, y, z)]


## Height (0..1) of one top corner: the average of the cells touching it.
## Fluid above any of them means full. Solid cells are ignored, air counts as 0.
func _corner_height(snap: PackedInt32Array, fluid_snap: PackedByteArray, pos: Vector3i, cx: int, cz: int, block: int, cap: int) -> float:
	var sum := 0.0
	var count := 0
	for dx in 2:
		for dz in 2:
			var x := pos.x + cx - 1 + dx
			var z := pos.z + cz - 1 + dz
			var b := mesher.block_at(snap, x, pos.y, z)
			if b == block:
				if mesher.block_at(snap, x, pos.y + 1, z) == block: return 1.0
				var lv := _level_at(fluid_snap, x, pos.y, z)
				if lv < 0: continue
				sum += float(lv) / cap
				count += 1
			elif b >= 0 and solid_table[b] == 0:
				count += 1
	return sum / count if count > 0 else 0.0
