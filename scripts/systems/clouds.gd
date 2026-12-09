class_name Clouds extends Node
## Cloud cover, the overcast colour grading and cloud shadows.
## DayNight calls setup() once and update() every frame.

@export_range(0.0, 1.0) var cloud_cover := 0.5 ## Over the player: 0 = clear, 1 = overcast. Weather sets this every frame.

@export_group("Overcast look") ## Blended in as cloud cover passes 0.6. "Clear" values come from the environment resource.
@export_range(0.0, 2.0) var overcast_saturation := 0.7
@export_range(0.0, 2.0) var overcast_brightness := 0.92
@export_range(0.0, 2.0) var overcast_contrast := 1.0 ## Flatter light, so lower than the clear value.

@export_group("Shadows")
@export var seasons: Seasons ## Shadow strength per season (Season.cloud_shadows). Unset = always on.
## Sun height where shadows start fading in (below this they'd be long streaks).
@export_range(0.0, 1.0) var shadow_min_sun_height := 0.05
## Sun height where shadows reach full strength. Noon is about 0.9 (cos of DayNight's sun tilt),
## so this keeps them strongest around midday and weaker towards dawn/dusk.
@export_range(0.0, 1.0) var shadow_full_sun_height := 0.85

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
	# The "clouds set/fade" console commands live in Weather, which sets the cover every frame.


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
	# Strongest at midday, fading towards dawn/dusk; also scaled by season and gone in space. Fading with
	# cloud cover (overcast = flat light, no shadows) is done per pixel in cloud_noise.gdshaderinc, since
	# cover changes across the weather map.
	var strength := smoothstep(shadow_min_sun_height, shadow_full_sun_height, h) * (1.0 - space_amount)
	if seasons != null: strength *= seasons.cloud_shadows()
	if not shadows_enabled: strength = 0.0

	RenderingServer.global_shader_parameter_set("g_sun_dir", sun_dir)
	var offset: Vector2 = _sky_param("cloud_offset", Vector2.ZERO)
	RenderingServer.global_shader_parameter_set("g_cloud_motion",
		Vector4(offset.x, offset.y, _sky_param("cloud_phase", 0.0), 0.0))
	RenderingServer.global_shader_parameter_set("g_cloud_params", Color(
		_sky_param("cloud_height", 90.0), _sky_param("cloud_size", 64.0),
		_sky_param("cloud_pixels", 32.0), _sky_param("cloud_evolve", 0.03)))
	# Cover over the player is the fallback for when there's no weather map.
	RenderingServer.global_shader_parameter_set("g_cloud_shadow", Vector2(strength, cloud_cover))


## Unset shader parameters read as null, so fall back to the shader's default.
func _sky_param(param: StringName, fallback: Variant) -> Variant:
	if _sky_mat == null: return fallback
	var v: Variant = _sky_mat.get_shader_parameter(param)
	return fallback if v == null else v
