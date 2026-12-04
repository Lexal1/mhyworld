class_name FluidSystem extends Node
## Runs every fluid. Levels live in Chunk.fluid_levels (guarded by blocksMutex).
## Only cells that just changed are simulated; the rest sleep until a neighbour wakes them.

const TICK := 0.2
const MAX_CELLS_PER_TICK := 2048
const SEARCH_LIMIT := 512 ## Cells checked when looking for room for displaced fluid.
const HORIZONTAL: Array[Vector3i] = [
	Vector3i(1, 0, 0), Vector3i(0, 0, 1), Vector3i(-1, 0, 0), Vector3i(0, 0, -1)]
const NEIGHBORS: Array[Vector3i] = [
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0),
	Vector3i(0, -1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const SEARCH_DIRS: Array[Vector3i] = [ ## Up first: displaced fluid prefers to rise.
	Vector3i(0, 1, 0), Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
	Vector3i(0, 0, 1), Vector3i(0, 0, -1), Vector3i(0, -1, 0)]

var world: Node # world.gd

var _active := {}  # Chunk -> {cell index: true}
var _gen := {}     # Chunk -> generation the active cells belong to
var _dirty := {}   # Chunks to remesh after this tick
var _pending: Array[Dictionary] = [] # displaced fluid still looking for room
var _acc := 0.0
var _tick_count := 0
var air_idx := 0


func _ready() -> void:
	air_idx = BlockRegistry.get_idx_of(&"air")


func _process(delta: float) -> void:
	if _active.is_empty() and _pending.is_empty():
		_acc = 0.0
		return
	_acc += delta
	if _acc < TICK: return
	_acc = 0.0
	_tick()


#region Public

## World calls this inside the chunk lock after changing block `i`.
## Fluid that the edit pushes out is queued, never deleted.
func apply_edit(chunk: Chunk, i: int, old_idx: int, new_idx: int) -> void:
	var old_fluid := BlockRegistry.get_by_idx(old_idx) as FluidBlock
	var new_fluid := BlockRegistry.get_by_idx(new_idx) as FluidBlock
	var carry := 0
	if old_fluid != null: carry = chunk.fluid_levels[i]
	var level := 0
	if new_fluid != null:
		level = new_fluid.capacity
		if old_idx == new_idx: # water onto water: add up, overflow is displaced
			level += carry
			carry = 0
			if level > new_fluid.capacity:
				carry = level - new_fluid.capacity
				level = new_fluid.capacity
	chunk.fluid_levels[i] = level
	if carry > 0:
		var local := _local_of(i)
		_pending.push_back({
			"pos": chunk.chunk_position * Global.CHUNK_SIZE + local,
			"fluid": old_idx, "amount": carry})
	_touch(chunk, i, false)

#endregion


#region Simulation

func _tick() -> void:
	_tick_count += 1
	_resolve_pending()
	var budget := MAX_CELLS_PER_TICK
	for chunk: Chunk in _active.keys():
		if not is_instance_valid(chunk) or _gen.get(chunk) != chunk.generation:
			_active.erase(chunk) # terrain was regenerated, these cells mean nothing now
			_gen.erase(chunk)
			continue
		var cells: Dictionary = _active[chunk]
		var todo := cells.keys()
		cells.clear() # cells woken during this pass wait for the next tick
		for i: int in todo:
			if budget <= 0:
				cells[i] = true
				continue
			budget -= 1
			if _flow(chunk, i): cells[i] = true
		if cells.is_empty():
			_active.erase(chunk)
			_gen.erase(chunk)
	for c: Chunk in _dirty.keys():
		if is_instance_valid(c) and c.hasChunkGenerated: c.request_remesh(true)
	_dirty.clear()


## Moves fluid out of one cell. Returns true if the cell should stay awake.
@warning_ignore("integer_division")
func _flow(chunk: Chunk, i: int) -> bool:
	var cur := _peek(chunk, i)
	if cur.x < 0: return true # busy, try again
	var fluid := BlockRegistry.get_by_idx(cur.x) as FluidBlock
	if fluid == null: return false
	var level := cur.y
	if level <= 0:
		_clear_empty(chunk, i, cur.x)
		return false
	if _tick_count % fluid.ticks_per_flow != 0: return true

	var local := _local_of(i)
	var budget := mini(level, fluid.flow_rate)
	var retry := false
	var moved := false

	# 1. Down.
	var dc := _chunk_next(chunk, local, Vector3i.DOWN)
	if dc != null:
		var di := _index_next(local, Vector3i.DOWN)
		var room := _room(dc, di, cur.x, fluid.capacity)
		if room < 0:
			retry = true
		elif room > 0:
			var n := mini(budget, room)
			if _transfer(chunk, i, dc, di, cur.x, n):
				budget -= n
				level -= n
				moved = true
			else:
				retry = true
	if level <= 0: return false
	if budget <= 0: return true

	# 2. Sideways, into neighbours at least 2 levels lower.
	var targets: Array = [] # [chunk, index, their level]
	for k in 4:
		var dir := HORIZONTAL[(k + _tick_count) % 4] # rotate, so no direction is favoured
		var nc := _chunk_next(chunk, local, dir)
		if nc == null: continue
		var ni := _index_next(local, dir)
		var room := _room(nc, ni, cur.x, fluid.capacity)
		if room < 0:
			retry = true
			continue
		var nl := fluid.capacity - room
		if room > 0 and level - nl >= 2: targets.push_back([nc, ni, nl])

	var start := level
	for t in targets:
		if budget <= 0 or level <= 0: break
		var n := maxi((start - t[2]) / (targets.size() + 1), 1)
		n = mini(n, mini(budget, level))
		if _transfer(chunk, i, t[0], t[1], cur.x, n):
			budget -= n
			level -= n
			moved = true
		else:
			retry = true
	return moved or retry


## Tries to place displaced fluid. Keeps what it can't place, so nothing is lost.
func _resolve_pending() -> void:
	var still: Array[Dictionary] = []
	for e in _pending:
		if not _deposit(e): still.push_back(e)
	_pending = still


func _deposit(e: Dictionary) -> bool:
	var fluid_idx: int = e["fluid"]
	var fluid := BlockRegistry.get_by_idx(fluid_idx) as FluidBlock
	var start: Vector3i = e["pos"]
	var seen := {start: true}
	var queue: Array[Vector3i] = []
	for d in SEARCH_DIRS:
		queue.push_back(start + d)
		seen[start + d] = true
	var head := 0
	while head < queue.size() and head < SEARCH_LIMIT and e["amount"] > 0:
		var p := queue[head]
		head += 1
		var chunk: Chunk = world.lookup_chunk(world._chunk_of_block(p))
		if chunk == null: continue
		var local: Vector3i = world._local_in_chunk(p)
		var i := Chunk.block_index(local.x, local.y, local.z)
		var cell := _peek(chunk, i)
		if cell.x < 0: continue
		if cell.x == air_idx or cell.x == fluid_idx:
			e["amount"] -= _add(chunk, i, fluid_idx, e["amount"])
		if cell.x == fluid_idx: # full of the same fluid: look through it
			for d in SEARCH_DIRS:
				if not seen.has(p + d):
					seen[p + d] = true
					queue.push_back(p + d)
	return e["amount"] <= 0

#endregion


#region Cells

## Vector2i(block index, level). x = -1 if the chunk isn't ready or a worker holds it.
func _peek(chunk: Chunk, i: int) -> Vector2i:
	if not chunk.hasChunkGenerated or not chunk.blocksMutex.try_lock(): return Vector2i(-1, 0)
	var r := Vector2i(chunk.blocks[i], chunk.fluid_levels[i])
	chunk.blocksMutex.unlock()
	return r


## How much more of this fluid the cell takes. 0 = blocked, -1 = not ready (retry later).
func _room(c: Chunk, i: int, fluid_idx: int, cap: int) -> int:
	var cell := _peek(c, i)
	if cell.x < 0: return -1
	if cell.x == air_idx: return cap
	if cell.x == fluid_idx: return maxi(cap - cell.y, 0)
	return 0


## Moves up to `amount` units from a to b. Re-checks everything inside the locks.
func _transfer(a: Chunk, ai: int, b: Chunk, bi: int, fluid_idx: int, amount: int) -> bool:
	var fluid := BlockRegistry.get_by_idx(fluid_idx) as FluidBlock
	if not a.blocksMutex.try_lock(): return false
	if not b.blocksMutex.try_lock():
		a.blocksMutex.unlock()
		return false
	var ok := false
	var dest_block := b.blocks[bi]
	if a.blocks[ai] == fluid_idx and (dest_block == air_idx or dest_block == fluid_idx):
		var dest_level: int = b.fluid_levels[bi] if dest_block == fluid_idx else 0
		var take := mini(mini(amount, a.fluid_levels[ai]), fluid.capacity - dest_level)
		if take > 0:
			var left: int = a.fluid_levels[ai] - take
			a.fluid_levels[ai] = left
			if left == 0: a.blocks[ai] = air_idx
			b.blocks[bi] = fluid_idx
			b.fluid_levels[bi] = dest_level + take
			ok = true
	b.blocksMutex.unlock()
	a.blocksMutex.unlock()
	if ok:
		_touch(a, ai, true)
		_touch(b, bi, true)
	return ok


## Puts up to `n` units into an air or same-fluid cell. Returns how many went in.
func _add(chunk: Chunk, i: int, fluid_idx: int, n: int) -> int:
	if not chunk.blocksMutex.try_lock(): return 0
	var cur := chunk.blocks[i]
	var added := 0
	if cur == air_idx or cur == fluid_idx:
		var have: int = chunk.fluid_levels[i] if cur == fluid_idx else 0
		var cap := (BlockRegistry.get_by_idx(fluid_idx) as FluidBlock).capacity
		added = mini(n, cap - have)
		if added > 0:
			chunk.blocks[i] = fluid_idx
			chunk.fluid_levels[i] = have + added
	chunk.blocksMutex.unlock()
	if added > 0: _touch(chunk, i, true)
	return added


## A fluid block with nothing in it (e.g. placed by a feature) becomes air.
func _clear_empty(chunk: Chunk, i: int, fluid_idx: int) -> void:
	if not chunk.blocksMutex.try_lock(): return
	var cleared := chunk.blocks[i] == fluid_idx and chunk.fluid_levels[i] == 0
	if cleared: chunk.blocks[i] = air_idx
	chunk.blocksMutex.unlock()
	if cleared: _touch(chunk, i, true)

#endregion


#region Helpers

## Wakes the cell and its neighbours. `remesh` also marks the chunks for a new mesh.
func _touch(chunk: Chunk, i: int, remesh: bool) -> void:
	var local := _local_of(i)
	_wake(chunk, i)
	if remesh: _dirty[chunk] = true
	for dir in NEIGHBORS:
		var nc := _chunk_next(chunk, local, dir)
		if nc == null: continue
		_wake(nc, _index_next(local, dir))
		if remesh and nc != chunk: _dirty[nc] = true # faces on the border depend on it


func _wake(chunk: Chunk, i: int) -> void:
	if _gen.get(chunk) != chunk.generation:
		_active[chunk] = {}
		_gen[chunk] = chunk.generation
	_active[chunk][i] = true


## The chunk holding the cell next to `local`. Null if it doesn't exist (e.g. below the world).
func _chunk_next(chunk: Chunk, local: Vector3i, dir: Vector3i) -> Chunk:
	var p := local + dir
	var off := Vector3i(
		floori(float(p.x) / Chunk.SX), floori(float(p.y) / Chunk.SY), floori(float(p.z) / Chunk.SZ))
	if off == Vector3i.ZERO: return chunk
	return world.lookup_chunk(chunk.chunk_position + off)


static func _index_next(local: Vector3i, dir: Vector3i) -> int:
	var p := local + dir
	return Chunk.block_index(posmod(p.x, Chunk.SX), posmod(p.y, Chunk.SY), posmod(p.z, Chunk.SZ))



static func _local_of(i: int) -> Vector3i:
	@warning_ignore("integer_division")
	return Vector3i(i % Chunk.SX, i / Chunk.LAYER, (i / Chunk.SX) % Chunk.SZ)

#endregion

## World calls this before freeing a chunk, so no dictionary keeps a dead reference.
func forget_chunk(chunk: Chunk) -> void:
	_active.erase(chunk)
	_gen.erase(chunk)
	_dirty.erase(chunk)
