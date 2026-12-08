class_name StructureData extends TerrainFeature
## A saved build, stamped into the world during generation. Spawning rules are the
## TerrainFeature placement exports (biomes, cell_size, chance, anchor, depth).
## Saved with the `structure save` console command. Any StructureData in
## FeaturePlacer.STRUCTURE_DIR spawns automatically.

@export_group("Spawning")
## Most copies in one world. -1 = no limit.
## NOT ENFORCED YET: chunks generate independently, so counting needs world pregeneration.
@export var max_per_world := -1
@export var y_offset := 0            ## Added to the origin height. Negative sinks the build into the ground.
@export var replace_terrain := true  ## Off = only fills air and water, never eats terrain.
@export var place_air := true        ## Off = the build's air cells leave the terrain alone.

@export_group("Data") ## Written by `structure save`. Not meant for hand editing.
@export var size := Vector3i.ZERO
@export var palette: Array[StringName] = [] ## Block ids, so registry order can change freely.
@export var cells := PackedInt32Array()     ## Palette index per cell, x fastest then z then y.
@export var fluid_levels := PackedByteArray() ## Parallel to `cells`.


static func cell_index(x: int, y: int, z: int, s: Vector3i) -> int:
	return (y * s.z + z) * s.x + x


## Offset of the cell (0, 0, 0) from the origin: the build's bottom centre sits on the origin.
func corner_offset() -> Vector3i:
	@warning_ignore("integer_division")
	return Vector3i(-(size.x / 2), y_offset, -(size.z / 2))


func get_extent() -> Vector3i:
	var c := corner_offset()
	var side := maxi(maxi(-c.x, size.x + c.x), maxi(-c.z, size.z + c.z))
	return Vector3i(side, maxi(size.y + c.y, 0), maxi(-c.y, 0))


func generate(ctx: FeatureContext) -> void:
	if cells.size() != size.x * size.y * size.z: return
	var idx := PackedInt32Array()
	for id in palette: idx.push_back(ctx.block(id))
	var air := ctx.terrain.air_idx
	var water := ctx.terrain.water_idx

	# Only walk the part of the build that overlaps this chunk.
	var corner := corner_offset()
	var lo := ctx.chunk_origin - ctx.origin - corner
	var hi := lo + Global.CHUNK_SIZE
	var x0 := maxi(lo.x, 0); var x1 := mini(hi.x, size.x)
	var y0 := maxi(lo.y, 0); var y1 := mini(hi.y, size.y)
	var z0 := maxi(lo.z, 0); var z1 := mini(hi.z, size.z)

	for y in range(y0, y1):
		for z in range(z0, z1):
			for x in range(x0, x1):
				var i := cell_index(x, y, z, size)
				var b := idx[cells[i]]
				if b < 0: continue
				if b == air and not place_air: continue
				var off := corner + Vector3i(x, y, z)
				if not replace_terrain:
					var cur := ctx.get_block(off)
					if cur != air and cur != water: continue
				var level := fluid_levels[i] if i < fluid_levels.size() else 0
				ctx.set_block(off, b, level)
