class_name Weather extends Node
## Picks the weather and the wind, and draws the rain.
## Clouds, fog and colour grading are NOT done here: DayNight already reacts to cloud cover,
## so we only tell it what cover we want.

enum State { CLEAR, CLOUDY, RAIN }

const COVER := { ## Cloud cover range each state fades to (0 = clear, 1 = overcast).
	State.CLEAR: Vector2(0.1, 0.35),
	State.CLOUDY: Vector2(0.5, 0.7),
	State.RAIN: Vector2(0.85, 1.0),
}
const RAIN_MIN_COVER := 0.7 ## Rain only starts once the clouds have thickened this much.
const CLOUD_WIND_SCALE := 0.004 ## Wind (blocks/s) -> sky shader cloud drift.
const SHELTER_CHECK := 0.25 ## Seconds between "is there a roof above me?" checks.
const SHELTER_RANGE := 40.0

@export var day_night: DayNight
@export var player: Node3D
@export var clouds: Clouds
@export var start_state := State.CLEAR

@export_group("Timing")
@export var min_duration := 120.0 ## Seconds a state lasts, picked randomly in this range.
@export var max_duration := 300.0
@export var fade_seconds := 30.0 ## How long clouds take to thicken or thin.

@export_group("Wind")
@export var max_wind := 6.0 ## higher = slower (verify?)
@export var wind_change_seconds := 20.0
@export var wind_transition_seconds := 8.0 ## How long a gust takes to ease to its new value. Keep below wind_change_seconds.

@export_group("Rain")
@export var rain_height := 14.0 ## How far above the player drops spawn.
@export var rain_area := 24.0 ## Width of the square of sky above the player that rains.
@export var rain_speed := 20.0
@export var rain_amount := 500

var state := State.CLEAR
var wind := Vector2.ZERO ## Current wind on world X/Z. Other systems can read this.

var _wind_target := Vector2.ZERO
var _wind_from := Vector2.ZERO
var _wind_t := 1.0
var _wind_timer := 0.0
var _time_left := 0.0
var _rain: CPUParticles3D
var _sky_mat: ShaderMaterial
var _sheltered := false
var _shelter_timer := 0.0


func _ready() -> void:
	add_to_group("weather")
	_sky_mat = day_night.sky.environment.sky.sky_material as ShaderMaterial
	_build_rain()
	_set_state(start_state)
	LimboConsole.register_command(_cmd_set, "weather set", "Set the weather: clear, cloudy or rain.")


func _process(delta: float) -> void:
	_time_left -= delta
	if _time_left <= 0.0: _set_state(_next_state())

	_update_wind(delta)

	_rain.global_position = player.global_position + Vector3(0.0, rain_height, 0.0)
	_rain.gravity = Vector3(wind.x, -4.0, wind.y)
	_rain.emitting = is_raining() and not _sheltered and day_night.space_amount < 0.3

func _physics_process(delta: float) -> void:
	# Ray queries are only safe in the physics step, so the roof check lives here.
	_shelter_timer -= delta
	if _shelter_timer > 0.0: return
	_shelter_timer = SHELTER_CHECK
	var from := player.global_position + Vector3.UP
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.UP * SHELTER_RANGE)
	query.exclude = [player.get_rid()]
	_sheltered = not player.get_world_3d().direct_space_state.intersect_ray(query).is_empty()


#region State

func _set_state(s: State) -> void:
	state = s
	_time_left = randf_range(min_duration, max_duration)
	var range: Vector2 = COVER[s]
	clouds.fade_cloud_cover(randf_range(range.x, range.y), fade_seconds)


func _next_state() -> State:
	match state:
		State.CLEAR: return State.CLOUDY
		State.CLOUDY: return State.RAIN if randf() < 0.5 else State.CLEAR
	return State.CLOUDY # rain always clears up through cloudy first


func _cmd_set(state_name: String) -> void:
	var i := State.keys().find(state_name.to_upper())
	if i < 0:
		LimboConsole.error("Use clear, cloudy or rain.")
		return
	_set_state(i)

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


#region Rain visuals

func _build_rain() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.7, 0.8, 1.0, 0.5)
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y # faces you, stays upright
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.03, 0.7)
	mesh.material = mat

	_rain = CPUParticles3D.new()
	_rain.mesh = mesh
	_rain.amount = rain_amount
	_rain.lifetime = (rain_height + 2.0) / rain_speed
	_rain.local_coords = false # drops stay in the world when you walk
	_rain.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_rain.emission_box_extents = Vector3(rain_area * 0.5, 0.5, rain_area * 0.5)
	_rain.direction = Vector3.DOWN
	_rain.spread = 0.0
	_rain.initial_velocity_min = rain_speed
	_rain.initial_velocity_max = rain_speed
	_rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rain.emitting = false
	_rain.top_level = true # position is set in world space every frame
	add_child(_rain)

#endregion

## True while it is actually raining (not just a rain state with clouds still building).
func is_raining() -> bool:
	return state == State.RAIN and clouds.cloud_cover >= RAIN_MIN_COVER


## Wind as a vector with length 0..1, on world X/Z.
func wind_normalized() -> Vector2:
	return wind / max_wind
