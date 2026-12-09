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
@export var random_rotation := true  ## Turns each copy by a random multiple of 90 degrees.
@export var spawns: Array[StructureSpawn] = [] ## Entities each copy puts into the world, once.

@export_group("Terrain Smoothing") ## SURFACE anchor only. Levels the ground under the build and slopes it into the surroundings.
@export var smooth_radius := 4       ## Blocks around the build the slope spreads over. 0 = off.
@export var foundation_depth := 12   ## Most blocks of ground added under the build (fills gaps on slopes).
@export var clear_height := 12       ## Most blocks of ground cut away above the build's floor.

@export_group("Data") ## Written by `structure save`. Not meant for hand editing.
@export var size := Vector3i.ZERO
@export var palette: Array[StringName] = [] ## Block ids, so registry order can change freely.
@export var cells := PackedInt32Array()     ## Palette index per cell, x fastest then z then y.
@export var fluid_levels := PackedByteArray() ## Parallel to `cells`.


static func cell_index(x: int, y: int, z: int, s: Vector3i) -> int:
	return (y * s.z + z) * s.x + x


func _smoothing() -> bool:
	return smooth_radius > 0 and anchor == Anchor.SURFACE


## Size after turning `rot` quarter turns (x and z swap on odd turns).
func rotated_size(rot: int) -> Vector3i:
	return Vector3i(size.z, size.y, size.x) if rot % 2 == 1 else size


## Offset of the (rotated) cell (0, 0, 0) from the origin: the build's bottom centre sits on the origin.
@warning_ignore("integer_division")
func corner_offset(rot := 0) -> Vector3i:
	var rs := rotated_size(rot)
	return Vector3i(-(rs.x / 2), y_offset, -(rs.z / 2))


## Rotated cell (u, w) -> source cell (x, z).
func _source_xz(u: int, w: int, rot: int) -> Vector2i:
	match rot:
		1: return Vector2i(w, size.z - 1 - u)
		2: return Vector2i(size.x - 1 - u, size.z - 1 - w)
		3: return Vector2i(size.x - 1 - w, u)
	return Vector2i(u, w)


## Source cell (x, z) -> rotated cell (u, w). Inverse of _source_xz.
func _rotated_xz(x: int, z: int, rot: int) -> Vector2i:
	match rot:
		1: return Vector2i(size.z - 1 - z, x)
		2: return Vector2i(size.x - 1 - x, size.z - 1 - z)
		3: return Vector2i(z, size.x - 1 - x)
	return Vector2i(x, z)


func get_extent() -> Vector3i:
	var side := maxi(size.x, size.z) # covers every rotation
	var up := size.y + y_offset
	var down := -y_offset
	if _smoothing():
		side += smooth_radius
		up = maxi(up, y_offset - 1 + clear_height)
		down = maxi(down, 1 - y_offset + foundation_depth)
	return Vector3i(side, maxi(up, 0), maxi(down, 0))


func generate(ctx: FeatureContext) -> void:
	if cells.size() != size.x * size.y * size.z: return
	# Drawn first and always, so every chunk agrees on the rotation.
	var rot := ctx.rng.randi_range(0, 3) if random_rotation else 0
	var rs := rotated_size(rot)
	var corner := corner_offset(rot)
	if _smoothing(): _smooth_terrain(ctx, corner, rs)

	var idx := PackedInt32Array()
	for id in palette: idx.push_back(ctx.block(id))
	var air := ctx.terrain.air_idx
	var water := ctx.terrain.water_idx

	# Only walk the part of the build that overlaps this chunk.
	var lo := ctx.chunk_origin - ctx.origin - corner
	var hi := lo + Global.CHUNK_SIZE
	var u0 := maxi(lo.x, 0); var u1 := mini(hi.x, rs.x)
	var y0 := maxi(lo.y, 0); var y1 := mini(hi.y, rs.y)
	var w0 := maxi(lo.z, 0); var w1 := mini(hi.z, rs.z)

	for y in range(y0, y1):
		for w in range(w0, w1):
			for u in range(u0, u1):
				var src := _source_xz(u, w, rot)
				var i := cell_index(src.x, y, src.y, size)
				var b := idx[cells[i]]
				if b < 0: continue
				if b == air and not place_air: continue
				var off := corner + Vector3i(u, y, w)
				if not replace_terrain:
					var cur := ctx.get_block(off)
					if cur != air and cur != water: continue
				var level := fluid_levels[i] if i < fluid_levels.size() else 0
				ctx.set_block(off, b, level)

	# The world origin wraps, so both sides of the seam name this copy the same.
	var n := Global.world_size
	var copy_key := "%s@%d,%d,%d" % [id, posmod(ctx.origin.x, n), ctx.origin.y, posmod(ctx.origin.z, n)]
	for k in spawns.size():
		var s := spawns[k]
		if s == null or s.scene == null: continue
		var uw := _rotated_xz(s.cell.x, s.cell.z, rot)
		var off := corner + Vector3i(uw.x, s.cell.y, uw.y)
		var local := s.offset - Vector3(0.5, 0.0, 0.5) # turn the in-cell offset with the build
		local = Vector3(0.5, 0.0, 0.5) + local.rotated(Vector3.UP, -rot * PI / 2.0)
		ctx.spawn(off, local, s.scene, "%s#%d" % [copy_key, k])


## Flattens the ground under the footprint to just below the build's floor, then slopes
## it back to the natural height over smooth_radius blocks. No randomness, so chunks agree.
func _smooth_terrain(ctx: FeatureContext, corner: Vector3i, rs: Vector3i) -> void:
	var t := ctx.terrain
	var cs := Global.CHUNK_SIZE
	var floor_y := corner.y - 1 # offset of the ground block right under the build
	var band_lo := floor_y - foundation_depth
	var band_hi := floor_y + clear_height
	var water_cap := 0
	if t.water_idx >= 0: water_cap = (BlockRegistry.get_by_idx(t.water_idx) as FluidBlock).capacity

	# Columns of the chunk inside footprint + radius, and the chunk's height band, as offsets.
	var c := ctx.chunk_origin - ctx.origin
	var x0 := maxi(c.x, corner.x - smooth_radius); var x1 := mini(c.x + cs.x, corner.x + rs.x + smooth_radius)
	var z0 := maxi(c.z, corner.z - smooth_radius); var z1 := mini(c.z + cs.z, corner.z + rs.z + smooth_radius)
	var y0 := maxi(c.y, band_lo); var y1 := mini(c.y + cs.y - 1, band_hi)
	if y0 > y1: return

	for ox in range(x0, x1):
		for oz in range(z0, z1):
			var dx := maxi(maxi(corner.x - ox, ox - (corner.x + rs.x - 1)), 0)
			var dz := maxi(maxi(corner.z - oz, oz - (corner.z + rs.z - 1)), 0)
			var d := sqrt(float(dx * dx + dz * dz))
			if d > smooth_radius: continue

			var gx := ctx.origin.x + ox
			var gz := ctx.origin.z + oz
			var col := t.sample_column(gx, gz)
			var h := t.surface_height(gx, gz, col)
			if h < 0: continue
			h -= ctx.origin.y
			var target := roundi(lerpf(floor_y, h, smoothstep(0.0, smooth_radius + 1.0, d)))
			if target == h: continue

			var surface := t.surface_block_of(col.y)
			var filler := t.filler_block_of(col.y)
			var filler_depth := t.biomes[col.y].filler_depth
			for oy in range(y0, y1 + 1):
				var off := Vector3i(ox, oy, oz)
				if oy > target and oy <= h: # cut
					if t.water_idx >= 0 and ctx.origin.y + oy <= t.sea_level:
						ctx.set_block(off, t.water_idx, water_cap)
					else:
						ctx.set_block(off, t.air_idx)
				elif oy == target:
					ctx.set_block(off, surface)
				elif oy < target and oy > h: # fill
					ctx.set_block(off, filler if target - oy <= filler_depth else t.stone_idx)
