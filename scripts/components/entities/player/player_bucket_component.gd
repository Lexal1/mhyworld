class_name PlayerBucketComponent extends PlayerComponent
## Right click with a bucket selected: scoops up the fluid looked at, or pours out what it holds.
## Scooping drains neighbouring cells of the same fluid once the first runs dry, until the bucket is full.
## Crouch + right click always pours (e.g. topping up a pool). What a bucket holds lives on its InvFile.

const DRAIN_ORDER: Array[Vector3i] = [ ## Surface first, so it skims a pool instead of digging a hole.
	Vector3i(0, 1, 0), Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
	Vector3i(0, 0, 1), Vector3i(0, 0, -1), Vector3i(0, -1, 0)]

@export var blocks: PlayerBlockComponent ## For its block-grid raycast.


func tick(_delta: float) -> void:
	if Global.is_paused() or not Input.is_action_just_pressed("mouse2"): return
	if player.hotbar.selected_kind() != InvFile.Kind.TOOL: return
	var def := ToolRegistry.get_by_id(player.hotbar.selected_item()) as BucketDef
	if def == null or DialogueComponent.talkable(player.target_entity) != null: return
	var file := player.inventory.first_stack(def.id, InvFile.Kind.TOOL)
	if file == null: return

	var hit := blocks.raycast_cells(func(b: Block): return b != null and b.id != &"air")
	if hit.is_empty(): return
	var cell: Vector3i = hit.cell
	var front := cell + Vector3i(hit.normal)
	var fluid := player.world.get_block_at(Vector3(cell)) as FluidBlock

	var changed := false
	if _can_scoop(file, def, fluid) and not Input.is_action_pressed("crouch"):
		changed = _scoop(file, def, cell, fluid)
	elif file.fluid_amount > 0:
		var targets: Array[Vector3i] = [front]
		if fluid != null and fluid.id == file.fluid_id: targets.push_front(cell) # top it up first
		changed = _pour(file, targets)
	if changed:
		player.play_place_sfx()
		player.inventory.changed.emit() # file names show the contents


## A liquid (not snow and the like) the bucket has room for and isn't mixing with another fluid.
func _can_scoop(file: InvFile, def: BucketDef, fluid: FluidBlock) -> bool:
	if fluid == null or fluid.walkable or file.fluid_amount >= def.capacity: return false
	return file.fluid_amount == 0 or file.fluid_id == fluid.id


## Takes from `start`, then from joined cells of the same fluid, until full or search_limit cells were tried.
func _scoop(file: InvFile, def: BucketDef, start: Vector3i, fluid: FluidBlock) -> bool:
	var idx := BlockRegistry.get_idx_of(fluid.id)
	var need := def.capacity - file.fluid_amount
	var queue: Array[Vector3i] = [start]
	var seen := {start: true}
	var head := 0
	while head < queue.size() and head < def.search_limit and need > 0:
		var p := queue[head]
		head += 1
		for d in DRAIN_ORDER: # before draining p, while the neighbours still read as fluid
			var q := p + d
			if seen.has(q): continue
			seen[q] = true
			if player.world.get_block_at(Vector3(q)) == fluid: queue.push_back(q)
		need -= player.world.remove_fluid(p, idx, need)
	var got := def.capacity - file.fluid_amount - need
	if got <= 0: return false
	file.fluid_id = fluid.id
	file.fluid_amount += got
	return true


## Pours everything held into `targets` in order (air or the same fluid). What doesn't fit stays in.
func _pour(file: InvFile, targets: Array[Vector3i]) -> bool:
	var idx := BlockRegistry.get_idx_of(file.fluid_id)
	var poured := 0
	for t in targets:
		if file.fluid_amount - poured <= 0: break
		poured += player.world.add_fluid(t, idx, file.fluid_amount - poured)
	if poured <= 0: return false
	file.fluid_amount -= poured
	if file.fluid_amount == 0: file.fluid_id = &""
	return true
