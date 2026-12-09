class_name PlayerChunkInteraction extends Node
## Everything where the player touches chunks: spawning, then placing and breaking blocks.

const DROPPED_ITEM_SCENE := preload("res://scenes/entities/dropped_item.tscn")

@export var player: Player
@export var block_shape: Shape3D ## Used to check a new block doesn't overlap the player.

var player_released := false

var _world: World
var _chunks: ChunkManager
var _fluids: FluidChunkManager
var _fire: FireSystem
var _air_idx: int
var _spawn_chunks: Array[Vector3i] = [] # must be ready before the player is released


func setup(world: World, chunks: ChunkManager, fluids: FluidChunkManager, fire: FireSystem) -> void:
	_world = world
	_chunks = chunks
	_fluids = fluids
	_fire = fire
	_air_idx = BlockRegistry.get_idx_of(&"air")
	chunks.chunk_ready.connect(_check_player_chunk)


#region Spawn

## Puts the player just above solid ground and records which chunks must exist first.
func place_player_at_spawn() -> void:
	var terrain := TerrainGenerator.for_seed(Global.world_seed)
	var gx := floori(player.position.x)
	var gz := floori(player.position.z)

	# Noise height ignores caves, so walk down to the first block that is really solid.
	var ground := maxi(terrain.surface_height(gx, gz), 0)
	while ground > 0 and not terrain.is_solid(gx, ground, gz):
		ground -= 1

	player.position.y = ground + 2
	_spawn_chunks.clear()
	for y in [ground, ground + 2]: # the block we stand on, and where our head is
		var cp := _chunks.chunk_of_block(Vector3i(gx, y, gz))
		if not _spawn_chunks.has(cp): _spawn_chunks.push_back(cp)


func _check_player_chunk(_chunk: Chunk) -> void:
	if player_released: return
	for cp in _spawn_chunks:
		var c := _chunks.get_chunk(cp)
		# visible = meshed, and generated_at check = not stale from being moved
		if c == null or not c.hasChunkGenerated or not c.visible \
				or c.generated_at != c.chunk_position:
			return
	player_released = true
	player.frozen = false

#endregion


#region Block editing

func will_collide_with_player(pos: Vector3) -> bool:
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = block_shape
	params.transform = Transform3D(Basis(), pos)
	for r in _world.get_world_3d().direct_space_state.intersect_shape(params):
		if r.collider == player: return true
	return false


## Placing air is breaking, so one function handles both.
func on_place_block(pos: Vector3, block_idx: int) -> void:
	var is_breaking := block_idx == _air_idx
	var block_pos := Vector3i(pos.floor())

	var chunk := _chunks.get_chunk(_chunks.chunk_of_block(block_pos))
	if chunk == null or not chunk.hasChunkGenerated: return
	if not is_breaking and will_collide_with_player(pos): return
	if not is_breaking and not _world.support.can_exist(BlockRegistry.get_by_idx(block_idx), block_pos): return
	if not chunk.blocksMutex.try_lock(): return

	var local := _chunks.local_in_chunk(block_pos)
	var i := Chunk.block_index(local.x, local.y, local.z)
	var old_idx: int = chunk.blocks[i]
	var old_block: Block = BlockRegistry.get_by_idx(old_idx)
	if old_block != null:
		old_block.on_block_destroyed(local, chunk.chunk_position, chunk)
	chunk.blocks[i] = block_idx
	# Before the unlock. Breaking a fluid means it was dug out (snow + shovel): it's gone, not pushed aside.
	_fluids.apply_edit(chunk, i, old_idx, block_idx, not is_breaking)
	chunk.blocksMutex.unlock()

	_fire.block_changed(chunk, i)
	_world.support.block_changed(block_pos, old_idx)
	chunk.request_remesh()
	_chunks.remesh_border_neighbors(chunk, local)
	if is_breaking:
		drop_block(old_block, pos)
		player.play_break_sfx()
	else:
		player.inventory.remove(BlockRegistry.get_by_idx(block_idx).id)
		player.play_place_sfx()


func on_break_block(pos: Vector3) -> void:
	on_place_block(pos, _air_idx)


## `block_center` is already the middle of the broken block.
func drop_block(block: Block, block_center: Vector3) -> void:
	if block == null or block.id == &"air" or block is FluidBlock: return
	_world.spawn_entity(DROPPED_ITEM_SCENE, block_center, func(e: Entity):
		var item := e.get_component(ItemComponent) as ItemComponent
		item.item_id = block.id
		e.velocity = Vector3(randf_range(-1.0, 1.0), 3.0, randf_range(-1.0, 1.0)))

#endregion

#region Addition

## One unit of `component` into the block at `pos`. Uses one from the inventory.
func on_add_component(pos: Vector3, component: StringName) -> void:
	var block_pos := Vector3i(pos.floor())
	var chunk := _chunks.get_chunk(_chunks.chunk_of_block(block_pos))
	if chunk == null or not chunk.hasChunkGenerated: return
	if not chunk.blocksMutex.try_lock(): return

	var local := _chunks.local_in_chunk(block_pos)
	var i := Chunk.block_index(local.x, local.y, local.z)
	var old_idx: int = chunk.blocks[i]
	var block: Block = BlockRegistry.get_by_idx(old_idx)
	var amounts: Dictionary = chunk.block_components.get(local, {})
	var before: int = amounts.get(component, 0)
	if before >= block.addition_cap(component) \
			or not player.inventory.remove(component, 1, InvFile.Kind.COMPONENT):
		chunk.blocksMutex.unlock()
		return
	amounts[component] = before + 1
	chunk.block_components[local] = amounts

	# Thresholds crossed by this exact unit.
	var crossed: Array[AdditionThreshold] = []
	for t in block.rules:
		if t.component == component and before < t.amount and before + 1 >= t.amount:
			crossed.push_back(t)

	var new_idx := old_idx
	for t in crossed:
		var target := BlockRegistry.get_idx_of(t.becomes) if t.becomes != &"" else -1
		if target >= 0:
			new_idx = target
			break

	if new_idx == old_idx:
		for t in crossed: block.on_threshold_reached(t, local, chunk)
	else: # the block becomes something else, and the components are used up
		block.on_block_destroyed(local, chunk.chunk_position, chunk)
		chunk.blocks[i] = new_idx
		chunk.block_components.erase(local)
		_fluids.apply_edit(chunk, i, old_idx, new_idx)
	chunk.blocksMutex.unlock()

	if new_idx != old_idx:
		_fire.block_changed(chunk, i)
		_world.support.block_changed(block_pos, old_idx)
		chunk.request_remesh()
		_chunks.remesh_border_neighbors(chunk, local)

	var center := Vector3(block_pos) + Vector3(0.5, 0.5, 0.5)
	for t in crossed:
		for a in t.actions: a.run(_world, center, player)


## True if the block at `pos` would still take a unit of `component`.
func can_add_component(pos: Vector3, component: StringName) -> bool:
	var block_pos := Vector3i(pos.floor())
	var chunk := _chunks.get_chunk(_chunks.chunk_of_block(block_pos))
	if chunk == null or not chunk.hasChunkGenerated or not chunk.blocksMutex.try_lock(): return false
	var local := _chunks.local_in_chunk(block_pos)
	var block: Block = BlockRegistry.get_by_idx(chunk.blocks[Chunk.block_index(local.x, local.y, local.z)])
	var have: int = chunk.block_components.get(local, {}).get(component, 0)
	chunk.blocksMutex.unlock()
	return have < block.addition_cap(component)

#endregion
