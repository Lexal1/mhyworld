class_name World extends Node3D
## General world glue: wires the managers together, owns fire and spawned entities.
## The forwarding functions at the bottom keep older callers (FireSystem, FluidSystem,
## player components) working. Migrate them to `chunks.*` whenever convenient.

@export var player: CharacterBody3D
@export var chunks: ChunkManager
@export var fluids: FluidChunkManager
@export var player_chunks: PlayerChunkInteraction
@export var fire: FireSystem
@export var support: SupportSystem
@export var entities: Node3D ## Parent for every spawned entity.

var _spawned := {} ## Structure spawn keys already made, so regenerated chunks don't make them again.


func _ready() -> void:
	fire.world = self
	support.world = self

	fluids.setup(self, chunks)
	player_chunks.setup(self, chunks, fluids, fire)
	chunks.chunk_removed.connect(fire.forget_chunk)
	chunks.chunk_removed.connect(fluids.forget_chunk)
	chunks.chunk_ready.connect(_spawn_structure_entities)

	player_chunks.place_player_at_spawn() # before chunks start: it sets the player's Y
	chunks.start()


## `setup` runs on the entity before it enters the tree, so components can be configured first.
func spawn_entity(scene: PackedScene, pos: Vector3, setup := Callable()) -> Entity:
	var node := scene.instantiate()
	if not node is Entity:
		printerr("%s root isn't an Entity" % scene.resource_path)
		node.free()
		return null
	var e := node as Entity
	e.world = self
	e.position = pos
	if setup.is_valid(): setup.call(e)
	entities.add_child(e)
	return e


## Makes the entities a freshly generated chunk's structures asked for, each key only once per world.
func _spawn_structure_entities(chunk: Chunk) -> void:
	chunk.blocksMutex.lock()
	var list := chunk.spawns
	chunk.spawns = []
	chunk.blocksMutex.unlock()
	for s in list:
		if _spawned.has(s.key): continue
		_spawned[s.key] = true
		spawn_entity(s.scene, s.pos)


#region Forwarders
func get_chunk(pos: Vector3i) -> Chunk: return chunks.get_chunk(pos)
func lookup_chunk(pos: Vector3i) -> Chunk: return chunks.lookup_chunk(pos)
func get_block_at(pos: Vector3) -> Block: return chunks.get_block_at(pos)
func is_position_loaded(pos: Vector3) -> bool: return chunks.is_position_loaded(pos)
func is_in_fluid(pos: Vector3, swimmable_only := false) -> bool: return fluids.is_in_fluid(pos, swimmable_only)
func fluid_fill_at(pos: Vector3, swimmable_only := false) -> float: return fluids.fluid_fill_at(pos, swimmable_only)
func add_fluid(pos: Vector3i, fluid_idx: int, amount: int) -> int: return fluids.add_fluid(pos, fluid_idx, amount)
func remove_fluid(pos: Vector3i, fluid_idx: int, amount: int) -> int: return fluids.remove_fluid(pos, fluid_idx, amount)
func walk_slowdown_at(pos: Vector3) -> float: return fluids.walk_slowdown_at(pos)
func _chunk_of_block(b: Vector3i) -> Vector3i: return chunks.chunk_of_block(b)
func _local_in_chunk(b: Vector3i) -> Vector3i: return chunks.local_in_chunk(b)
func _remesh_border_neighbors(chunk: Chunk, local: Vector3i) -> void:
	chunks.remesh_border_neighbors(chunk, local)
func can_add_component(pos: Vector3, component: StringName) -> bool:
	return player_chunks.can_add_component(pos, component)
#endregion
