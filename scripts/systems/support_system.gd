class_name SupportSystem extends Node
## Breaks blocks whose BlockSupport no longer finds a supporting block nearby.
## Nothing is checked during world generation: only after a block changes, and only
## the blocks whose support box could reach it. Breaking a block can cascade.

@export var frame_budget_usec := 2000 ## Time spent checking per frame. The rest waits for the next one.

var world: World

var _queue: Dictionary[Vector3i, bool] = {} # global block positions waiting for a check
var _air_idx := 0

# One check's locked chunks: chunk position -> Chunk (null = not loaded).
var _locked: Dictionary[Vector3i, Chunk] = {}
var _cache: Dictionary[Vector3i, Chunk] = {}

const UNLOADED := -2
const BUSY := -1


func _ready() -> void:
	_air_idx = BlockRegistry.get_idx_of(&"air")


## Call after the block at global `pos` changed from `old_idx`.
## Queues every block that might just have lost its support.
func block_changed(pos: Vector3i, old_idx: int) -> void:
	if old_idx < 0 or BlockRegistry.supporter_table[old_idx] == 0: return
	var scan := BlockRegistry.support_scan
	var lo := Vector3i(scan.position)
	var hi := Vector3i(scan.end)
	for x in range(lo.x, hi.x + 1):
		for y in range(lo.y, hi.y + 1):
			for z in range(lo.z, hi.z + 1):
				var o := Vector3i(x, y, z)
				if o != Vector3i.ZERO: _queue[pos + o] = true


## True if `block` would be supported at global `pos`. False if a chunk is busy, so callers stay safe.
func can_exist(block: Block, pos: Vector3i) -> bool:
	if block == null or block.support == null: return true
	var r := _find_support(block.support, pos)
	_unlock_all()
	return r != BUSY and r != 0


func _process(_delta: float) -> void:
	if _queue.is_empty(): return
	var start := Time.get_ticks_usec()
	var work: Array[Vector3i] = _queue.keys() # breaks queue more checks into _queue as we go
	_queue.clear()
	var n := 0
	while n < work.size() and Time.get_ticks_usec() - start < frame_budget_usec:
		if not _check(work[n]): _queue[work[n]] = true # busy chunk: next frame
		n += 1
	for k in range(n, work.size()): _queue[work[k]] = true


## Breaks the block at `pos` if it needs support and has none. False = a chunk was busy, try again.
func _check(pos: Vector3i) -> bool:
	var idx := _idx_at(pos)
	if idx == BUSY:
		_unlock_all()
		return false
	if idx == UNLOADED or BlockRegistry.support_table[idx] == 0:
		_unlock_all()
		return true
	var block := BlockRegistry.get_by_idx(idx)
	var found := _find_support(block.support, pos)
	if found == BUSY:
		_unlock_all()
		return false
	if found != 0: # supported, or next to unloaded chunks (never break what we can't see around)
		_unlock_all()
		return true
	_break(pos, idx, block)
	return true


## 1 = a supporter is in range, 0 = none, UNLOADED = none seen but part of the box isn't loaded, BUSY = retry.
## Leaves the chunks it touched locked: call _unlock_all() after.
func _find_support(s: BlockSupport, pos: Vector3i) -> int:
	var b := s.box()
	var lo := Vector3i(b.position)
	var hi := Vector3i(b.end)
	var unloaded := false
	for x in range(lo.x, hi.x + 1):
		for y in range(lo.y, hi.y + 1):
			for z in range(lo.z, hi.z + 1):
				var o := Vector3i(x, y, z)
				if o == Vector3i.ZERO: continue
				var idx := _idx_at(pos + o)
				if idx == BUSY: return BUSY
				if idx == UNLOADED: unloaded = true
				elif s.is_supporter(idx): return 1
	return UNLOADED if unloaded else 0


## Expects the chunk of `pos` to be locked by this check (it is, after _idx_at(pos)).
func _break(pos: Vector3i, idx: int, block: Block) -> void:
	var cp := world.chunks.chunk_of_block(pos)
	var chunk: Chunk = _locked.get(cp)
	var local := world.chunks.local_in_chunk(pos)
	var i := Chunk.block_index(local.x, local.y, local.z)
	block.on_block_destroyed(local, chunk.chunk_position, chunk)
	chunk.block_components.erase(local)
	chunk.blocks[i] = _air_idx
	world.fluids.apply_edit(chunk, i, idx, _air_idx, false)
	_unlock_all()

	world.fire.block_changed(chunk, i)
	chunk.request_remesh()
	world.chunks.remesh_border_neighbors(chunk, local)
	if block.support.drop_item:
		world.player_chunks.drop_block(block, Vector3(pos) + Vector3(0.5, 0.5, 0.5))
	block_changed(pos, idx) # whatever leaned on this block goes next


## Block index at global `pos`, locking its chunk until _unlock_all().
func _idx_at(pos: Vector3i) -> int:
	var cp := world.chunks.chunk_of_block(pos)
	var chunk: Chunk
	if _locked.has(cp):
		chunk = _locked[cp]
	else:
		if not _cache.has(cp): _cache[cp] = world.chunks.lookup_chunk(cp)
		chunk = _cache[cp]
		if chunk == null or not chunk.hasChunkGenerated or chunk.generated_at != chunk.chunk_position:
			return UNLOADED
		if not chunk.blocksMutex.try_lock(): return BUSY
		_locked[cp] = chunk
	var l := world.chunks.local_in_chunk(pos)
	return chunk.blocks[Chunk.block_index(l.x, l.y, l.z)]


func _unlock_all() -> void:
	for c: Chunk in _locked.values(): c.blocksMutex.unlock()
	_locked.clear()
	_cache.clear()
