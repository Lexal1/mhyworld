class_name PlayerBlockComponent extends PlayerComponent
## Targeting, breaking, placing and picking blocks, plus the hotbar and block sounds.
## Edits go out through the Player's break_block / place_block signals.

const OUTLINE_IDLE := Color(1, 0.459, 0.055, 0.17) # the colour set in player.tscn
const BREAK_SFX := preload("uid://bfo1tlcvugcfg")
const PLACE_SFX := preload("uid://dp41vjlbt4jvs")
const MAX_RAY_STEPS := 64
const MINE_SFX_INTERVAL := 0.25 ## Seconds between hit sounds while mining.
const ADD_INTERVAL := 0.5 ## Seconds per component added while holding right click.
const ADD_COLOR := Color(0.2, 0.8, 1.0)
const PALETTE := preload("res://assets/resources/data/component_palette.tres")
const HAND_OFFSET := Vector3(0.3, -0.25, -0.4) ## Where the specks leave, relative to the camera.

@export var addition_effect: AdditionEffect
@export var outline: MeshInstance3D
@export var sfx: AudioStreamPlayer3D
@export var mine_sfx: AudioStreamPlayer3D ## Separate from sfx, so hit sounds don't cut off break/place. Top-level: moved onto the mined block.
@export var pickup_audio: AudioStreamPlayer

var mine_speed := 1.0 # later: pickaxe raises this, no tool lowers it
var fast_break := false

var _break_pos := Vector3i.ZERO
var _break_progress := 0.0
var _breaking := false
var _outline_material: StandardMaterial3D
var _mine_sfx_timer := 0.0
var _adding := false
var _add_pos := Vector3i.ZERO
var _add_timer := 0.0


func setup() -> void:
	_outline_material = outline.mesh.material


func tick(delta: float) -> void:
	_update_target(delta)


#region Targeting

func _update_target(delta: float) -> void:
	if Global.is_paused():
		_clear_target()
		return

	var ray := player.raycast
	var hit := _voxel_raycast(
		ray.global_position,
		-ray.global_transform.basis.z,
		ray.target_position.length())
	if hit.is_empty():
		_clear_target()
		return

	var normal: Vector3 = hit.normal
	var hit_pos := Vector3(hit.cell) + Vector3(0.5, 0.5, 0.5) # centre of the targeted block

	var radius := _mine_radius()
	outline.position = hit_pos - player.position
	outline.scale = _area_size(normal, radius) # grows to cover everything a tool would mine
	outline.visible = true

	_update_breaking(delta, hit_pos, normal, radius)
	var kind := player.hotbar.selected_kind()
	if kind == InvFile.Kind.COMPONENT:
		_update_adding(delta, hit_pos)
	else:
		_reset_adding()
		if kind == InvFile.Kind.ITEM and Input.is_action_just_pressed("mouse2") and DialogueComponent.talkable(player.target_entity) == null:
			var id := player.hotbar.selected_item()
			if id != &"": # empty slot places nothing
				player.place_block.emit(hit_pos + normal, BlockRegistry.get_idx_of(id))


func _clear_target() -> void:
	outline.visible = false
	_reset_breaking()


## The block the crosshair is on right now, or null. Works while paused (e.g. from the console).
func looked_at_block() -> Variant:
	var ray := player.raycast
	var hit := _voxel_raycast(ray.global_position, -ray.global_transform.basis.z, ray.target_position.length())
	return null if hit.is_empty() else hit.cell


## Like looked_at_block(), but stops at the first block `stop` (Block -> bool) accepts,
## e.g. fluids for a bucket. {} on a miss, else {"cell": Vector3i, "normal": Vector3}.
func raycast_cells(stop: Callable) -> Dictionary:
	var ray := player.raycast
	return _voxel_raycast(ray.global_position, -ray.global_transform.basis.z, ray.target_position.length(), stop)


## Walks the block grid from `from` along `dir`. Returns {} on a miss, otherwise
## {"cell": Vector3i, "normal": Vector3} for the first minable block (or the first `stop` accepts).
func _voxel_raycast(from: Vector3, dir: Vector3, max_dist: float, stop := Callable()) -> Dictionary:
	var cell := Vector3i(from.floor())
	var step := Vector3i.ZERO
	var t_max := Vector3.INF   # distance along the ray to the next cell edge, per axis
	var t_delta := Vector3.INF # distance along the ray to cross one whole cell, per axis
	for a in 3:
		if dir[a] > 0.0:
			step[a] = 1
			t_delta[a] = 1.0 / dir[a]
			t_max[a] = (cell[a] + 1 - from[a]) / dir[a]
		elif dir[a] < 0.0:
			step[a] = -1
			t_delta[a] = -1.0 / dir[a]
			t_max[a] = (from[a] - cell[a]) / -dir[a]

	for _i in MAX_RAY_STEPS: # max_dist normally ends it in ~15 steps
		var axis := 0 # step along whichever axis hits a cell edge first
		if t_max.y < t_max.x: axis = 1
		if t_max.z < t_max[axis]: axis = 2
		if t_max[axis] > max_dist: return {}

		cell[axis] += step[axis]
		t_max[axis] += t_delta[axis]

		var block: Block = player.world.get_block_at(Vector3(cell))
		if (stop.call(block) if stop.is_valid() else _minable(block)):
			var normal := Vector3.ZERO
			normal[axis] = -step[axis] # the face we came in through
			return {"cell": cell, "normal": normal}
	return {}

#endregion


#region Breaking

func _update_breaking(delta: float, hit_pos: Vector3, normal: Vector3, radius: int) -> void:
	if fast_break:
		if Input.is_action_just_pressed("mouse1"):
			_break_area(hit_pos, normal, radius)
		return

	if not Input.is_action_pressed("mouse1"):
		_reset_breaking()
		return

	var pos := Vector3i(hit_pos.floor())
	if not _breaking or pos != _break_pos: # new target: start over
		_break_pos = pos
		_break_progress = 0.0
		_mine_sfx_timer = 0.0 # so the first hit plays right away
		_breaking = true

	var block: Block = player.world.get_block_at(hit_pos)
	if block == null: return

	_break_progress += delta * mine_speed
	if _break_progress >= block.hardness:
		_break_area(hit_pos, normal, radius)
		_reset_breaking()
		return

	_mine_sfx_timer -= delta
	if _mine_sfx_timer <= 0.0:
		_mine_sfx_timer = MINE_SFX_INTERVAL
		if block.step_sound != null:
			mine_sfx.global_position = hit_pos # sound comes from the block being mined
			_play_sfx(mine_sfx, block.step_sound)

	var t := clampf(_break_progress / block.hardness, 0.0, 1.0)
	_outline_material.albedo_color = Color.from_hsv(t * 0.8, 0.8, 0.8 - t * 0.8, 0.5)


func _reset_breaking() -> void:
	_breaking = false
	_break_progress = 0.0
	_outline_material.albedo_color = OUTLINE_IDLE


## True if the crosshair stops at `block` and it can be broken: anything but air and fluids,
## plus fluids the held tool can dig (snow with a shovel).
func _minable(block: Block) -> bool:
	if block == null or block.id == &"air": return false
	var fluid := block as FluidBlock
	if fluid == null: return true
	return fluid.dig_tool != &"" and player.hotbar.selected_kind() == InvFile.Kind.TOOL 		and player.hotbar.selected_item() == fluid.dig_tool


## Extra blocks mined on each side of the target: the held tool's mine_radius, or 0.
func _mine_radius() -> int:
	if player.hotbar.selected_kind() != InvFile.Kind.TOOL: return 0
	var t := ToolRegistry.get_by_id(player.hotbar.selected_item())
	return t.mine_radius if t != null else 0


## Size of the square of blocks around the target, flat against the face that was hit.
func _area_size(normal: Vector3, radius: int) -> Vector3:
	var s := Vector3.ONE * (radius * 2 + 1)
	for a in 3:
		if normal[a] != 0.0: s[a] = 1.0
	return s


## Breaks the target, plus every minable block within `radius` of it on the hit face's plane.
## Timing follows the target alone, so a soft centre block also takes harder ones around it.
func _break_area(hit_pos: Vector3, normal: Vector3, radius: int) -> void:
	var size := Vector3i(_area_size(normal, radius))
	for x in size.x:
		for y in size.y:
			for z in size.z:
				var pos := hit_pos + Vector3(x, y, z) - Vector3(size / 2)
				var block: Block = player.world.get_block_at(pos)
				if _minable(block):
					player.break_block.emit(pos)

#endregion


#region Adding

## Hold right click with a component selected: one unit goes in every ADD_INTERVAL.
## The outline fills with colour as the next unit gets ready, and specks fly into the block.
func _update_adding(delta: float, hit_pos: Vector3) -> void:
	var id := player.hotbar.selected_item()
	if not Input.is_action_pressed("mouse2") or DialogueComponent.talkable(player.target_entity) != null:
		_reset_adding()
		return
	var pos := Vector3i(hit_pos.floor())
	if not _adding or pos != _add_pos: # new target: start over
		_add_pos = pos
		_add_timer = ADD_INTERVAL
		_adding = true

	if not player.world.can_add_component(hit_pos, id): # doesn't take it, or already full
		addition_effect.stop()
		return

	_add_timer -= delta
	if _add_timer <= 0.0:
		_add_timer = ADD_INTERVAL
		player.add_component.emit(hit_pos, id)
	var t := 1.0 - _add_timer / ADD_INTERVAL
	_outline_material.albedo_color = Color(ADD_COLOR, 0.17 + 0.5 * t)

	var cam := player.camera
	addition_effect.stream(
		cam.global_position + cam.global_basis * HAND_OFFSET,
		Vector3(pos) + Vector3(0.5, 0.5, 0.5),
		PALETTE.color_of(id))


func _reset_adding() -> void:
	_adding = false
	addition_effect.stop()

#endregion


#region Audio

func play_break_sfx() -> void: _play_sfx(sfx, BREAK_SFX)

func play_place_sfx() -> void: _play_sfx(sfx, PLACE_SFX)

func play_pickup_sfx() -> void:
	pickup_audio.pitch_scale = randf_range(0.90, 1.10)
	pickup_audio.play()

func _play_sfx(source: AudioStreamPlayer3D, stream: AudioStream) -> void:
	source.stream = stream
	source.pitch_scale = randf_range(0.90, 1.10)
	source.play()

#endregion


#region Hotbar

func _unhandled_input(event: InputEvent) -> void:
	if Global.is_paused() or player.frozen: return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN: player.hotbar.scroll(1)
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP: player.hotbar.scroll(-1)

#endregion 
