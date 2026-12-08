class_name DayNight extends Node

@export var sun: DirectionalLight3D
@export var moon: DirectionalLight3D
@export var sky: WorldEnvironment
@export var clouds: Clouds
@export var fog: Fog
@export var label: Label
@export var day_duration := 1440.0 ## Real seconds for a full 24h cycle (night included).
@export_range(0.0, 24.0) var start_hour := 6.0

@export_group("Sun")
@export var sun_energy := 1.1
@export var sun_tilt_degrees := 25.0 ## How far the sun's path leans away from straight overhead.
@export var day_sun_color := Color(1.0, 0.98, 0.92)
@export var horizon_sun_color := Color(1.0, 0.55, 0.25) ## Also the sunset glow colour in the sky.
## The sun light (and so its shadows) turns in steps of this many degrees instead of every frame,
## which stops shadow edges shimmering. 0 = turn every frame.
@export_range(0.0, 2.0, 0.05) var sun_shadow_step_degrees := 0.25

@export_group("Moon")
@export var moon_energy := 0.15

@export_group("Ambient")
@export var day_ambient := 0.85
@export var night_ambient := 0.2

@export_group("Sky colors") ## Fog uses the horizon colour, so distant terrain fades into the sky.
@export var day_top := Color("3f7fd8")
@export var day_horizon := Color("b4d4ee")
@export var dusk_top := Color("4a5596")
@export var dusk_horizon := Color("e0957a")
@export var night_top := Color("060a1e")
@export var night_horizon := Color("141b3a")

@export_group("Space")
@export var space_color := Color("02030a")

var space_amount := 0.0 ## 0 = ground, 1 = space. SpaceSystem sets this.
var time := 0.0 ## 0.0 = midnight, 0.5 = noon. Wraps at 1.0.
var day := 0 ## Counts up each noon. Drives the moon phase.
var realtime := false ## When true, `time` follows the computer's clock instead of day_duration.
var sky_enabled := true
var cloud_shadows_enabled := true
var _sky_resource: Sky

var _sky_mat: ShaderMaterial

func _ready() -> void:
	time = start_hour / 24.0

	_sky_mat = sky.environment.sky.sky_material as ShaderMaterial
	if _sky_mat == null:
		push_warning("DayNight: the environment's sky isn't a ShaderMaterial using sky.gdshader")

	clouds.setup(sky, _sky_mat)
	fog.setup(sky)

	_sky_resource = sky.environment.sky
	Global.graphics_changed.connect(_apply_graphics)
	_apply_graphics(Global.graphics)

	MusicManager.register_day_night(self)

	update_environment()
	LimboConsole.register_command(
		func(): LimboConsole.info(get_time()),
		"time get", "Get the current time in the world.")
	LimboConsole.register_command(
		func(): LimboConsole.info(str(get_day())),
		"time day get", "Get the current day.")
	@warning_ignore("narrowing_conversion")
	LimboConsole.register_command(
		func(p_day: float): set_day(p_day),
		"time day set", "Set the day number.")
	LimboConsole.register_command(
		func(p_time: float): self.time = p_time,
		"time set raw", "Set raw time to a value")
	LimboConsole.register_command(
		func(p_hour: float): self.time = p_hour / 24.0,
		"time set hour", "Set the time in hours (0-24).")
	LimboConsole.register_command(
		func(): LimboConsole.info("realtime: %s" % ("on" if toggle_realtime() else "off")),
		"time realtime", "Toggle syncing world time to your computer's clock. (for fun)")


func _process(delta: float) -> void:
	var prev := time
	if realtime:
		time = _clock_time()
	else:
		time = fposmod(time + delta / day_duration, 1.0)
	if prev < 0.5 and time >= 0.5: day += 1
	update_environment()
	label.text = get_time()


func sky_material() -> ShaderMaterial: return _sky_mat


## Local time of day as 0..1 (0.0 = midnight, 0.5 = noon), same scale as `time`.
func _clock_time() -> float:
	var t := Time.get_time_dict_from_system() # local time, not UTC
	return (t["hour"] * 3600.0 + t["minute"] * 60.0 + t["second"]) / 86400.0


func toggle_realtime() -> bool:
	realtime = not realtime
	return realtime


func _apply_graphics(p: GraphicsPreset) -> void:
	var env := sky.environment
	fog.fog_scale = p.fog_scale
	sun.shadow_enabled = p.shadows
	clouds.shadows_enabled = p.cloud_shadows and p.sky_shader
	sky_enabled = p.sky_shader
	if sky_enabled:
		env.sky = _sky_resource
		env.background_mode = Environment.BG_SKY
		env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	else:
		env.sky = null # not drawn, and not rendered into the ambient light either
		env.background_mode = Environment.BG_COLOR
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR

func get_day() -> int:
	return day


func set_day(value: int):
	day = value


func _exit_tree() -> void:
	MusicManager.unregister_day_night(self)


## The sun's path is a circle in the XY plane, leaned over by sun_tilt_degrees.
## The star field uses the same basis, so stars rotate with the sun.
func _celestial(t := time) -> Basis:
	var angle := (t - 0.25) * TAU # 0 at sunrise (6:00), PI/2 at noon
	return Basis(Vector3.RIGHT, deg_to_rad(sun_tilt_degrees)) * Basis(Vector3.BACK, angle)


func sun_direction() -> Vector3: return _celestial() * Vector3.RIGHT ## Points toward the sun.

func sun_height() -> float: return sun_direction().y ## 1.0 at noon (before tilt), 0.0 at sunrise/sunset.


func update_environment() -> void:
	var celestial := _celestial()
	var sun_dir := celestial * Vector3.RIGHT
	var h := sun_dir.y

	# Sun: a light shines along its own -Z, so it travels from the sun toward the ground.
	var overcast := clouds.overcast()
	# The light itself turns in small steps: rotating it a fraction of a degree every frame
	# re-rasterizes the shadow map at a new angle each frame, which makes shadow edges shimmer.
	# The sky's sun disc (sun_dir below) still moves smoothly.
	var step := sun_shadow_step_degrees / 360.0
	var stepped_time := roundf(time / step) * step if step > 0.0 else time
	_aim(sun, -(_celestial(stepped_time) * Vector3.RIGHT))
	sun.light_energy = sun_energy * smoothstep(0.0, 0.25, h) * lerpf(1.0, 0.35, overcast)
	sun.light_color = horizon_sun_color.lerp(day_sun_color, smoothstep(0.0, 0.5, h))
	sun.visible = h > 0.0 # no shadow pass at night

	# Moon: always opposite the sun.
	_aim(moon, sun_dir)
	moon.light_energy = moon_energy * smoothstep(0.0, 0.25, -h)
	moon.visible = h < 0.0

	# Grey the sky here (not in the shader) so the fog colour follows it too.
	var top := _grey_out(_ramp(night_top, dusk_top, day_top, h), overcast)
	var horizon := _grey_out(_ramp(night_horizon, dusk_horizon, day_horizon, h), overcast)
	top = top.lerp(space_color, space_amount)
	horizon = horizon.lerp(space_color, space_amount)
	var dusk := (1.0 - smoothstep(0.0, 0.35, absf(h))) * lerpf(1.0, 0.4, overcast) * (1.0 - space_amount)
	var daylight := smoothstep(-0.1, 0.25, h)

	if _sky_mat != null:
		# Null when the material leaves it at the shader's default, so fall back to that.
		var atlas_value: Variant = _sky_mat.get_shader_parameter("moon_atlas")
		if atlas_value == null and _sky_mat.shader != null:
			atlas_value = RenderingServer.shader_get_parameter_default(_sky_mat.shader.get_rid(), &"moon_atlas")
		var atlas: Vector2 = atlas_value if atlas_value is Vector2 else Vector2.ONE
		_sky_mat.set_shader_parameter("sky_top", top)
		_sky_mat.set_shader_parameter("sky_horizon", horizon)
		_sky_mat.set_shader_parameter("glow_color", horizon_sun_color)
		_sky_mat.set_shader_parameter("sun_dir", sun_dir)
		_sky_mat.set_shader_parameter("celestial_basis", celestial.inverse())
		_sky_mat.set_shader_parameter("dusk", dusk)
		_sky_mat.set_shader_parameter("daylight", daylight)
		_sky_mat.set_shader_parameter("star_amount", maxf(1.0 - smoothstep(-0.15, 0.05, h), space_amount))
		_sky_mat.set_shader_parameter("space_amount", space_amount)
		_sky_mat.set_shader_parameter("moon_frame", day % maxi(1, int(atlas.x * atlas.y)))

	var env := sky.environment
	if not sky_enabled:
		env.background_color = horizon
		env.ambient_light_color = top.lerp(horizon, 0.5)
	env.ambient_light_energy = lerpf(night_ambient, day_ambient, daylight) * lerpf(1.0, 0.7, overcast)
	# 0..1 brightness for unshaded things (precipitation) that should still follow the time of day.
	var world_light := clampf(env.ambient_light_energy / maxf(day_ambient, 0.001), 0.0, 1.0)
	RenderingServer.global_shader_parameter_set(&"g_world_light", world_light)

	clouds.update(sun_dir, h, space_amount)
	fog.update(horizon, daylight, overcast)


## Night -> dusk -> day, picked by sun height. Dusk colours sit exactly at the horizon.
func _ramp(night_color: Color, dusk_color: Color, day_color: Color, h: float) -> Color:
	if h >= 0.0:
		return dusk_color.lerp(day_color, smoothstep(0.0, 0.45, h))
	return dusk_color.lerp(night_color, smoothstep(0.0, 0.3, -h))


func _grey_out(c: Color, amount: float) -> Color:
	var g := c.get_luminance() * 0.85
	var grey := c.lerp(Color(g, g, g), amount * 0.6)
	var k := lerpf(1.0, 0.75, amount) # grey AND darker
	return Color(grey.r * k, grey.g * k, grey.b * k)


func _aim(light: Node3D, travel_dir: Vector3) -> void:
	# `up` is the axis the sun/moon circle around: always perpendicular to their direction, so
	# looking_at never degenerates and the light never rolls (a roll would shift the shadow map).
	var up := Basis(Vector3.RIGHT, deg_to_rad(sun_tilt_degrees)) * Vector3.BACK
	light.global_basis = Basis.looking_at(travel_dir, up)


func is_day() -> bool: return sun_height() > 0.0

func is_night() -> bool: return not is_day()


func get_time(use_12h := false) -> String:
	var total_minutes := int(time * 24.0 * 60.0)
	@warning_ignore("integer_division")
	var hour := total_minutes / 60
	var minute := total_minutes % 60

	if not use_12h:
		return "%d:%02d" % [hour, minute]

	var hour_12 := hour % 12
	if hour_12 == 0: hour_12 = 12
	return "%d:%02d %s" % [hour_12, minute, "AM" if hour < 12 else "PM"]
