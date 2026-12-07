class_name Weather extends Node
## Picks the weather and the wind, and drives the precipitation.
## What weathers exist, where and when, is data: WeatherType / WeatherTable resources,
## with each Biome pointing at a table (or falling back to default_table).
## Clouds, fog and colour grading are NOT done here: DayNight already reacts to cloud cover,
## so we only tell it what cover we want.

const TYPE_DIR := "res://assets/resources/weather/types/" ## Every WeatherType here can be set from the console.
const CLOUD_WIND_SCALE := 0.004 ## Wind (blocks/s) -> sky shader cloud drift.
const SHELTER_CHECK := 0.25 ## Seconds between "is there a roof above me?" checks.
const SHELTER_RANGE := 40.0
const CONTEXT_CHECK := 1.0 ## Seconds between biome / hour checks.

@export var day_night: DayNight
@export var player: Node3D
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

var current: WeatherType
var wind := Vector2.ZERO ## Current wind on world X/Z. Other systems can read this.

var _wind_target := Vector2.ZERO
var _wind_from := Vector2.ZERO
var _wind_t := 1.0
var _wind_timer := 0.0
var _time_left := 0.0
var _sky_mat: ShaderMaterial
var _sheltered := false
var _shelter_timer := 0.0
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
	_update_precipitation()


func _physics_process(delta: float) -> void:
	# Ray queries are only safe in the physics step, so the roof check lives here.
	_shelter_timer -= delta
	if _shelter_timer > 0.0: return
	_shelter_timer = SHELTER_CHECK
	var from := player.global_position + Vector3.UP
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.UP * SHELTER_RANGE)
	query.exclude = [player.get_rid()]
	_sheltered = not player.get_world_3d().direct_space_state.intersect_ray(query).is_empty()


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

func _update_precipitation() -> void:
	var active: PackedScene = current.precipitation if is_precipitating() else null
	if active != null and not _precip.has(active): _spawn_precipitation(active)

	var falling := active != null and not _sheltered and day_night.space_amount < 0.3
	var pos := player.global_position + Vector3(0.0, precipitation_height, 0.0)
	for scene: PackedScene in _precip:
		var p: Node3D = _precip[scene]
		p.global_position = pos
		p.set("emitting", falling and scene == active)
		if p.has_meta(&"base_gravity"):
			var g: Vector3 = p.get_meta(&"base_gravity")
			var push := wind * current.wind_influence if scene == active else Vector2.ZERO
			p.set("gravity", Vector3(g.x + push.x, g.y, g.z + push.y))


func _spawn_precipitation(scene: PackedScene) -> void:
	var p := scene.instantiate() as Node3D
	if p == null:
		push_warning("Weather: precipitation scene of '%s' isn't a Node3D" % current.id)
		return
	p.top_level = true # position is set in world space every frame
	if p is CPUParticles3D: p.set_meta(&"base_gravity", p.get("gravity"))
	add_child(p)
	_precip[scene] = p

#endregion


## True while precipitation is actually falling (not just a wet weather with clouds still building).
func is_precipitating() -> bool:
	return current != null and current.precipitation != null \
		and clouds.cloud_cover >= current.precipitation_min_cover


## Wind as a vector with length 0..1, on world X/Z.
func wind_normalized() -> Vector2:
	return wind / max_wind
