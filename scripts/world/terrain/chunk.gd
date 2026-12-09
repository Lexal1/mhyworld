@tool
class_name Chunk extends StaticBody3D
## A chunk's block data and its scene nodes. The work is split between helpers:
## ChunkGeneration (terrain), ChunkMesher (terrain mesh, remeshing) and ChunkFluids (fluid mesh).

signal on_chunk_ready

const SX := Global.CHUNK_SIZE.x
const SY := Global.CHUNK_SIZE.y
const SZ := Global.CHUNK_SIZE.z
const LAYER := SX * SZ ## Index distance between a block and the one above it.
const NEIGHBOR_DIRS: Array[Vector3i] = [
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
	Vector3i(0, 1, 0), Vector3i(0, -1, 0),
	Vector3i(0, 0, 1), Vector3i(0, 0, -1)]

@export var shaderMaterial: ShaderMaterial
@export var auto_generate := true ## World turns this off and schedules generation itself.

# blocks[block_index(x, y, z)] = block index. Guarded by blocksMutex.
var blocks := PackedInt32Array()
var blocksMutex := Mutex.new()
var hasChunkGenerated := false
var collision_wanted := false ## Set by World: true only near the player.
var generated_at := Vector3i.ZERO # chunk position the current `blocks` were generated for
var _world: Node

var terrain: TerrainGenerator
var generator: ChunkGeneration
var mesher: ChunkMesher
var fluids: ChunkFluids

var mesh_instance: MeshInstance3D = null
var block_tags: Dictionary[Vector3, Variant] = {} # LightBlock stores its light here
var block_components := {} ## local block pos (Vector3i) -> {component id -> units}. Guarded by blocksMutex.
var generation := 0 ## Bumped each time new terrain is generated into this chunk.
var spawns: Array[Dictionary] = [] ## Entities the last generation's features asked for. Guarded by blocksMutex.

var fluid_levels := PackedByteArray() ## Parallel to `blocks`. Guarded by blocksMutex.
var fluid_instance: MeshInstance3D = null ## Fluid surface. No collision on purpose (walkable fluids are in mesh_instance).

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


func _init() -> void:
	generator = ChunkGeneration.new(self)
	mesher = ChunkMesher.new(self)
	fluids = ChunkFluids.new(self)


func _ready() -> void:
	_world = get_parent()
	terrain = TerrainGenerator.for_seed(128 if Engine.is_editor_hint() else Global.world_seed)
	mesher.setup(shaderMaterial)
	fluids.setup()

	if Engine.is_editor_hint():
		# Noise seed is fixed in the editor, so this lands on the surface.
		chunk_position.y = generator.height_at(0, 0) / Global.CHUNK_SIZE.y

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
	# Kept in locals: the chunk can be freed (unloaded) while this runs, and the helpers check for that.
	var gen := generator
	var m := mesher
	destroy_blocks() # the old terrain goes away, so its blocks get their destroy hooks
	gen.generate()
	m.update()


## Rebuilds the terrain and fluid meshes on the calling thread.
func update() -> void:
	mesher.update()


## Remeshes on a worker thread. fluid_only = true skips the terrain mesh and its collision.
func request_remesh(fluid_only := false) -> void:
	mesher.request_remesh(fluid_only)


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


## Called by World when the player gets near or leaves.
func set_collision_enabled(on: bool) -> void:
	collision_wanted = on
	if mesh_instance != null: apply_collision(mesh_instance)


## Makes the mesh's collision match collision_wanted. Runs on the main thread, so it also
## covers a remesh finishing after the flag changed.
func apply_collision(inst: MeshInstance3D) -> void:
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
