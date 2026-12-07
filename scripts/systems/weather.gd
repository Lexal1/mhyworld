class_name Weather extends Node
## Picks the weather and the wind, and drives the precipitation.
## What weathers exist, where and when, is data: WeatherType / WeatherTable resources,
## with each Biome pointing at a table (or falling back to default_table).
## Clouds, fog and colour grading are NOT done here: DayNight already reacts to cloud cover,
## so we only tell it what cover we want.

const TYPE_DIR := "res://assets/resources/data/weather/types/" ## Every WeatherType here can be set from the console.
const CLOUD_WIND_SCALE := 0.004 ## Wind (blocks/s) -> sky shader cloud drift.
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
@export var default_table: WeatherTable ## Used by biomes that have no table of their own.
@export var start_weather: WeatherType ## Empty = pick from the starting biome's table.

@export_group("Timing")
@export var fade_seconds := 30.0 ## How long clouds take to thicken or thin.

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

@export_group("Shelter")
## Blocks above the head checked for a roof, at the player and in a ring around them.
@export var shelter_range := 24
@export var shelter_ring_radius := 3.0
@export var shelter_ease := 1.5 ## How fast muffling follows the shelter amount, per second.
@export var thick_roof_blocks := 10 ## Solid blocks overhead at which the sound is fully gone (deep caves).
@export var muffled_cutoff_hz := 700.0
@export var muffled_volume_db := -8.0

var current: WeatherType
var wind := Vector2.ZERO ## Current wind on world X/Z. Other systems can read this.
var intensity := 0.0 ## Current precipitation strength, 0..1. Eases in and out.
var shelter := 0.0 ## 0 = out in the open, 1 = fully covered. Smoothed.

var _wind_target := Vector2.ZERO
var _wind_from := Vector2.ZERO
var _wind_t := 1.0
var _wind_timer := 0.0
var _time_left := 0.0
var _sky_mat: ShaderMaterial
var _exposure := 1.0 ## Raw fraction of sampled columns open to the sky.
var _roof_blocks := 0 ## Solid blocks directly above the head, within shelter_range.
var _shelter_timer := 0.0
var _shelter_offsets: Array[Vector2] = []
var _intensity_target := 0.0
var _intensity_timer := 0.0
var _precip_type: WeatherType ## The weather whose precipitation is showing; stays while it fades out.
var _splash_scene: PackedScene
var _splash_pool: Array[Node3D] = []
var _splash_next := 0
var _splash_debt := 0.0
var _bus := -1
var _lowpass: AudioEffectLowPassFilter
var _context_timer := 0.0
var _terrain: TerrainGenerator
var _biome: Biome
var _precip := {} ## PackedScene -> GPU/CPUParticles3D instance, kept so a fading one can finish.
var _types := {} ## id -> WeatherType


func _ready() -> void:
	add_to_group("weather")
	_sky_mat = day_night.sky.environment.sky.sky_material as ShaderMaterial
	_terrain = TerrainGenerator.for_seed(Global.world_seed)
	_load_types()
	_shelter_offsets.push_back(Vector2.ZERO)
	for i in 8: _shelter_offsets.push_back(Vector2.from_angle(i * TAU / 8.0) * shelter_ring_radius)
	_setup_audio()
	_biome = _biome_here()
	_set_weather(start_weather if start_weather != null else _pick(false))
	LimboConsole.register_command(_cmd_set, "weather set", "Set the weather by id (see 'weather list').")
	LimboConsole.register_command(_cmd_list, "weather list", "List the weather ids.")


func _process(delta: float) -> void:
	_time_left -= delta
	if _time_left <= 0.0: _set_weather(_pick(true))

	_context_timer -= delta
	if _context_timer <= 0.0:
		_context_timer = CONTEXT_CHECK
		_biome = _biome_here()
		# Walked into a biome, or reached an hour, where this weather can't happen: move on now.
		if current != null and not _table().allows(current, _hour()):
			_set_weather(_pick(true))

	_update_wind(delta)
	_update_shelter(delta)
	_update_intensity(delta)
	_update_precipitation()
	_update_splashes(delta)
	_update_sound()


#region Picking

func _load_types() -> void:
	if not DirAccess.dir_exists_absolute(TYPE_DIR): return
	for filename in DirAccess.get_files_at(TYPE_DIR):
		var res := load(TYPE_DIR + filename.replace(".remap", ""))
		if res is WeatherType: _types[res.id] = res


func _hour() -> float: return day_night.time * 24.0


func _biome_here() -> Biome:
	var idx := _terrain.sample_column(floori(player.global_position.x), floori(player.global_position.z)).y
	return _terrain.biomes[idx]


func _table() -> WeatherTable:
	if _biome != null and _biome.weather != null: return _biome.weather
	return default_table


## Weighted pick from the current table. `follow` respects each weather's can_follow list;
## if that leaves nothing, it is dropped, and if the table still has nothing the weather stays.
func _pick(follow: bool) -> WeatherType:
	var table := _table()
	if table == null: return current
	var options := table.candidates(_hour(), current, follow)
	if options.is_empty(): options = table.candidates(_hour(), current, false)
	if options.is_empty(): return current

	var total := 0.0
	for e in options: total += e.weight
	var roll := randf() * total
	for e in options:
		roll -= e.weight
		if roll <= 0.0: return e.weather
	return options.back().weather


func _set_weather(w: WeatherType) -> void:
	if w == null: return
	current = w
	_time_left = randf_range(w.min_duration, w.max_duration)
	_intensity_timer = 0.0 # pick a fresh strength for the new weather
	clouds.fade_cloud_cover(randf_range(w.cover.x, w.cover.y), fade_seconds)


func _cmd_set(id: String) -> void:
	if not _types.has(StringName(id)):
		LimboConsole.error("Unknown weather. Try: %s" % ", ".join(_types.keys()))
		return
	_set_weather(_types[StringName(id)])


func _cmd_list() -> void:
	LimboConsole.info(", ".join(_types.keys()))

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
	if _sky_mat != null:
		_sky_mat.set_shader_parameter("cloud_wind", wind * CLOUD_WIND_SCALE)

#endregion


#region Precipitation

func _update_intensity(delta: float) -> void:
	var target := 0.0
	if is_precipitating():
		_precip_type = current
		_intensity_timer -= delta
		if _intensity_timer <= 0.0:
			_intensity_timer = randf_range(current.intensity_change_seconds.x, current.intensity_change_seconds.y)
			_intensity_target = clampf(randf_range(current.intensity.x, current.intensity.y), 0.0, 1.0)
		target = _intensity_target
	intensity = move_toward(intensity, target, intensity_ease * delta)
	if intensity <= 0.0 and not is_precipitating(): _precip_type = null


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
		p.global_position = pos
		p.set("emitting", falling and mine)
		if mine and "amount_ratio" in p: p.set("amount_ratio", intensity)
		if p.has_meta(&"base_gravity"):
			var g: Vector3 = p.get_meta(&"base_gravity")
			var push := wind * _precip_type.wind_influence if mine else Vector2.ZERO
			_set_gravity(p, Vector3(g.x + push.x, g.y, g.z + push.y))


func _spawn_precipitation(scene: PackedScene) -> void:
	var p := scene.instantiate() as Node3D
	if p == null:
		push_warning("Weather: precipitation scene of '%s' isn't a Node3D" % _precip_type.id)
		return
	p.top_level = true # position is set in world space every frame
	var gpu := p as GPUParticles3D
	if gpu != null and gpu.process_material is ParticleProcessMaterial:
		gpu.process_material = gpu.process_material.duplicate() # gravity is changed per instance
		p.set_meta(&"base_gravity", (gpu.process_material as ParticleProcessMaterial).gravity)
	elif p is CPUParticles3D:
		p.set_meta(&"base_gravity", (p as CPUParticles3D).gravity)
	add_child(p)
	_precip[scene] = p


func _set_gravity(p: Node3D, g: Vector3) -> void:
	var gpu := p as GPUParticles3D
	if gpu != null: (gpu.process_material as ParticleProcessMaterial).gravity = g
	else: p.set("gravity", g)

#endregion


#region Splashes

func _update_splashes(delta: float) -> void:
	var scene: PackedScene = _precip_type.splash if _precip_type != null else null
	if scene != _splash_scene: _build_splash_pool(scene)
	if _splash_pool.is_empty() or day_night.space_amount >= 0.3:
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



## True while precipitation is actually falling (not just a wet weather with clouds still building).
func is_precipitating() -> bool:
	return current != null and current.precipitation != null \
		and clouds.cloud_cover >= current.precipitation_min_cover


## Wind as a vector with length 0..1, on world X/Z.
func wind_normalized() -> Vector2:
	return wind / max_wind
