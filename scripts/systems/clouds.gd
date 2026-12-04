class_name Clouds extends Node
## Cloud cover, the overcast colour grading and cloud shadows.
## DayNight calls setup() once and update() every frame.

@export_range(0.0, 1.0) var cloud_cover := 0.5 ## 0 = clear, 1 = overcast. A weather system sets this.

@export_group("Overcast look") ## Blended in as cloud cover passes 0.6. "Clear" values come from the environment resource.
@export_range(0.0, 2.0) var overcast_saturation := 0.7
@export_range(0.0, 2.0) var overcast_brightness := 0.92
@export_range(0.0, 2.0) var overcast_contrast := 1.0 ## Flatter light, so lower than the clear value.

var shadows_enabled := true ## DayNight sets this from the graphics preset.

var _env: Environment
var _sky_mat: ShaderMaterial
var _tween: Tween
var _clear_saturation: float
var _clear_brightness: float
var _clear_contrast: float


## Called by DayNight (children's _ready runs first, so the environment isn't known there).
func setup(sky: WorldEnvironment, sky_mat: ShaderMaterial) -> void:
	_env = sky.environment
	_sky_mat = sky_mat
	_clear_saturation = _env.adjustment_saturation
	_clear_brightness = _env.adjustment_brightness
	_clear_contrast = _env.adjustment_contrast

	LimboConsole.register_command(
		func(p_cover: float): set_cloud_cover(p_cover),
		"clouds set", "Set cloud cover instantly (0 = clear, 1 = overcast).")
	LimboConsole.register_command(
		func(p_cover: float, p_seconds: float): fade_cloud_cover(p_cover, p_seconds),
		"clouds fade", "Fade cloud cover to a value over some seconds.")


## 0..1, same curve the sky shader uses for dark clouds. Fog and DayNight read this too.
func overcast() -> float:
	return smoothstep(0.6, 1.0, cloud_cover)


func set_cloud_cover(value: float) -> void:
	if _tween != null: _tween.kill()
	cloud_cover = clampf(value, 0.0, 1.0)


func fade_cloud_cover(value: float, seconds: float = 30.0) -> void:
	if _tween != null: _tween.kill()
	_tween = create_tween()
	_tween.tween_property(self, "cloud_cover", clampf(value, 0.0, 1.0), seconds)


func update(sun_dir: Vector3, h: float, space_amount: float) -> void:
	var oc := overcast()
	if _sky_mat != null:
		_sky_mat.set_shader_parameter("cloud_cover", cloud_cover)

	_env.adjustment_saturation = lerpf(_clear_saturation, overcast_saturation, oc)
	_env.adjustment_brightness = lerpf(_clear_brightness, overcast_brightness, oc)
	_env.adjustment_contrast = lerpf(_clear_contrast, overcast_contrast, oc)

	_update_shadows(sun_dir, h, space_amount)


func _update_shadows(sun_dir: Vector3, h: float, space_amount: float) -> void:
	# Fades out as cover thickens (overcast = flat light, no shadows),
	# at low sun (long streaks), and in space.
	var strength := (1.0 - smoothstep(0.35, 0.85, cloud_cover)) \
		* smoothstep(0.0, 0.05, cloud_cover) \
		* smoothstep(0.05, 0.3, h) * (1.0 - space_amount) * (1.0 if shadows_enabled else 0.0)
	var threshold := lerpf(0.35, -0.55, pow(cloud_cover, 1.5)) # same as sky.gdshader

	var wind: Vector2 = _sky_param("cloud_wind", Vector2(0.02, 0.0))
	RenderingServer.global_shader_parameter_set("g_sun_dir", sun_dir)
	RenderingServer.global_shader_parameter_set("g_cloud_wind", wind)
	RenderingServer.global_shader_parameter_set("g_cloud_params", Color(
		_sky_param("cloud_height", 90.0), _sky_param("cloud_size", 64.0),
		_sky_param("cloud_pixels", 32.0), _sky_param("cloud_evolve", 0.03)))
	RenderingServer.global_shader_parameter_set("g_cloud_shadow", Vector2(strength, threshold))


## Unset shader parameters read as null, so fall back to the shader's default.
func _sky_param(param: StringName, fallback: Variant) -> Variant:
	if _sky_mat == null: return fallback
	var v: Variant = _sky_mat.get_shader_parameter(param)
	return fallback if v == null else v
