class_name World extends Node3D
## General world glue: wires the managers together, owns fire and spawned entities.
## The forwarding functions at the bottom keep older callers (FireSystem, FluidSystem,
## player components) working. Migrate them to `chunks.*` whenever convenient.

@export var player: CharacterBody3D
@export var chunks: ChunkManager
@export var fluids: FluidChunkManager
@export var player_chunks: PlayerChunkInteraction
@export var fire: FireSystem

var _entities: Node3D # parent for every spawned entity


func _ready() -> void:
	fire.world = self
	_entities = Node3D.new()
	_entities.name = "Entities"
	add_child(_entities)

	fluids.setup(self, chunks)
	player_chunks.setup(self, chunks, fluids, fire)
	chunks.chunk_removed.connect(fire.forget_chunk)
	chunks.chunk_removed.connect(fluids.forget_chunk)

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
	_entities.add_child(e)
	return e


#region Forwarders
func get_chunk(pos: Vector3i) -> Chunk: return chunks.get_chunk(pos)
func lookup_chunk(pos: Vector3i) -> Chunk: return chunks.lookup_chunk(pos)
func get_block_at(pos: Vector3) -> Block: return chunks.get_block_at(pos)
func is_position_loaded(pos: Vector3) -> bool: return chunks.is_position_loaded(pos)
func is_in_fluid(pos: Vector3) -> bool: return fluids.is_in_fluid(pos)
func fluid_fill_at(pos: Vector3) -> float: return fluids.fluid_fill_at(pos)
func _chunk_of_block(b: Vector3i) -> Vector3i: return chunks.chunk_of_block(b)
func _local_in_chunk(b: Vector3i) -> Vector3i: return chunks.local_in_chunk(b)
func _remesh_border_neighbors(chunk: Chunk, local: Vector3i) -> void:
	chunks.remesh_border_neighbors(chunk, local)
func can_add_component(pos: Vector3, component: StringName) -> bool:
	return player_chunks.can_add_component(pos, component)
#endregion
