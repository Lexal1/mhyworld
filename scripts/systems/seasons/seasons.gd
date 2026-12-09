class_name Seasons extends Node
## Turns DayNight's day count into a season. Each Season lasts one day: midnight to noon is
## early [season], noon to midnight is late [season]. Then the next one in `seasons` starts.
## Provides:
## - climate(biome): the biome's temperature / humidity right now (seasonal shift + yearly shift + a slow wobble).
##   Terrain generation never uses this, only things that react to the weather (Weather's picks).
## - weather_weight(id): the season's chance multiplier for a weather.
## - g_season_tiles: a small texture, built once, holding every block's tiles for every half-season.
##   The block shader (models.gdshader) picks from it using g_season_time, so changing season never
##   remeshes chunks or re-uploads textures. Each block switches at its own moment around the turn.

signal season_changed(season: Season, late: bool)

const FACES := 6 ## Columns of g_season_tiles per half-season: TOP, BOTTOM, NORTH, SOUTH, EAST, WEST (as in Chunk).

@export var day_night: DayNight
@export var seasons: Array[Season] = [] ## In order. The world starts in the first one.

@export_group("Fluctuation")
## How far each biome's temperature / humidity wanders around its seasonal value (-1..1 scale).
@export_range(0.0, 1.0) var fluctuation := 0.15
## Wobbles per in-game day. Higher = the climate changes its mind more often.
@export var fluctuation_speed := 3.0
## Each year (one pass through `seasons`) is shifted warmer or colder by up to this much (-1..1 scale),
## blending smoothly into the next year's.
@export_range(0.0, 1.0) var yearly_variance := 0.12

@export_group("Block textures")
## How far apart blocks switch tiles, in half-seasons (1 = from a quarter of a day before the turn
## to a quarter after). Keep at most 1. 0 = all at once.
@export_range(0.0, 1.0) var texture_spread := 1.0
## Higher = more blocks switch right around the turn, with fewer stragglers. 1 = evenly spread.
@export_range(1.0, 8.0) var texture_bias := 2.5

var current: Season
var late := false

var _noise := FastNoiseLite.new()
var _tiles_texture: ImageTexture
var _index := -1


func _ready() -> void:
	add_to_group("seasons")
	_noise.seed = Global.world_seed + 50
	_noise.frequency = 1.0
	_noise.fractal_octaves = 2
	if seasons.is_empty(): push_warning("Seasons: no seasons set, the climate won't change")
	_build_tiles()
	_update(true)
	LimboConsole.register_command(_cmd_get, "season get", "Get the current season.")
	LimboConsole.register_command(_cmd_set, "season set", "Jump to a season by id (keeps the time of day).")
	LimboConsole.register_command(_cmd_climate, "season climate", "Print the climate of the biome you're standing in.")


func _process(_delta: float) -> void:
	_update(false)


## Days since the world started, counted from midnight (DayNight's `day` ticks at noon).
func elapsed_days() -> float:
	return day_night.day + fposmod(day_night.time - 0.5, 1.0) - 0.5


func _update(force: bool) -> void:
	if seasons.is_empty(): return
	var e := elapsed_days()
	RenderingServer.global_shader_parameter_set(&"g_season_time", fposmod(e * 2.0, seasons.size() * 2.0))
	RenderingServer.global_shader_parameter_set(&"g_season_shape", Vector2(texture_spread, texture_bias))
	var index := posmod(floori(e), seasons.size())
	var is_late := fposmod(e, 1.0) >= 0.5
	if not force and index == _index and is_late == late: return
	_index = index
	current = seasons[index]
	late = is_late
	season_changed.emit(current, late)


## "early spring", "late winter", ...
func describe() -> String:
	if current == null: return "no season"
	return "%s %s" % ["late" if late else "early", current.id]


#region Climate

## Seasonal temperature / humidity offset, blended between neighbouring seasons' midpoints.
func seasonal_offset() -> Vector2:
	if seasons.is_empty(): return Vector2.ZERO
	var s := elapsed_days() - 0.5 # 0 = the first season's midpoint
	var i := floori(s)
	var f := smoothstep(0.0, 1.0, s - i)
	var a := seasons[posmod(i, seasons.size())]
	var b := seasons[posmod(i + 1, seasons.size())]
	return Vector2(lerpf(a.temperature, b.temperature, f), lerpf(a.humidity, b.humidity, f))


## How much warmer (or colder, < 0) this year is, blended between neighbouring years' midpoints.
func yearly_offset() -> float:
	if seasons.is_empty() or yearly_variance <= 0.0: return 0.0
	var y := elapsed_days() / seasons.size() - 0.5 # 0 = the first year's midpoint
	var i := floori(y)
	return lerpf(_year_shift(i), _year_shift(i + 1), smoothstep(0.0, 1.0, y - i))


## -yearly_variance..yearly_variance, the same for a year every time (seeded by the world).
func _year_shift(year: int) -> float:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector2i(Global.world_seed, year))
	return rng.randf_range(-yearly_variance, yearly_variance)


## The biome's climate right now, x = temperature, y = humidity, both -1..1.
func climate(biome: Biome) -> Vector2:
	var base := Vector2(biome.temperature, biome.humidity)
	var t := elapsed_days() * fluctuation_speed
	var lane := float(posmod(hash(biome.id), 997)) * 7.0 # each biome wobbles on its own
	var wobble := Vector2(_noise.get_noise_2d(t, lane), _noise.get_noise_2d(t, lane + 3.5)) * fluctuation
	var c := base + (seasonal_offset() + wobble + Vector2(yearly_offset(), 0.0)) * biome.seasonal_swing
	return c.clamp(Vector2(-1.0, -1.0), Vector2(1.0, 1.0))


## Cloud shadow strength right now (Season.cloud_shadows). Seasons turn at midnight; this crossfades
## over the night around each turn (6pm to 6am), so it's steady all day.
func cloud_shadows() -> float:
	if seasons.is_empty(): return 1.0
	const FADE := 0.25 # days either side of the turn
	var e := elapsed_days()
	var i := floori(e)
	var f := e - i
	var prev := seasons[posmod(i - 1, seasons.size())].cloud_shadows
	var cur := seasons[posmod(i, seasons.size())].cloud_shadows
	var next := seasons[posmod(i + 1, seasons.size())].cloud_shadows
	var v := lerpf(prev, cur, smoothstep(-FADE, FADE, f))
	return lerpf(v, next, smoothstep(1.0 - FADE, 1.0 + FADE, f))


func weather_weight(weather_id: StringName) -> float:
	return current.weather_weight(weather_id) if current != null else 1.0

#endregion


#region Textures

## One row per block; 6 columns (faces) per half-season, in order (early first season, late first season, ...).
## Each texel: rg = the tile to show, ba = the block's own tile. The shader moves the UVs by the difference,
## so blocks without an override are untouched. Built once: never updated, so nothing re-uploads at a turn.
func _build_tiles() -> void:
	var n := BlockRegistry.count()
	var halves := seasons.size() * 2
	if n <= 0 or halves <= 0: return
	var img := Image.create(FACES * halves, n, false, Image.FORMAT_RGBA8)
	for i in n:
		var block := BlockRegistry.get_by_idx(i)
		var own := block.atlas_position
		for h in halves:
			var shown := seasons[h >> 1].texture_for(block.id, h % 2 == 1)
			if shown == null: shown = own
			elif shown != own: # chunks must know about every tile a block can show (see BlockSurfaces)
				BlockSurfaces.add_tiles(i, [shown.TOP, shown.BOTTOM, shown.NORTH, shown.SOUTH, shown.EAST, shown.WEST])
			for f in FACES:
				var a := _face(own, f)
				var b := _face(shown, f)
				img.set_pixel(h * FACES + f, i, Color8(int(b.x), int(b.y), int(a.x), int(a.y)))
	_tiles_texture = ImageTexture.create_from_image(img)
	RenderingServer.global_shader_parameter_set(&"g_season_tiles", _tiles_texture)


static func _face(a: BlockAtlasPosition, f: int) -> Vector2:
	match f:
		0: return a.TOP
		1: return a.BOTTOM
		2: return a.NORTH
		3: return a.SOUTH
		4: return a.EAST
		_: return a.WEST

#endregion


#region Console

func _cmd_get() -> void:
	LimboConsole.info("%s (day %d), year is %+.2f warmer" % [describe(), floori(elapsed_days()), yearly_offset()])


func _cmd_set(id: String) -> void:
	for i in seasons.size():
		if seasons[i].id != StringName(id): continue
		var k := floori(elapsed_days())
		var target := k - posmod(k, seasons.size()) + i
		day_night.set_day(day_night.day + target - k)
		_update(false)
		LimboConsole.info(describe())
		return
	LimboConsole.error("Unknown season. Try: %s" % ", ".join(seasons.map(func(s: Season): return s.id)))


func _cmd_climate() -> void:
	var weather := get_tree().get_first_node_in_group("weather") as Weather
	if weather == null or weather.player == null: return
	var p := weather.player.global_position
	var terrain := TerrainGenerator.for_seed(Global.world_seed)
	var biome := terrain.biomes[terrain.sample_column(floori(p.x), floori(p.z)).y]
	var c := climate(biome)
	LimboConsole.info("%s: temperature %.2f (base %.2f), humidity %.2f (base %.2f)" %
		[biome.id, c.x, biome.temperature, c.y, biome.humidity])

#endregion
