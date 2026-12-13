class_name Weather extends Node
## Picks the weather and the wind, and drives the precipitation.
## Weather is local: the sky around the player is split into a grid of WeatherCells, each with its
## own weather, that drift with the wind. Their cloud cover is sent to the shaders as a small map
## (g_weather_map), so a storm can be seen in the distance and its clouds shade only the ground under it.
## What the player feels (cover, rain) is blended from the cells around them, so storms have soft edges.
## What weathers exist, where and when, is data: WeatherType / WeatherTable resources,
## with each Biome pointing at a table (or falling back to default_table).
## Fog and colour grading are NOT done here: DayNight already reacts to cloud cover,
## so we only tell Clouds the cover over the player.

const TYPE_DIR := "res://assets/resources/data/weather/types/" ## Every WeatherType here can be set from the console.
const CLOUD_WIND_SCALE := 0.004 ## Wind (blocks/s) -> cloud drift (noise units/s).
const MAP_REFRESH := 0.1 ## Seconds between cover map uploads (cover changes slowly).
const SHELTER_CHECK := 0.25 ## Seconds between "is there a roof above me?" checks.
const CONTEXT_CHECK := 1.0 ## Seconds between biome / hour checks.
const AUDIO_BUS := &"Weather" ## Its first effect must be a low-pass filter (used to muffle indoors).
const OPEN_CUTOFF_HZ := 20000.0
const SILENT := 0.001

@export var day_night: DayNight
@export var world: World
@export var player: Node3D
@export var precipitation_audio: AudioStreamPlayer ## Plays the current weather's sound. Should be on the Weather bus.
@export var clouds: Clouds
@export var seasons: Seasons ## Shifts biome climates and weather chances over the year. Empty = no seasons.
@export var default_table: WeatherTable ## Used by biomes that have no table of their own.
@export var start_weather: WeatherType ## Empty = pick from the starting biome's table.

@export_group("Timing")
@export var fade_seconds := 30.0 ## How long clouds take to thicken or thin.

@export_group("Cells")
@export var cell_size := 160.0 ## Blocks across one weather cell.
## Cells kept on each side of the player's one (3 = a 7x7 grid). Past the grid, the sky repeats its edge,
## so the grid should reach about as far as the cloud layer is visible.
@export_range(1, 8) var grid_radius := 3
## How much a cell prefers a weather its neighbours already have. Higher = bigger, more connected storms.
@export_range(0.0, 10.0) var coherence := 2.0
## Chance multiplier for a weather that can't follow any neighbour's (its can_follow list is also used
## across space), e.g. rain right beside clear sky instead of having cloudy cells around it.
@export_range(0.0, 1.0) var mismatch_weight := 0.1
## How far (in cells) cell edges are bent, so weather areas are blobs rather than squares.
@export_range(0.0, 1.5) var warp_amount := 0.6
@export var warp_wavelength := 1.3 ## Size (in cells) of the bends. Lower = wigglier edges.

@export_group("Wind")
@export var max_wind := 6.0 ## higher = slower (verify?)
@export var wind_change_seconds := 20.0
@export var wind_transition_seconds := 8.0 ## How long a gust takes to ease to its new value. Keep below wind_change_seconds.

@export_group("Precipitation")
@export var precipitation_height := 14.0 ## How far above the player particles spawn.
@export var intensity_ease := 0.15 ## How fast the strength moves toward its target, per second.
@export var splash_radius := 10.0 ## Splashes appear within this many blocks of the player.
@export var splash_depth := 24.0 ## How far below the player a splash can land.
@export var splash_pool_size := 24 ## One-shot splash instances reused round-robin.
## Rain only falls under clouds that are thick enough to rain (the precipitation's min cover).
## The cloud noise is checked at the player and at 4 points this far (blocks) around them.
@export var overhead_radius := 5.0
@export var overhead_ease := 0.8 ## How fast rain follows the clouds passing overhead, per second.

@export_group("Accumulation")
@export var accumulation_radius := 24.0 ## Accumulating precipitation (snow) builds up within this many blocks of the player.

@export_group("Shelter")
## Blocks above the head checked for a roof, at the player and in a ring around them.
@export var shelter_range := 24
@export var shelter_ring_radius := 3.0
@export var shelter_ease := 1.5 ## How fast muffling follows the shelter amount, per second.
@export var thick_roof_blocks := 10 ## Solid blocks overhead at which the sound is fully gone (deep caves).
@export var muffled_cutoff_hz := 700.0
@export var muffled_volume_db := -8.0

var current: WeatherType ## Weather of the cell the player is in.
var wind := Vector2.ZERO ## Current wind on world X/Z. Other systems can read this.
var intensity := 0.0 ## Precipitation strength over the player, 0..1, blended from nearby cells.
var shelter := 0.0 ## 0 = out in the open, 1 = fully covered. Smoothed.

var _wind_target := Vector2.ZERO
var _wind_from := Vector2.ZERO
var _wind_t := 1.0
var _wind_timer := 0.0
var _sky_mat: ShaderMaterial
var _exposure := 1.0 ## Raw fraction of sampled columns open to the sky.
var _roof_blocks := 0 ## Solid blocks directly above the head, within shelter_range.
var _shelter_timer := 0.0
var _shelter_offsets: Array[Vector2] = []
var _precip_type: WeatherType ## The weather whose precipitation is showing over the player.
var _splash_scene: PackedScene
var _splash_pool: Array[Node3D] = []
var _splash_next := 0
var _splash_debt := 0.0
var _bus := -1
var _lowpass: AudioEffectLowPassFilter
var _terrain: TerrainGenerator
var _cells := {} ## Vector2i -> WeatherCell
var _center := Vector2i.ZERO ## The player's cell.
var _cloud_offset := Vector2.ZERO ## How far the clouds have blown, in sky noise units. Added up, so a wind change never jumps them.
var _drift := Vector2.ZERO ## Same, in blocks: how far the cell grid has blown.
var _cloud_phase := 0.0 ## How far the cloud shapes have morphed. Ours rather than TIME, which wraps every hour.
var _overhead := 0.0 ## Smoothed fraction (0..1) of the sky right above the player that has rain clouds.
var _overhead_target := 0.0
var _overhead_timer := 0.0
var _rain_potential := 0.0 ## Precipitation strength of the cells around the player, before the overhead check.
var _map_image: Image
var _map_texture: ImageTexture
var _map_timer := 0.0
var _precip := {} ## PackedScene -> GPU/CPUParticles3D instance, kept so a fading one can finish.
var _types := {} ## id -> WeatherType
var _accum_debt := 0.0


func _ready() -> void:
	add_to_group("weather")
	_sky_mat = day_night.sky.environment.sky.sky_material as ShaderMaterial
	_terrain = TerrainGenerator.for_seed(Global.world_seed)
	_load_types()
	_shelter_offsets.push_back(Vector2.ZERO)
	for i in 8: _shelter_offsets.push_back(Vector2.from_angle(i * TAU / 8.0) * shelter_ring_radius)
	_setup_audio()
	_setup_cells()
	LimboConsole.register_command(_cmd_set, "weather set", "Set the weather by id (see 'weather list').")
	LimboConsole.register_command(_cmd_list, "weather list", "List the weather ids.")
	LimboConsole.register_command(_cmd_cover, "clouds set", "Set cloud cover around the player instantly (0 = clear, 1 = overcast).")
	LimboConsole.register_command(_cmd_cover, "clouds fade", "Fade cloud cover around the player to a value over some seconds.")


func _process(delta: float) -> void:
	_update_wind(delta)
	_update_cells(delta)
	_update_overhead(delta)
	_update_local()
	_update_shelter(delta)
	_update_precipitation()
	_update_fog()
	_update_splashes(delta)
	_update_accumulation(delta)
	_update_sound()


#region Cells

func _setup_cells() -> void:
	var n := grid_radius * 2 + 1
	_map_image = Image.create(n, n, false, Image.FORMAT_R8)
	_map_texture = ImageTexture.create_from_image(_map_image)
	RenderingServer.global_shader_parameter_set(&"g_weather_map", _map_texture)
	_center = _cell_at(_player_xz())
	_fill_grid()
	if start_weather != null:
		for c in _cells_near_player(): _set_cell_type(c, start_weather, true)
	_update_local()
	_upload_map()


func _player_xz() -> Vector2: return Vector2(player.global_position.x, player.global_position.z)


func _cell_at(xz: Vector2) -> Vector2i: return Vector2i(((xz - _drift) / cell_size).floor())


func _cell_center(c: WeatherCell) -> Vector2: return (Vector2(c.coord) + Vector2(0.5, 0.5)) * cell_size + _drift


## The player's cell and the 8 around it.
func _cells_near_player() -> Array[WeatherCell]:
	var out: Array[WeatherCell] = []
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			out.push_back(_cells[_center + Vector2i(dx, dz)])
	return out


## Drops cells that left the grid and adds the missing ones, already in the middle of their weather.
func _fill_grid() -> void:
	for key: Vector2i in _cells.keys():
		if absi(key.x - _center.x) > grid_radius or absi(key.y - _center.y) > grid_radius: _cells.erase(key)
	# Inside out, so new cells see the neighbours they're meant to match.
	for r in grid_radius + 1:
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dz)) != r: continue
				var key := _center + Vector2i(dx, dz)
				if _cells.has(key): continue
				var c := WeatherCell.new(key)
				c.context_timer = randf() * CONTEXT_CHECK # spread the biome checks over frames
				_refresh_biome(c)
				_cells[key] = c
				var w := _pick(c, false)
				if w != null: _set_cell_type(c, w, true)


func _update_cells(delta: float) -> void:
	# Moves with the sky's clouds, so a storm's clouds and its rain stay together.
	_drift = _cloud_offset * _cloud_size()
	var center := _cell_at(_player_xz())
	var moved := center != _center
	if moved:
		_center = center
		_fill_grid()

	var hour := _hour()
	for c: WeatherCell in _cells.values():
		c.update(delta, intensity_ease)
		if c.context_timer <= 0.0:
			c.context_timer = CONTEXT_CHECK
			_refresh_biome(c)
			# Drifted into a biome, or reached an hour or temperature, where this weather can't happen: move on now.
			if c.type != null and (c.table == null or not c.table.allows(c.type, hour) or c.temperature_scale <= 0.0):
				_change(c, _pick(c, true))
		if c.time_left <= 0.0: _change(c, _pick(c, true))

	_map_timer -= delta
	if moved or _map_timer <= 0.0: _upload_map()
	var n := grid_radius * 2 + 1
	var origin := (Vector2(_center - Vector2i(grid_radius, grid_radius))) * cell_size + _drift
	RenderingServer.global_shader_parameter_set(&"g_weather_rect", Vector4(origin.x, origin.y, cell_size, n))
	RenderingServer.global_shader_parameter_set(&"g_weather_warp",
		Vector4(_drift.x, _drift.y, warp_amount * cell_size, warp_wavelength * cell_size))


func _change(c: WeatherCell, w: WeatherType) -> void:
	if w == null: c.time_left = c.type.min_duration if c.type != null else 60.0 # nothing else allowed, keep it
	else: _set_cell_type(c, w, false)


func _set_cell_type(c: WeatherCell, w: WeatherType, established: bool) -> void:
	c.set_type(w, fade_seconds, established)
	c.temperature_scale = w.temperature_scale(_climate(c.biome).x) if c.biome != null else 1.0


func _upload_map() -> void:
	_map_timer = MAP_REFRESH
	var total := 0.0
	for c: WeatherCell in _cells.values():
		var p := c.coord - _center + Vector2i(grid_radius, grid_radius)
		_map_image.set_pixel(p.x, p.y, Color(c.cover, 0.0, 0.0))
		total += c.cover
	_map_texture.update(_map_image)
	# Seen from space, the planet past the map has no simulated weather: it shows the map's average.
	if _sky_mat != null and not _cells.is_empty():
		_sky_mat.set_shader_parameter("planet_far_cover", total / _cells.size())


## Same as weather_warp() in weather_map.gdshaderinc.
func warp(xz: Vector2) -> Vector2:
	var wl := warp_wavelength * cell_size
	if wl <= 0.0: return xz
	var q := (xz - _drift) / wl
	var w := Vector2(
		sin(q.y + 1.7 * sin(q.x * 0.63)) + 0.5 * sin(q.y * 2.31 + q.x * 1.37),
		sin(q.x + 1.7 * sin(q.y * 0.71)) + 0.5 * sin(q.x * 2.17 - q.y * 1.29))
	return xz + w * (warp_amount * cell_size / 1.5)


## The 4 cells around a world point and how much each counts, as the shaders blend them.
## Returns [Array of WeatherCell (some may be null), PackedFloat32Array of weights].
func _blend(xz: Vector2) -> Array:
	var g := (warp(xz) - _drift) / cell_size - Vector2(0.5, 0.5) # in cell-centre space
	var base := Vector2i(g.floor())
	var f := g - Vector2(base)
	f = f * f * (Vector2(3.0, 3.0) - 2.0 * f) # smoothstep, matches weather_map.gdshaderinc
	var corners: Array[WeatherCell] = [_cells.get(base), _cells.get(base + Vector2i(1, 0)),
		_cells.get(base + Vector2i(0, 1)), _cells.get(base + Vector2i(1, 1))]
	var weights := PackedFloat32Array([(1.0 - f.x) * (1.0 - f.y), f.x * (1.0 - f.y), (1.0 - f.x) * f.y, f.x * f.y])
	return [corners, weights]


func cover_at(xz: Vector2) -> float:
	var b := _blend(xz)
	var cover := 0.0
	for i in 4:
		if b[0][i] != null: cover += b[0][i].cover * b[1][i]
	return cover


## Blends the cells around the player into what they see and feel (same blend as the shaders).
func _update_local() -> void:
	var b := _blend(_player_xz())
	var corners: Array[WeatherCell] = b[0]
	var weights: PackedFloat32Array = b[1]

	var cover := 0.0
	var strongest := 0.0
	_precip_type = null
	for i in 4:
		var c := corners[i]
		if c == null: continue
		cover += c.cover * weights[i]
		if c.precip_type != null and c.intensity * weights[i] > strongest:
			strongest = c.intensity * weights[i]
			_precip_type = c.precip_type
	# Average over the cells that have this precipitation only: how much falls at the edge
	# is decided by the clouds overhead, not by how far into the cell the player is.
	var sum := 0.0
	var total := 0.0
	for i in 4:
		var c := corners[i]
		if c != null and _precip_type != null and c.precip_type == _precip_type:
			sum += c.intensity * weights[i]
			total += weights[i]
	_rain_potential = sum / total if total > 0.0 else 0.0
	# Fog-only weathers don't fall from the clouds, so they skip the overhead check.
	var from_clouds := _precip_type != null and _precip_type.precipitation != null
	# Fog-only weathers have no clouds to soften their edges, so they use the plain blend
	# (fog cells' strength times how much they count here): walking in, it thickens gradually.
	intensity = _rain_potential * _overhead if from_clouds else sum
	clouds.set_cloud_cover(cover)
	var here: WeatherCell = _cells.get(_center)
	current = here.type if here != null else null


## How much of the sky right above the player has clouds thick enough to rain, 0..1.
## Looks at the same cloud pixels the sky draws, straight up (the wind's slant is ignored).
func _measure_overhead() -> float:
	if _precip_type == null or _precip_type.precipitation == null: return 0.0
	var size := _cloud_size()
	var pixels := _sky_float("cloud_pixels", 32.0)
	var softness := _sky_float("cloud_softness", 0.2)
	var min_cover := _precip_type.precipitation_min_cover
	var raining := 0.0
	var spots := [Vector2.ZERO, Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]
	for o: Vector2 in spots:
		var xz := _player_xz() + o * overhead_radius
		var cell := (xz / size * pixels).floor() # the sky's cloud pixel
		var cover := cover_at((cell + Vector2(0.5, 0.5)) / pixels * size)
		var thick := smoothstep(min_cover - 0.1, min_cover, cover)
		if thick <= 0.0: continue
		var plane := cell / pixels - _cloud_offset
		var density := CloudNoise.fbm(Vector3(plane.x, plane.y, _cloud_phase))
		var thr := CloudNoise.threshold(cover)
		var cloud := smoothstep(thr, thr + softness, density) if softness > 0.0 else (1.0 if density >= thr else 0.0)
		raining += cloud * thick
	return raining / spots.size()


func _update_overhead(delta: float) -> void:
	_overhead_timer -= delta
	if _overhead_timer <= 0.0:
		_overhead_timer = SHELTER_CHECK * 0.5
		_overhead_target = _measure_overhead()
	_overhead = move_toward(_overhead, _overhead_target, overhead_ease * delta)


func _sky_float(param: StringName, fallback: float) -> float:
	var v: Variant = _sky_mat.get_shader_parameter(param) if _sky_mat != null else null
	return fallback if v == null else float(v)


func _cloud_size() -> float:
	var v: Variant = _sky_mat.get_shader_parameter("cloud_size") if _sky_mat != null else null
	return 64.0 if v == null else float(v)

#endregion


#region Picking

func _load_types() -> void:
	if not DirAccess.dir_exists_absolute(TYPE_DIR): return
	for filename in DirAccess.get_files_at(TYPE_DIR):
		var res := load(TYPE_DIR + filename.replace(".remap", ""))
		if res is WeatherType: _types[res.id] = res


func _hour() -> float: return day_night.time * 24.0


func _refresh_biome(c: WeatherCell) -> void:
	var xz := _cell_center(c)
	c.biome = _terrain.biomes[_terrain.sample_column(floori(xz.x), floori(xz.y)).y]
	c.table = c.biome.weather if c.biome != null and c.biome.weather != null else default_table
	c.temperature_scale = c.type.temperature_scale(_climate(c.biome).x) if c.type != null and c.biome != null else 1.0


## The biome's temperature / humidity right now (shifted by the season, if there are seasons).
func _climate(biome: Biome) -> Vector2:
	return seasons.climate(biome) if seasons != null else Vector2(biome.temperature, biome.humidity)


## Weighted pick from the cell's table, scaled by the biome's climate right now (WeatherType.climate_weight,
## shifted by the season) and the season's own weather weights, favouring weathers its neighbours have or could follow.
## `follow` respects each weather's can_follow list; if that leaves nothing, it is dropped,
## and if the table still has nothing, returns null (keep the current weather).
func _pick(c: WeatherCell, follow: bool) -> WeatherType:
	var table := c.table
	if table == null: return null
	var options := table.candidates(_hour(), c.type, follow)
	if options.is_empty(): options = table.candidates(_hour(), c.type, false)
	if options.is_empty(): return null

	var weights := PackedFloat32Array()
	var total := 0.0
	for e in options:
		var w := e.weight * _neighbour_affinity(c.coord, e.weather)
		if c.biome != null:
			var climate := _climate(c.biome)
			w *= e.weather.climate_weight(climate.x, climate.y)
		if seasons != null: w *= seasons.weather_weight(e.weather.id)
		weights.push_back(w)
		total += w
	var roll := randf() * total
	for i in options.size():
		roll -= weights[i]
		if roll <= 0.0: return options[i].weather
	return options.back().weather


## Weight multiplier for weather `w` from the 4 neighbouring cells: more for each that already has it,
## and mismatch_weight if none has it or a weather it can follow (so storms are ringed by cloudy cells).
func _neighbour_affinity(coord: Vector2i, w: WeatherType) -> float:
	var same := 0
	var known := 0
	var fits := false
	for o: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var c: WeatherCell = _cells.get(coord + o)
		if c == null or c.type == null: continue
		known += 1
		if c.type == w: same += 1
		if c.type == w or w.can_follow.is_empty() or w.can_follow.has(c.type.id): fits = true
	var base := 1.0 if fits or known == 0 else mismatch_weight
	return base + coherence * same / 4.0


## Sets the weather of the cells around the player (used by the console).
func set_local_weather(w: WeatherType) -> void:
	for c in _cells_near_player(): _set_cell_type(c, w, false)


func _cmd_set(id: String) -> void:
	if not _types.has(StringName(id)):
		LimboConsole.error("Unknown weather. Try: %s" % ", ".join(_types.keys()))
		return
	set_local_weather(_types[StringName(id)])


func _cmd_list() -> void:
	LimboConsole.info(", ".join(_types.keys()))


func _cmd_cover(value: float, seconds: float = 0.0) -> void:
	for c in _cells_near_player(): c.set_cover(value, seconds)

#endregion


#region Wind

func _update_wind(delta: float) -> void:
	_wind_timer -= delta
	if _wind_timer <= 0.0:
		_wind_timer = wind_change_seconds
		_wind_from = wind # start the ease from wherever the wind is right now
		_wind_target = Vector2.from_angle(randf() * TAU) * randf() * max_wind
		_wind_t = 0.0

	_wind_t = minf(_wind_t + delta / wind_transition_seconds, 1.0)
	wind = _wind_from.lerp(_wind_target, smoothstep(0.0, 1.0, _wind_t))
	_cloud_offset += wind * CLOUD_WIND_SCALE * delta
	_cloud_phase += _sky_float("cloud_evolve", 0.03) * delta
	if _sky_mat != null:
		_sky_mat.set_shader_parameter("cloud_offset", _cloud_offset)
		_sky_mat.set_shader_parameter("cloud_phase", _cloud_phase)

#endregion


#region Precipitation

func _update_precipitation() -> void:
	var active: PackedScene = _precip_type.precipitation if _precip_type != null else null
	if active != null and not _precip.has(active): _spawn_precipitation(active)

	# Roofs stop the drops themselves (the rain scene's particle collision); this only turns
	# them off when no sky is visible at all, e.g. underground.
	var falling := active != null and intensity > SILENT and _exposure > 0.0 and day_night.space_amount < 0.3
	var pos := player.global_position + Vector3(0.0, precipitation_height, 0.0)
	for scene: PackedScene in _precip:
		var p: Node3D = _precip[scene]
		var mine := scene == active
		p.set("emitting", falling and mine)
		if mine and "amount_ratio" in p: p.set("amount_ratio", intensity)
		var push := wind * _precip_type.wind_influence if mine else Vector2.ZERO
		var tilt := wind * _precip_type.wind_tilt if mine else Vector2.ZERO
		var upwind := Vector3.ZERO
		if p.has_meta(&"base_gravity"):
			var g: Vector3 = p.get_meta(&"base_gravity")
			_set_gravity(p, Vector3(g.x + push.x, g.y, g.z + push.y))
		if p.has_meta(&"base_velocity"):
			# Slant the starting velocity with the wind; spawn upwind by the drift so drops still land around the player.
			var v: Vector3 = p.get_meta(&"base_velocity") + Vector3(tilt.x, 0.0, tilt.y)
			_set_direction(p, v.normalized())
			if v.y < -0.01:
				var fall_time := precipitation_height / -v.y
				upwind = -Vector3(v.x, 0.0, v.z) * fall_time
		p.global_position = pos + upwind


func _spawn_precipitation(scene: PackedScene) -> void:
	var p := scene.instantiate() as Node3D
	if p == null:
		push_warning("Weather: precipitation scene of '%s' isn't a Node3D" % _precip_type.id)
		return
	p.top_level = true # position is set in world space every frame
	var gpu := p as GPUParticles3D
	if gpu != null and gpu.process_material is ParticleProcessMaterial:
		gpu.process_material = gpu.process_material.duplicate() # gravity is changed per instance
		var mat := gpu.process_material as ParticleProcessMaterial
		p.set_meta(&"base_gravity", mat.gravity)
		p.set_meta(&"base_velocity", mat.direction.normalized() * mat.initial_velocity_min)
	elif p is CPUParticles3D:
		var cpu := p as CPUParticles3D
		p.set_meta(&"base_gravity", cpu.gravity)
		p.set_meta(&"base_velocity", cpu.direction.normalized() * cpu.initial_velocity_min)
	add_child(p)
	_precip[scene] = p


func _set_gravity(p: Node3D, g: Vector3) -> void:
	var gpu := p as GPUParticles3D
	if gpu != null: (gpu.process_material as ParticleProcessMaterial).gravity = g
	else: p.set("gravity", g)


func _set_direction(p: Node3D, d: Vector3) -> void:
	var gpu := p as GPUParticles3D
	if gpu != null: (gpu.process_material as ParticleProcessMaterial).direction = d
	else: p.set("direction", d)


## The fog closes in as the precipitation over the player gets heavier.
func _update_fog() -> void:
	var fog := day_night.fog
	if fog == null: return
	if _precip_type != null and _precip_type.fog_end > 0.0:
		fog.precipitation_fog_end = _precip_type.fog_end
		fog.precipitation_amount = intensity
	else:
		fog.precipitation_amount = 0.0

#endregion


#region Splashes

func _update_splashes(delta: float) -> void:
	# The pool is kept when the rain stops, so walking in and out of a storm's edge doesn't rebuild it.
	if _precip_type != null and _precip_type.splash != _splash_scene: _build_splash_pool(_precip_type.splash)
	if _precip_type == null or _splash_pool.is_empty() or day_night.space_amount >= 0.3:
		_splash_debt = 0.0
		return
	_splash_debt += _precip_type.splashes_per_second * intensity * delta
	var budget := _splash_pool.size() # never restart more than the whole pool in one frame
	while _splash_debt >= 1.0 and budget > 0:
		_splash_debt -= 1.0
		budget -= 1
		_try_splash()
	_splash_debt = minf(_splash_debt, 1.0)


func _build_splash_pool(scene: PackedScene) -> void:
	for p in _splash_pool: p.queue_free()
	_splash_pool.clear()
	_splash_scene = scene
	if scene == null: return
	for i in splash_pool_size:
		var p := scene.instantiate() as Node3D
		if p == null or not p.has_method("restart"):
			push_warning("Weather: splash scene must be a particles node")
			if p != null: p.free()
			return
		p.top_level = true
		add_child(p)
		_splash_pool.push_back(p)


## Splash on the highest surface (solid block or fluid) in a random nearby column, if rain can reach it.
func _try_splash() -> void:
	var r := splash_radius * sqrt(randf())
	var off := Vector2.from_angle(randf() * TAU) * r
	var top := player.global_position.y + precipitation_height
	var x := player.global_position.x + off.x
	var z := player.global_position.z + off.y
	var y := floorf(top)
	var bottom := player.global_position.y - splash_depth
	var first := true
	while y > bottom:
		var b := world.get_block_at(Vector3(x, y, z))
		if b == null: return # chunk busy or not loaded
		var fluid := b is FluidBlock
		if b.solid or fluid:
			if first: return # the rain starts inside something, nothing falls here
			var surface := y + 1.0
			if fluid:
				var fill := world.fluid_fill_at(Vector3(x, y, z))
				if fill <= 0.0: fill = 1.0
				surface = y + fill
			var p := _splash_pool[_splash_next]
			_splash_next = (_splash_next + 1) % _splash_pool.size()
			p.global_position = Vector3(x, surface + 0.02, z)
			p.call("restart")
			return
		first = false
		y -= 1.0

#endregion


#region Accumulation

## Precipitation like snow builds up as its fluid on open ground around the player.
func _update_accumulation(delta: float) -> void:
	if _precip_type == null or _precip_type.accumulates == &"" or day_night.space_amount >= 0.3:
		_accum_debt = 0.0
		return
	var fluid_idx := BlockRegistry.get_idx_of(_precip_type.accumulates)
	if fluid_idx < 0 or not BlockRegistry.get_by_idx(fluid_idx) is FluidBlock: return
	_accum_debt += _precip_type.accumulation_per_second * intensity * delta
	var budget := 16 # never more than this many columns in one frame
	while _accum_debt >= 1.0 and budget > 0:
		_accum_debt -= 1.0
		budget -= 1
		_try_accumulate(fluid_idx)
	_accum_debt = minf(_accum_debt, 1.0)


## Adds one unit on the highest surface in a random nearby column, if the sky is open above it.
## Lands on solid blocks and on itself; anything else (water, plants) gets nothing.
func _try_accumulate(fluid_idx: int) -> void:
	var off := Vector2.from_angle(randf() * TAU) * accumulation_radius * sqrt(randf())
	var x := player.global_position.x + off.x
	var z := player.global_position.z + off.y
	var y := floorf(player.global_position.y + precipitation_height)
	var bottom := player.global_position.y - splash_depth
	var first := true
	while y > bottom:
		var b := world.get_block_at(Vector3(x, y, z))
		if b == null: return # chunk busy or not loaded
		if b.id != &"air":
			if first: return # starts inside something, nothing falls here
			var cell := Vector3i(floori(x), int(y), floori(z))
			if b == BlockRegistry.get_by_idx(fluid_idx):
				if world.add_fluid(cell, fluid_idx, 1) == 0: world.add_fluid(cell + Vector3i.UP, fluid_idx, 1) # full: start the next layer
			elif b.solid and b.render_cube:
				world.add_fluid(cell + Vector3i.UP, fluid_idx, 1)
			return
		first = false
		y -= 1.0

#endregion


#region Shelter & sound

## Samples columns above the head (one at the player, a ring around) against the voxel data.
## The centre counts double, so standing right under a roof matters most.
func _update_shelter(delta: float) -> void:
	_shelter_timer -= delta
	if _shelter_timer <= 0.0:
		_shelter_timer = SHELTER_CHECK
		_measure_shelter()
	shelter = move_toward(shelter, 1.0 - _exposure, shelter_ease * delta)


func _measure_shelter() -> void:
	var head := player.global_position + Vector3.UP * 1.6
	var open := 0.0
	var known := 0.0
	for i in _shelter_offsets.size():
		var o := _shelter_offsets[i]
		var weight := 2.0 if i == 0 else 1.0
		var solid := _solid_above(head + Vector3(o.x, 0.0, o.y), i == 0)
		if solid < 0: continue # chunk busy, skip this column
		known += weight
		if solid == 0: open += weight
		if i == 0: _roof_blocks = solid
	if known > 0.0: _exposure = open / known # nothing known: keep the last value


## Solid blocks above `from` within shelter_range, or -1 if a chunk was busy.
## Stops at the first one unless `count_all`.
func _solid_above(from: Vector3, count_all: bool) -> int:
	var n := 0
	for k in shelter_range:
		var b := world.get_block_at(from + Vector3.UP * k)
		if b == null: return -1
		if b.solid:
			n += 1
			if not count_all: return n
	return n


func _setup_audio() -> void:
	_bus = AudioServer.get_bus_index(AUDIO_BUS)
	if _bus >= 0 and AudioServer.get_bus_effect_count(_bus) > 0:
		_lowpass = AudioServer.get_bus_effect(_bus, 0) as AudioEffectLowPassFilter
	if _lowpass == null: push_warning("Weather: no low-pass filter on the '%s' bus, indoor muffling is off" % AUDIO_BUS)
	if precipitation_audio != null:
		# Keeps playing even if a stream wasn't imported as looping.
		precipitation_audio.finished.connect(func():
			if precipitation_audio.stream != null and intensity > SILENT: precipitation_audio.play())


func _update_sound() -> void:
	if precipitation_audio == null: return
	var stream: AudioStream = _precip_type.sound if _precip_type != null else null
	var level := intensity * (1.0 - clampf(float(_roof_blocks) / maxf(thick_roof_blocks, 1), 0.0, 1.0))
	if stream == null or level <= SILENT:
		if precipitation_audio.playing: precipitation_audio.stop()
		return
	if precipitation_audio.stream != stream:
		precipitation_audio.stream = stream
		precipitation_audio.play()
	elif not precipitation_audio.playing:
		precipitation_audio.play()
	precipitation_audio.volume_db = _precip_type.sound_volume_db + linear_to_db(level) + muffled_volume_db * shelter
	if _lowpass != null:
		# Ease the cutoff on a log scale so the muffling sounds even.
		_lowpass.cutoff_hz = exp(lerpf(log(OPEN_CUTOFF_HZ), log(muffled_cutoff_hz), shelter))

#endregion



## True while precipitation is falling over the player.
func is_precipitating() -> bool:
	return _precip_type != null and _precip_type.precipitation != null and intensity > SILENT


## Wind as a vector with length 0..1, on world X/Z.
func wind_normalized() -> Vector2:
	return wind / max_wind
