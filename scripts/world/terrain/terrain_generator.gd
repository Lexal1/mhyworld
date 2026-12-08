class_name TerrainGenerator extends RefCounted
## Pure functions of world position. Read-only after _init, so worker threads can share it.

const BIOME_DIR := "res://assets/resources/data/biomes/"
const SEAM := 128
const CLIMATE_GAIN := 1.6        ## Raw noise rarely nears +-1; this spreads biomes out.
const BLEND_SHARPNESS := 12.0    ## Higher = sharper biome borders.
const CAVE_THRESHOLD := 0.4      ## Lower = more caves.
const CAVE_SURFACE_BONUS := 0.35 ## Extra threshold at the surface. Higher = fewer surface caves.
const CAVE_SURFACE_FADE := 12.0  ## Blocks of depth over which the bonus fades to 0.
const LAT_WEIGHT := 0.7          ## 0 = noise only, 1 = perfect latitude stripes.
const VARIATION_FRACTION := 0.05 ## How far (as a fraction of world height) terrain can stray above/below the biome height. Higher = wilder.
const Y_STRETCH := 0.9           ## Under 1 stretches the noise vertically, giving taller cliffs.
const SELECTOR_GAIN := 1.0       ## Higher = sharper switch between the calm and wild noise.
const SEA_LEVEL_FRACTION := 0.2   ## Of world height. Water fills open air at or below this.
const CONTINENT_GAIN := 1.6       ## Spreads the raw noise, like CLIMATE_GAIN.
const SHORE := -0.2                ## Continent noise value at the coast. Higher = more ocean.
const SHORE_WIDTH := 0.3          ## Wider = gentler coasts.
const DEEP_AT := -0.6             ## Noise value where the ocean reaches full depth.
const SHELF_DEPTH_FRACTION := 0.05 ## How far under sea level the floor is at the coast.
const BEACH_HEIGHT := 3           ## Blocks above sea level that still count as beach.
const GRASS_TINT_FREQUENCY := 0.1 ## How fast grass colour drifts. Lower = bigger patches.

static var _cache := {} # seed -> TerrainGenerator

static func for_seed(world_seed: int) -> TerrainGenerator:
	if not _cache.has(world_seed):
		_cache[world_seed] = TerrainGenerator.new(world_seed)
	return _cache[world_seed]

var shape := FastNoiseLite.new()
var temperature := FastNoiseLite.new()
var humidity := FastNoiseLite.new()
var caves := FastNoiseLite.new()
var low := FastNoiseLite.new()
var high := FastNoiseLite.new()
var selector := FastNoiseLite.new()
var continent := FastNoiseLite.new()
var grass_tint := FastNoiseLite.new()
var ocean_idx := -1
var beach_idx := -1
var water_idx := -1
var sea_level := 0

var biomes: Array[Biome] = []
var features: FeaturePlacer
var air_idx := 0
var stone_idx := 0
var _surface_idx := PackedInt32Array()
var _filler_idx := PackedInt32Array()


func _init(world_seed: int) -> void:
	shape.seed = world_seed
	temperature.seed = world_seed + 1
	temperature.frequency = 0.002
	temperature.fractal_octaves = 2
	humidity.seed = world_seed + 2
	humidity.frequency = 0.002
	humidity.fractal_octaves = 2
	caves.seed = world_seed + 3
	caves.frequency = 0.04
	caves.fractal_octaves = 2
	low.seed = world_seed + 4
	low.frequency = 0.02
	low.fractal_octaves = 4
	high.seed = world_seed + 5
	high.frequency = 0.02
	high.fractal_octaves = 4
	selector.seed = world_seed + 6
	selector.frequency = 0.008
	selector.fractal_octaves = 3
	continent.seed = world_seed + 7
	continent.frequency = 0.0015
	continent.fractal_octaves = 3 # HELPPPP!!!! HELP MEEEE!!!! HELP!!!!!!
	grass_tint.seed = world_seed + 8
	grass_tint.frequency = GRASS_TINT_FREQUENCY
	grass_tint.fractal_octaves = 2

	air_idx = BlockRegistry.get_idx_of(&"air")
	water_idx = BlockRegistry.get_idx_of(&"water")
	sea_level = roundi(Global.world_height * SEA_LEVEL_FRACTION)
	stone_idx = BlockRegistry.get_idx_of(&"stone")
	_load_biomes()
	features = FeaturePlacer.new(self, world_seed)


func _load_biomes() -> void:
	for filename in DirAccess.get_files_at(BIOME_DIR):
		var res := load(BIOME_DIR + filename.replace(".remap", ""))
		if res is Biome:
			biomes.push_back(res)
	if biomes.is_empty():
		printerr("No biomes found in %s, using a default" % BIOME_DIR)
		biomes.push_back(Biome.new())
	# Directory order isn't guaranteed; sorting keeps a seed identical on every machine.
	biomes.sort_custom(func(a: Biome, b: Biome): return a.id < b.id)

	for b in biomes:
		_surface_idx.push_back(_resolve(b.surface_block, b.id))
		_filler_idx.push_back(_resolve(b.filler_block, b.id))
	for i in biomes.size():
		if biomes[i].id == &"ocean": ocean_idx = i
		elif biomes[i].id == &"beach": beach_idx = i


func _resolve(block_id: StringName, biome_id: StringName) -> int:
	var idx := BlockRegistry.get_idx_of(block_id)
	if idx < 0:
		printerr("Biome '%s' uses unknown block '%s'" % [biome_id, block_id])
		return stone_idx
	return idx


## 0..1 grass tint at a world column. Wraps like the terrain, so tints match across the seam.
func grass_tint_at(gx: int, gz: int) -> float:
	return clampf(_wrap2(grass_tint, gx, gz) * CLIMATE_GAIN * 0.5 + 0.5, 0.0, 1.0)


#region Wrapping
# Blends the noise with copies shifted by one world width, near the far edges,
# so the value at x=0 matches x=world_size. Same idea as your old code.

func _wrap2(noise: FastNoiseLite, gx: int, gz: int) -> float:
	var n := Global.world_size
	var x := posmod(gx, n)
	var z := posmod(gz, n)
	var tx := smoothstep(n - SEAM, n, x)
	var tz := smoothstep(n - SEAM, n, z)
	var a := noise.get_noise_2d(x, z)
	if tx == 0.0 and tz == 0.0: return a
	var b := noise.get_noise_2d(x - n, z)
	var c := noise.get_noise_2d(x, z - n)
	var d := noise.get_noise_2d(x - n, z - n)
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


func _wrap3(noise: FastNoiseLite, gx: int, gy: float, gz: int) -> float:
	var n := Global.world_size
	var x := posmod(gx, n)
	var z := posmod(gz, n)
	var tx := smoothstep(n - SEAM, n, x)
	var tz := smoothstep(n - SEAM, n, z)
	var a := noise.get_noise_3d(x, gy, z)
	if tx == 0.0 and tz == 0.0: return a
	var b := noise.get_noise_3d(x - n, gy, z)
	var c := noise.get_noise_3d(x, gy, z - n)
	var d := noise.get_noise_3d(x - n, gy, z - n)
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


## Latitude climate for a world Z. x = temperature, y = humidity, both -1..1.
## Period is exactly world_size, so it matches across the wraparound seam.
func _latitude_climate(gz: int) -> Vector2:
	var angle := float(posmod(gz, Global.world_size)) / Global.world_size * TAU
	return Vector2(cos(angle), cos(angle * 3.0))


#endregion


## Returns Vector2i(ground height, dominant biome index) for a world column.
func sample_column(gx: int, gz: int) -> Vector2i:
	var lat := _latitude_climate(gz)
	var t := clampf(lerpf(_wrap2(temperature, gx, gz) * CLIMATE_GAIN, lat.x, LAT_WEIGHT), -1.0, 1.0)
	var hum := clampf(lerpf(_wrap2(humidity, gx, gz) * CLIMATE_GAIN, lat.y, LAT_WEIGHT), -1.0, 1.0)

	# Every biome gets a weight based on how close the climate is to its own.
	# Blending base/amplitude (not picking one biome) makes the borders slope smoothly.
	var base := 0.0
	var amp := 0.0
	var total := 0.0
	var best := 0
	var best_w := -1.0
	for i in biomes.size():
		if i == ocean_idx or i == beach_idx: continue # these come from the height near the sea, not climate
		var b := biomes[i]
		var d2 := Vector2(t - b.temperature, hum - b.humidity).length_squared()
		var w := exp(-d2 * BLEND_SHARPNESS)
		base += b.base_height * w
		amp += b.amplitude * w
		total += w
		if w > best_w:
			best_w = w
			best = i

	base /= total
	amp /= total
	var c := clampf(_wrap2(continent, gx, gz) * CONTINENT_GAIN, -1.0, 1.0)
	if ocean_idx >= 0:
		var ocean := biomes[ocean_idx]
		var shelf := SEA_LEVEL_FRACTION - SHELF_DEPTH_FRACTION
		var floor_base := lerpf(ocean.base_height, shelf, smoothstep(DEEP_AT, SHORE - SHORE_WIDTH, c))
		var land := smoothstep(SHORE - SHORE_WIDTH, SHORE + SHORE_WIDTH, c)
		base = lerpf(floor_base, base, land)
		amp = lerpf(ocean.amplitude, amp, land)

	var h := float(Global.world_height)
	var height := clampi(int((base + _wrap2(shape, gx, gz) * amp) * h), 1, Global.world_height - 1)
	if ocean_idx >= 0 and height <= sea_level: best = ocean_idx
	elif beach_idx >= 0 and height <= sea_level + BEACH_HEIGHT: best = beach_idx # the strip of land along the water
	elif ocean_idx >= 0 and height <= sea_level + 1: best = ocean_idx # no beach biome: keep the shore sandy
	return Vector2i(height, best)


## `column` is the result of sample_column(gx, gz), passed in so a whole column only samples it once.
func block_at(gx: int, gy: int, gz: int, column: Vector2i) -> int:
	var height := column.x # now just the biome's target level, not the real surface
	if not _solid(gx, gy, gz, height):
		return water_idx if water_idx >= 0 and gy <= sea_level else air_idx # open air only, caves stay dry
	var depth := height - gy
	var threshold := CAVE_THRESHOLD + CAVE_SURFACE_BONUS * (1.0 - smoothstep(0.0, CAVE_SURFACE_FADE, depth))
	if _wrap3(caves, gx, gy, gz) > threshold: return air_idx

	var filler := biomes[column.y].filler_depth
	var k := _air_above(gx, gy, gz, height, filler + 1)
	if k == 1: return _surface_idx[column.y]
	if k > 0: return _filler_idx[column.y]
	return stone_idx


func is_solid(gx: int, gy: int, gz: int) -> bool:
	var idx := block_at(gx, gy, gz, sample_column(gx, gz))
	return idx != air_idx and idx != water_idx

func _variation() -> float:
	return Global.world_height * VARIATION_FRACTION


## Two noises, and a third one decides which to use where. That's what makes some areas calm and others chaotic.
func _density(gx: int, gy: int, gz: int, height: int) -> float:
	var y := gy * Y_STRETCH
	var t := clampf(_wrap3(selector, gx, y, gz) * SELECTOR_GAIN + 0.5, 0.0, 1.0)
	var n := lerpf(_wrap3(low, gx, y, gz), _wrap3(high, gx, y, gz), t)
	return n - (gy - height) / _variation()


func _solid(gx: int, gy: int, gz: int, height: int) -> bool:
	var v := _variation()
	if gy > height + v: return false # noise can't reach this high, skip it
	if gy < height - v: return true
	return _density(gx, gy, gz, height) > 0.0


## How many blocks up the first air is (1 = air directly above). 0 if none within `limit`.
func _air_above(gx: int, gy: int, gz: int, height: int, limit: int) -> int:
	for k in range(1, limit + 1):
		if not _solid(gx, gy + k, gz, height): return k
	return 0


## Surface / filler block of a biome, by biome index.
func surface_block_of(biome_idx: int) -> int: return _surface_idx[biome_idx]
func filler_block_of(biome_idx: int) -> int: return _filler_idx[biome_idx]


## Real ground height (topmost non-air block). -1 if the column is empty.
## Pass `col` (from sample_column) if you already have it, to skip sampling twice.
func surface_height(gx: int, gz: int, col := Vector2i(-1, -1)) -> int:
	if col.x < 0: col = sample_column(gx, gz)
	var top := mini(col.x + ceili(_variation()), Global.world_height - 1)
	for y in range(top, -1, -1):
		var idx := block_at(gx, y, gz, col)
		if idx != air_idx and idx != water_idx: return y # land, not the sea surface
	return -1
