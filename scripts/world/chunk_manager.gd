class_name ChunkManager extends Node
## Owns every Chunk: creates them, streams them around the player, and answers lookups.

signal chunk_ready(chunk: Chunk)
signal chunk_removed(chunk: Chunk) ## Fired before a chunk is freed, so others can drop references.

const CHUNK_SCENE := preload("res://scenes/chunk.tscn")
const SAVE_DIR := "user://world/test/chunk"
const MAX_IN_FLIGHT := 4 ## Generation tasks running at once. Try around your CPU core count.

@export var render_distance := 5
@export var vertical_render_distance := 5
@export var player: CharacterBody3D

var _busy := false ## True while _resize runs. Nothing else may touch chunks.
var _pending: Array[Chunk] = []
var _generating: Array[Chunk] = []
var _chunk_map := {} # wrapped chunk position -> Chunk
var _map_mutex := Mutex.new()
var _save_mutex := Mutex.new()
var _resizing := false
var _wanted := Vector2i.ZERO


## World calls this once the player is placed.
func start() -> void:
	render_distance = Global.graphics.render_distance
	vertical_render_distance = Global.graphics.vertical_render_distance
	Global.graphics_changed.connect(_on_graphics_changed)
	var pc := _player_chunk()
	for x in render_distance:
		for y in vertical_render_distance:
			for z in render_distance:
				_add_chunk(Vector3i(
					_wrap_axis(x, pc.x, render_distance),
					_wrap_axis(y, pc.y, vertical_render_distance),
					_wrap_axis(z, pc.z, render_distance)))


func _process(_delta: float) -> void:
	chunk_processing.call_deferred()


func _unhandled_input(_event: InputEvent) -> void:
	if Input.is_action_just_pressed("debug4"):
		_print_chunk_sizes()


#region Lookup

func _chunks() -> Array[Chunk]:
	var result: Array[Chunk] = []
	for c in get_children():
		if c is Chunk and not c.is_queued_for_deletion(): result.push_back(c)
	return result


func get_chunk(pos: Vector3i) -> Chunk:
	return lookup_chunk(pos)


## Thread-safe. Chunks call this from worker threads while meshing.
func lookup_chunk(pos: Vector3i) -> Chunk:
	var key := Global.wrap_chunk(pos)
	_map_mutex.lock()
	var c: Chunk = _chunk_map.get(key)
	_map_mutex.unlock()
	return c


func _register_chunk(c: Chunk, old_pos: Vector3i, new_pos: Vector3i) -> void:
	_map_mutex.lock()
	var old_key := Global.wrap_chunk(old_pos)
	if _chunk_map.get(old_key) == c: # another chunk may already own this slot
		_chunk_map.erase(old_key)
	_chunk_map[Global.wrap_chunk(new_pos)] = c
	_map_mutex.unlock()


func _player_chunk() -> Vector3i:
	return Vector3i((player.position / Vector3(Global.CHUNK_SIZE)).floor())


## Which chunk a global block coordinate lives in.
func chunk_of_block(b: Vector3i) -> Vector3i:
	var cs := Global.CHUNK_SIZE
	return Vector3i(floori(float(b.x) / cs.x), floori(float(b.y) / cs.y), floori(float(b.z) / cs.z))


## A global block coordinate, relative to its own chunk's corner.
func local_in_chunk(b: Vector3i) -> Vector3i:
	var cs := Global.CHUNK_SIZE
	return Vector3i(posmod(b.x, cs.x), posmod(b.y, cs.y), posmod(b.z, cs.z))


## Null if the chunk isn't ready or a worker holds it this frame.
func get_block_at(pos: Vector3) -> Block:
	var b := Vector3i(pos.floor())
	var chunk := get_chunk(chunk_of_block(b))
	if chunk == null or not chunk.hasChunkGenerated: return null
	if not chunk.blocksMutex.try_lock(): return null
	var l := local_in_chunk(b)
	var idx := chunk.blocks[Chunk.block_index(l.x, l.y, l.z)]
	chunk.blocksMutex.unlock()
	return BlockRegistry.get_by_idx(idx)


## True once the chunk at `pos` is meshed, i.e. has collision.
func is_position_loaded(pos: Vector3) -> bool:
	var c := get_chunk(chunk_of_block(Vector3i(pos.floor())))
	return c != null and c.hasChunkGenerated and c.visible \
		and c.generated_at == c.chunk_position and c.collision_wanted


## A block on a chunk's edge changes the faces of the chunk next to it.
## Corner blocks touch up to 3 neighbours, so this checks each axis.
func remesh_border_neighbors(chunk: Chunk, local: Vector3i) -> void:
	var cs := Global.CHUNK_SIZE
	for axis in 3:
		var dir := Vector3i.ZERO
		if local[axis] == 0: dir[axis] = -1
		elif local[axis] == cs[axis] - 1: dir[axis] = 1
		else: continue
		var n := get_chunk(chunk.chunk_position + dir)
		if n != null and n.hasChunkGenerated:
			n.request_remesh()

#endregion


#region Streaming

func _add_chunk(cp: Vector3i) -> void:
	var chunk: Chunk = CHUNK_SCENE.instantiate()
	chunk.auto_generate = false # we schedule it ourselves
	chunk.chunk_position = cp
	_register_chunk(chunk, cp, cp)
	chunk.on_chunk_ready.connect(save_chunk_to_file)
	chunk.on_chunk_ready.connect(chunk_ready.emit)
	add_child(chunk)
	_pending.push_back(chunk)


## Chunks form a grid that wraps around the player on all 3 axes.
func chunk_processing() -> void:
	if _busy: return
	var player_chunk := _player_chunk()

	for c in _chunks():
		var cp := c.chunk_position
		var new_pos := Vector3i(
			_wrap_axis(cp.x, player_chunk.x, render_distance),
			_wrap_axis(cp.y, player_chunk.y, vertical_render_distance),
			_wrap_axis(cp.z, player_chunk.z, render_distance))
		if new_pos != cp:
			_register_chunk(c, cp, new_pos)
			c.chunk_position = new_pos
			if not _pending.has(c): _pending.push_back(c)
	for c in _chunks():
		var d := (c.chunk_position - player_chunk).abs()
		var near := d.x <= 1 and d.y <= 1 and d.z <= 1 # the player's chunk + all 26 neighbours
		if near != c.collision_wanted: c.set_collision_enabled(near)
	_dispatch_pending(player_chunk)
	Global.Tasks.wait_for_tasks()


## Lower = load sooner. Vertical distance counts extra so chunks directly
## under the player don't beat the surface chunks beside them.
func _priority(c: Chunk, pc: Vector3i) -> int:
	var d := c.chunk_position - pc
	return d.x * d.x + d.z * d.z + d.y * d.y * 4


func _dispatch_pending(pc: Vector3i) -> void:
	var still: Array[Chunk] = []
	for c in _generating:
		if not c.hasChunkGenerated: still.append(c)
	_generating = still

	if _pending.is_empty(): return
	_pending.sort_custom(func(a: Chunk, b: Chunk): return _priority(a, pc) < _priority(b, pc))

	var i := 0
	while i < _pending.size() and _generating.size() < MAX_IN_FLIGHT:
		var c := _pending[i]
		if _generating.has(c): # moved again mid-generation: wait for it to finish
			i += 1
			continue
		_pending.remove_at(i)
		c.hasChunkGenerated = false
		_generating.push_back(c)
		Global.Tasks.add_task(c.generate_and_update())


## Moves a chunk coordinate to its slot inside a grid of `count` chunks centred on the player.
@warning_ignore("integer_division")
func _wrap_axis(chunk_coord: int, player_coord: int, count: int) -> int:
	var half := count / 2
	return posmod(chunk_coord - player_coord + half, count) + player_coord - half

#endregion


#region Saving and debug

## Runs after every remesh, so the disk write happens on a worker to keep the frame smooth.
func save_chunk_to_file(chunk: Chunk) -> void:
	var cp := Global.wrap_chunk(chunk.chunk_position)
	var path := "%s/c.%d.%d.%d.chunk" % [SAVE_DIR, cp.x, cp.y, cp.z]
	# Copy now, so the worker never touches a chunk that gets moved or freed meanwhile.
	chunk.blocksMutex.lock()
	var blocks := chunk.blocks.duplicate()
	chunk.blocksMutex.unlock()
	Global.Tasks.add_task(WorkerThreadPool.add_task(_write_chunk_file.bind(blocks, path)))


func _write_chunk_file(blocks: PackedInt32Array, path: String) -> void:
	_save_mutex.lock() # two saves of the same chunk must not write the file at once
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		printerr("Couldn't save chunk to %s (error %d)" % [path, FileAccess.get_open_error()])
	else:
		WorldFile.new().write_blocks(blocks, file)
	_save_mutex.unlock()


func _print_chunk_sizes() -> void:
	var total := 0
	for c in _chunks():
		var byte_count := var_to_bytes(c.blocks).size()
		print("%d bytes" % byte_count)
		total += byte_count
	print("total of %d bytes" % total)

#endregion


#region RenderDistance

func _on_graphics_changed(p: GraphicsPreset) -> void:
	_wanted = Vector2i(p.render_distance, p.vertical_render_distance)
	if _resizing: return # the running loop will pick up the newest value
	_resizing = true
	while Vector2i(render_distance, vertical_render_distance) != _wanted:
		await _resize(_wanted)
	_resizing = false


func _resize(size: Vector2i) -> void:
	# Stop chunk processing, then let worker threads finish.
	# Freeing a chunk that a worker is still generating or meshing would crash.
	_busy = true
	process_mode = Node.PROCESS_MODE_DISABLED
	Global.Tasks.force_wait_for_tasks()
	await get_tree().process_frame # lets the workers' deferred calls run
	Global.Tasks.force_wait_for_tasks()

	render_distance = size.x
	vertical_render_distance = size.y
	var pc := _player_chunk()

	var kept := {}
	for c in _chunks():
		var cp := c.chunk_position
		if _in_window(cp.x, pc.x, render_distance) and _in_window(cp.y, pc.y, vertical_render_distance) \
				and _in_window(cp.z, pc.z, render_distance):
			kept[cp] = true
		else:
			_remove_chunk(c)

	for x in render_distance:
		for y in vertical_render_distance:
			for z in render_distance:
				var cp := Vector3i(
					_wrap_axis(x, pc.x, render_distance),
					_wrap_axis(y, pc.y, vertical_render_distance),
					_wrap_axis(z, pc.z, render_distance))
				if not kept.has(cp): _add_chunk(cp)

	process_mode = Node.PROCESS_MODE_INHERIT
	_busy = false


@warning_ignore("integer_division")
func _in_window(coord: int, player_coord: int, count: int) -> bool:
	var lo := player_coord - count / 2
	return coord >= lo and coord < lo + count


func _remove_chunk(c: Chunk) -> void:
	_pending.erase(c)
	_generating.erase(c)
	chunk_removed.emit(c)
	_map_mutex.lock()
	var key := Global.wrap_chunk(c.chunk_position)
	if _chunk_map.get(key) == c: _chunk_map.erase(key)
	_map_mutex.unlock()
	remove_child(c) # gone from _chunks() right now, not at end of frame
	c.destroy_blocks()
	c.queue_free()

#endregion
