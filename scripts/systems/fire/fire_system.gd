class_name FireSystem extends Node
## Runs fire for the whole world. Burn state lives here, not in the chunk's block array,
## so it is dropped when a chunk regenerates (see Chunk.generation).

const TICK := 0.2 ## Seconds between fire updates.
const OVERLAY_SHADER := preload("res://scripts/shaders/fire_overlay.gdshader")
const NEIGHBORS: Array[Vector3i] = [
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
	Vector3i(0, 1, 0), Vector3i(0, -1, 0),
	Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const HALF := Vector3(0.5, 0.5, 0.5)
const UP_BIAS := 2.5   ## Catch chance multiplier for the block above a burning one.
const DOWN_BIAS := 0.3 ## ...and for the block below. Sideways stays 1.0.
const RAIN_EXTINGUISH_RATE := 0.9 ## Chance per second that rain puts out an exposed burning block.
const RAIN_SHELTER_RANGE := 24    ## Blocks above to check for a roof.
const WIND_BIAS := 1.5 ## Full wind: downwind catches 2.5x as fast, upwind almost never.
const BUSY := -1      ## _idx_at(): chunk not ready or locked.
const FIREPROOF := -2 ## _idx_at(): an addition (e.g. Aqua) made this block fireproof.

var world: Node # world.gd

var _fires := {} # Chunk -> ChunkFire
var _acc := 0.0
var _flame_mesh: QuadMesh
var _flame_gradient: Gradient
var _flame_shrink: Curve
var _overlay_mesh: BoxMesh
var weather: Weather

var _raining := false

class BurnState extends RefCounted:
	var burning := true
	var amount := 0.0 ## 0 = untouched, 1 = ash.
	var flames: CPUParticles3D


class ChunkFire extends RefCounted:
	var generation := 0 ## Chunk.generation when this was created.
	var states := {}    ## block index -> BurnState
	var overlay: MultiMeshInstance3D


func _ready() -> void:
	weather = get_tree().get_first_node_in_group("weather") as Weather
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_flame_mesh = QuadMesh.new()
	_flame_mesh.size = Vector2(0.12, 0.12)
	_flame_mesh.material = mat

	_flame_gradient = Gradient.new()
	_flame_gradient.offsets = PackedFloat32Array([0.0, 0.4, 0.8, 1.0])
	_flame_gradient.colors = PackedColorArray([
		Color(1.0, 0.95, 0.4), Color(1.0, 0.55, 0.1),
		Color(0.8, 0.15, 0.05), Color(0.15, 0.05, 0.05)])

	_flame_shrink = Curve.new()
	_flame_shrink.clear_points()
	_flame_shrink.add_point(Vector2(0, 1))
	_flame_shrink.add_point(Vector2(1, 0))

	var overlay_mat := ShaderMaterial.new()
	overlay_mat.shader = OVERLAY_SHADER
	overlay_mat.render_priority = 1 # after the chunk mesh, or there's nothing to multiply
	_overlay_mesh = BoxMesh.new()
	_overlay_mesh.size = Vector3.ONE * 1.01 # just outside the block, so it doesn't z-fight
	_overlay_mesh.material = overlay_mat


func _process(delta: float) -> void:
	if _fires.is_empty():
		_acc = 0.0
		return
	_acc += delta
	if _acc < TICK: return
	var dt := minf(_acc, 1.0)
	_acc = 0.0
	for chunk: Chunk in _fires.keys():
		var cf: ChunkFire = _fires[chunk]
		if chunk.generation != cf.generation: # terrain was regenerated, this fire is stale
			_drop_chunk(chunk)
		else:
			_update_chunk(chunk, cf, dt)


#region Public

## Sets the block containing `pos` on fire, if it's flammable.
func ignite_at(pos: Vector3) -> bool:
	var b := Vector3i(pos.floor())
	var chunk: Chunk = world.get_chunk(world._chunk_of_block(b))
	if chunk == null: return false
	var l: Vector3i = world._local_in_chunk(b)
	return _ignite(chunk, Chunk.block_index(l.x, l.y, l.z))


## Puts out every fire within `radius` blocks of `center`. The blocks then slowly recover.
func extinguish_in_radius(center: Vector3, radius: float) -> int:
	var count := 0
	for chunk: Chunk in _fires:
		var cf: ChunkFire = _fires[chunk]
		for i: int in cf.states:
			var s: BurnState = cf.states[i]
			if not s.burning: continue
			var p := chunk.global_position + Vector3(_local_of(i)) + HALF
			if p.distance_to(center) > radius: continue
			s.burning = false
			_stop_flames(s)
			count += 1
	return count


## World calls this after an edit, so a broken block can't keep burning.
func block_changed(chunk: Chunk, i: int) -> void:
	var cf: ChunkFire = _fires.get(chunk)
	if cf != null and cf.states.has(i): _remove(cf, i)

#endregion


#region Simulation

func _update_chunk(chunk: Chunk, cf: ChunkFire, dt: float) -> void:
	for i: int in cf.states.keys(): # copy, because we add and remove while looping
		var idx := _idx_at(chunk, i)
		if idx == BUSY: continue # try next tick
		var fl := BlockRegistry.get_flammable(idx) if idx >= 0 else null
		if fl == null: # the block was replaced by something else, or fireproofed
			_remove(cf, i)
			continue
		var s: BurnState = cf.states[i]
		if s.burning:
			if _raining and randf() < RAIN_EXTINGUISH_RATE * dt and _exposed_to_sky(chunk, i):
				s.burning = false # recovers like extinguish_in_radius()
				_stop_flames(s)
				continue
			s.amount = minf(s.amount + dt / fl.burn_time, 1.0)
			if s.amount >= 1.0 and _burn_out(chunk, cf, i, fl): continue
			_spread(chunk, _local_of(i), dt)
		else:
			s.amount -= dt / fl.fade_time
			if s.amount <= 0.0: _remove(cf, i)
	if cf.states.is_empty(): _drop_chunk(chunk)
	else: _refresh_overlay(chunk, cf)


func _spread(chunk: Chunk, local: Vector3i, dt: float) -> void:
	for dir in NEIGHBORS:
		var p := local + dir
		var c := chunk
		var off := Vector3i(
			floori(float(p.x) / Chunk.SX), floori(float(p.y) / Chunk.SY), floori(float(p.z) / Chunk.SZ))
		if off != Vector3i.ZERO:
			c = world.lookup_chunk(chunk.chunk_position + off)
			if c == null: continue
		var i := Chunk.block_index(posmod(p.x, Chunk.SX), posmod(p.y, Chunk.SY), posmod(p.z, Chunk.SZ))
		var idx := _idx_at(c, i)
		if idx < 0: continue
		var fl := BlockRegistry.get_flammable(idx)
		if fl == null: continue
		var bias := UP_BIAS if dir.y > 0 else (DOWN_BIAS if dir.y < 0 else 1.0)
		if dir.y == 0 and weather != null:
			var push := Vector2(dir.x, dir.z).dot(weather.wind_normalized())
			bias *= maxf(1.0 + push * WIND_BIAS, 0.1)
		if randf() >= fl.catch_rate * bias * dt: continue

		_ignite(c, i)


func _ignite(chunk: Chunk, i: int) -> bool:
	var idx := _idx_at(chunk, i)
	if idx < 0 or BlockRegistry.get_flammable(idx) == null: return false
	var cf := _chunk_fire(chunk)
	var s: BurnState = cf.states.get(i)
	if s == null: # a recovering block keeps its char when it re-ignites
		s = BurnState.new()
		cf.states[i] = s
	elif s.burning:
		return false
	s.burning = true
	_start_flames(chunk, i, s)
	return true


## Swaps the burnt block for its ash. False if the chunk was busy (we retry next tick).
func _burn_out(chunk: Chunk, cf: ChunkFire, i: int, fl: FlammableData) -> bool:
	var ash := BlockRegistry.get_idx_of(fl.ash_block)
	if ash < 0:
		push_error("FlammableComponent: unknown ash block '%s'" % fl.ash_block)
		ash = BlockRegistry.get_idx_of(&"air")
	if not chunk.blocksMutex.try_lock(): return false
	var local := _local_of(i)
	var old := BlockRegistry.get_by_idx(chunk.blocks[i])
	old.on_block_destroyed(local, chunk.chunk_position, chunk)
	chunk.block_components.erase(local)
	chunk.blocks[i] = ash
	chunk.blocksMutex.unlock()
	_remove(cf, i)
	chunk.request_remesh()
	world._remesh_border_neighbors(chunk, local)
	return true

#endregion


#region Helpers

## The block index at `i`, BUSY if the chunk isn't ready or a worker thread holds it,
## or FIREPROOF if its additions keep fire off it.
func _idx_at(chunk: Chunk, i: int) -> int:
	if not chunk.hasChunkGenerated or not chunk.blocksMutex.try_lock(): return BUSY
	var idx := chunk.blocks[i]
	var b := BlockRegistry.get_by_idx(idx)
	if b.can_fireproof and b.fireproof_by(chunk.block_components.get(_local_of(i), {})):
		idx = FIREPROOF
	chunk.blocksMutex.unlock()
	return idx


@warning_ignore("integer_division")
static func _local_of(i: int) -> Vector3i:
	return Vector3i(i % Chunk.SX, i / Chunk.LAYER, (i / Chunk.SX) % Chunk.SZ)


func _chunk_fire(chunk: Chunk) -> ChunkFire:
	var cf: ChunkFire = _fires.get(chunk)
	if cf != null and cf.generation == chunk.generation: return cf
	if cf != null: _drop_chunk(chunk)
	cf = ChunkFire.new()
	cf.generation = chunk.generation
	_fires[chunk] = cf
	return cf


func _remove(cf: ChunkFire, i: int) -> void:
	var s: BurnState = cf.states.get(i)
	if s == null: return
	_stop_flames(s, true)
	cf.states.erase(i)


func _drop_chunk(chunk: Chunk) -> void:
	var cf: ChunkFire = _fires.get(chunk)
	if cf == null: return
	for s: BurnState in cf.states.values(): _stop_flames(s, true)
	if cf.overlay != null: cf.overlay.queue_free()
	_fires.erase(chunk)

#endregion


#region Visuals

func _start_flames(chunk: Chunk, i: int, s: BurnState) -> void:
	if s.flames != null: return
	var p := CPUParticles3D.new()
	p.amount = 30
	p.lifetime = 0.7
	p.lifetime_randomness = 0.4
	p.fixed_fps = 12 # choppy on purpose, to match the PSX look
	p.mesh = _flame_mesh
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(0.55, 0.55, 0.55)
	p.direction = Vector3.UP
	p.spread = 20.0
	p.gravity = Vector3(0, 2.5, 0) # flames rise
	p.initial_velocity_min = 0.2
	p.initial_velocity_max = 0.6
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.4
	p.scale_amount_curve = _flame_shrink
	p.color_ramp = _flame_gradient
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.position = Vector3(_local_of(i)) + HALF
	chunk.add_child(p)
	s.flames = p


## `instant` frees the flames now. Otherwise the last particles finish first.
func _stop_flames(s: BurnState, instant := false) -> void:
	var p := s.flames
	if p == null: return
	s.flames = null
	if instant:
		p.queue_free()
		return
	p.emitting = false
	get_tree().create_timer(p.lifetime).timeout.connect(p.queue_free)


## One MultiMesh per chunk draws every darkening cube. Instance colour alpha = char amount.
func _refresh_overlay(chunk: Chunk, cf: ChunkFire) -> void:
	if cf.overlay == null:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = _overlay_mesh
		mm.custom_aabb = AABB(Vector3.ONE * -1.0, Vector3(Global.CHUNK_SIZE) + Vector3.ONE * 2.0)
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk.add_child(mmi)
		cf.overlay = mmi

	var mm := cf.overlay.multimesh
	var n := cf.states.size()
	if mm.instance_count < n:
		mm.instance_count = maxi(n * 2, 16) # resizing clears it, but we rewrite everything below
	mm.visible_instance_count = n
	var k := 0
	for i: int in cf.states:
		var s: BurnState = cf.states[i]
		mm.set_instance_transform(k, Transform3D(Basis(), Vector3(_local_of(i)) + HALF))
		mm.set_instance_color(k, Color(1, 1, 1, s.amount))
		k += 1

#endregion

## True if nothing solid is above the block, so rain can reach it.
func _exposed_to_sky(chunk: Chunk, i: int) -> bool:
	var p := chunk.global_position + Vector3(_local_of(i)) + HALF
	for k in range(1, RAIN_SHELTER_RANGE + 1):
		var b: Block = world.get_block_at(p + Vector3.UP * k)
		if b == null: return false # chunk busy, try again next tick
		if b.solid: return false
	return true

## World calls this before freeing a chunk.
func forget_chunk(chunk: Chunk) -> void: _drop_chunk(chunk)
