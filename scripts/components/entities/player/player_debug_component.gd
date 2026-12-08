class_name PlayerDebugComponent extends PlayerComponent
## Debug keys (screenshot, HUD toggle) and the structure console commands.

const CMD_POS1 := "structure pos1"
const CMD_POS2 := "structure pos2"
const CMD_SAVE := "structure save"
const CMD_CLEAR := "structure clear"
const USER_STRUCTURE_DIR := "user://structures/" ## Exported builds can't write to res://.

@export var selection: StructureSelection ## Box drawn around the picked blocks.

var _corners: Array = [null, null] ## Vector3i or null, set by `structure pos1/pos2`.


func setup() -> void:
	LimboConsole.register_command(func(): _set_corner(0), CMD_POS1,
		"Set the first structure corner to the block you're looking at (or your feet).")
	LimboConsole.register_command(func(): _set_corner(1), CMD_POS2,
		"Set the second structure corner to the block you're looking at (or your feet).")
	LimboConsole.register_command(_save_structure, CMD_SAVE,
		"Save the blocks between pos1 and pos2 as a structure. Re-saving keeps its spawn rules.")
	LimboConsole.register_command(_clear_selection, CMD_CLEAR, "Forget pos1/pos2 and hide the selection box.")


func _exit_tree() -> void:
	for cmd in [CMD_POS1, CMD_POS2, CMD_SAVE, CMD_CLEAR]:
		if LimboConsole.has_command(cmd): LimboConsole.unregister_command(cmd)


func tick(_delta: float) -> void:
	if Input.is_action_just_pressed("debug2"):
		DirAccess.make_dir_recursive_absolute("user://screenshots")
		var img := get_viewport().get_texture().get_image()
		var bytes := Jxl.encode_lossy(img)
		var f := FileAccess.open("user://screenshots/SCREENSHOT-%s.jxl" % Time.get_unix_time_from_system(), FileAccess.WRITE)
		f.store_buffer(bytes)
		f.close()

	if Input.is_action_just_pressed("debug1"):
		player.hud.visible = not player.hud.visible


#region Structures

func _set_corner(i: int) -> void:
	var cell: Variant = player.looked_at_block()
	if cell == null: cell = Vector3i(player.global_position.floor())
	_corners[i] = cell
	var msg := "pos%d = %s" % [i + 1, cell]
	if _corners[0] != null and _corners[1] != null:
		msg += " (size %s)" % (_box_max() - _box_min() + Vector3i.ONE)
	LimboConsole.info(msg)
	_update_selection()


func _clear_selection() -> void:
	_corners = [null, null]
	_update_selection()


func _update_selection() -> void:
	if selection == null: return
	var set_corners := _corners.filter(func(c): return c != null)
	if set_corners.is_empty():
		selection.hide_box()
		return
	var a: Vector3i = set_corners[0]
	var b: Vector3i = set_corners[-1]
	selection.show_box(a.min(b), (a.max(b) - a.min(b)) + Vector3i.ONE)


func _box_min() -> Vector3i: return (_corners[0] as Vector3i).min(_corners[1])
func _box_max() -> Vector3i: return (_corners[0] as Vector3i).max(_corners[1])


func _save_structure(structure_name: String) -> void:
	if _corners[0] == null or _corners[1] == null:
		LimboConsole.error("Set both corners first (structure pos1 / structure pos2).")
		return
	if not structure_name.is_valid_filename() or structure_name.contains(" "):
		LimboConsole.error("'%s' isn't a usable file name." % structure_name)
		return

	var lo := _box_min()
	var size := _box_max() - lo + Vector3i.ONE
	var data := _capture(lo, size)
	if data.is_empty(): return

	var dir := FeaturePlacer.STRUCTURE_DIR if OS.has_feature("editor") else USER_STRUCTURE_DIR
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir + structure_name + ".tres"
	var res: StructureData = null
	if ResourceLoader.exists(path):
		res = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as StructureData
	if res == null:
		res = StructureData.new()
		res.cell_size = 128
		res.chance = 0.25
	res.id = StringName(structure_name)
	res.size = size
	res.palette = data.palette
	res.cells = data.cells
	res.fluid_levels = data.fluid_levels

	var err := ResourceSaver.save(res, path)
	if err != OK:
		LimboConsole.error("Couldn't save %s (error %d)." % [path, err])
		return
	LimboConsole.info("Saved %s: %s blocks, %d block types." % [path, size, data.palette.size()])


## Copies the box out of the loaded chunks. Null (with an error printed) if part of it isn't loaded.
func _capture(lo: Vector3i, size: Vector3i) -> Dictionary:
	var world := player.world as World
	var cs := Global.CHUNK_SIZE
	var cells := PackedInt32Array()
	var fluids := PackedByteArray()
	cells.resize(size.x * size.y * size.z)
	fluids.resize(cells.size())
	var palette: Array[StringName] = []
	var palette_of := {} # registry idx -> palette idx

	var c0 := world._chunk_of_block(lo)
	var c1 := world._chunk_of_block(lo + size - Vector3i.ONE)
	for cx in range(c0.x, c1.x + 1):
		for cy in range(c0.y, c1.y + 1):
			for cz in range(c0.z, c1.z + 1):
				var cp := Vector3i(cx, cy, cz)
				var chunk: Chunk = world.get_chunk(cp)
				if chunk == null or not chunk.hasChunkGenerated or chunk.generated_at != chunk.chunk_position:
					LimboConsole.error("Chunk %s isn't loaded, move closer." % cp)
					return {}
				var origin := cp * cs
				# Overlap of the box and this chunk, in world coords.
				var a := lo.max(origin)
				var b := (lo + size).min(origin + cs)
				chunk.blocksMutex.lock()
				for y in range(a.y, b.y):
					for z in range(a.z, b.z):
						for x in range(a.x, b.x):
							var ci := Chunk.block_index(x - origin.x, y - origin.y, z - origin.z)
							var block := chunk.blocks[ci]
							if not palette_of.has(block):
								palette_of[block] = palette.size()
								palette.push_back(BlockRegistry.get_by_idx(block).id)
							var si := StructureData.cell_index(x - lo.x, y - lo.y, z - lo.z, size)
							cells[si] = palette_of[block]
							if not chunk.fluid_levels.is_empty(): fluids[si] = chunk.fluid_levels[ci]
				chunk.blocksMutex.unlock()
	return {"palette": palette, "cells": cells, "fluid_levels": fluids}

#endregion
