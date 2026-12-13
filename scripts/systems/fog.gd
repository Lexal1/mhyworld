class_name Fog extends Node
## Fog colour and distance, including the overcast squeeze and the underwater fog.
## DayNight calls setup() once and update() every frame.

@export var overcast_fog_end := 55.0 ## Fog closes in when overcast. Keep it below the clear value.
## Clouds use the same fog, stretched this many times farther: they're far above, so the plain fog
## distance would hide them even in clear weather. Thick fog (e.g. the fog weather) still swallows them.
@export var cloud_fog_scale := 4.0
## Heavy fog: once the weather's fog (precipitation_amount, 0..1) is thicker than this, the sun, moon
## and stars are hidden and the sky goes nearly one colour (see heavy_fog_flatten on the sky material).
@export_range(0.0, 1.0) var heavy_fog_above := 0.5
const HEAVY_FOG_FADE := 0.1 ## Fades in over this much fog past heavy_fog_above, so it doesn't pop.

@export_group("Underwater")
@export var water_fog_color := Color("2a6f9a") ## Darkened at night.
@export var water_fog_end := 14.0 ## Visibility in blocks.
@export var water_fog_curve := 1.0 ## The land fog uses 3.0. Lower = thicker near you.

var underwater_amount := 0.0 ## 0 = air, 1 = camera under water. PlayerUnderwaterComponent sets this.
var fog_scale := 1.0 ## Set from the graphics preset. Multiplies the land fog distance.
var precipitation_amount := 0.0 ## 0..1, how heavy the rain (etc.) is over the player. Weather sets this.
var precipitation_fog_end := 80.0 ## Fog distance at full precipitation. Weather sets this from the WeatherType.

var _env: Environment
var _sky_mat: ShaderMaterial # the sky shader fades its clouds with the same fog
var _clear_fog_end: float
var _clear_fog_curve: float
var _clear_fog_sky: float


func setup(sky: WorldEnvironment) -> void:
	_env = sky.environment
	if _env.sky != null: _sky_mat = _env.sky.sky_material as ShaderMaterial
	_clear_fog_end = _env.fog_depth_end
	_clear_fog_curve = _env.fog_depth_curve
	_clear_fog_sky = _env.fog_sky_affect


## `horizon` is the sky's horizon colour, so distant terrain fades into the sky.
func update(horizon: Color, daylight: float, overcast: float) -> void:
	var water := water_fog_color.darkened(lerpf(0.85, 0.0, daylight))
	_env.fog_light_color = horizon.lerp(water, underwater_amount)
	var land_end := lerpf(_clear_fog_end, overcast_fog_end, overcast) * fog_scale
	land_end = lerpf(land_end, minf(land_end, precipitation_fog_end * fog_scale), precipitation_amount)
	_env.fog_depth_end = lerpf(land_end, water_fog_end, underwater_amount)
	_env.fog_depth_curve = lerpf(_clear_fog_curve, water_fog_curve, underwater_amount)
	_env.fog_sky_affect = lerpf(_clear_fog_sky, 1.0, underwater_amount)
	if _sky_mat != null:
		_sky_mat.set_shader_parameter("fog_end", _env.fog_depth_end * cloud_fog_scale)
		_sky_mat.set_shader_parameter("fog_curve", _env.fog_depth_curve)
		_sky_mat.set_shader_parameter("heavy_fog",
			smoothstep(heavy_fog_above, heavy_fog_above + HEAVY_FOG_FADE, precipitation_amount))
