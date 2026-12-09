class_name WeatherCell extends RefCounted
## One square of sky with its own weather. Weather keeps a grid of these around the player;
## they drift with the wind, so a storm can roll in, pass overhead and move on.

var coord := Vector2i.ZERO ## Grid position in the drifting frame (see Weather._drift).
var type: WeatherType
var time_left := 0.0
var cover := 0.0 ## Current cloud cover, 0..1.
var intensity := 0.0 ## Current precipitation strength, 0..1. Only non-zero while precip_type is set.
var precip_type: WeatherType ## The weather whose precipitation is falling here; stays while it fades out.
var context_timer := 0.0 ## Counts down to the next biome / hour check.
var biome: Biome ## Under the cell's centre, refreshed on each context check.
var table: WeatherTable ## The biome's, or the Weather node's default.
var temperature_scale := 1.0 ## The weather's WeatherType.temperature_scale here, scales its precipitation.

var _cover_target := 0.0
var _cover_speed := 0.0 ## Cover units per second, so every change takes about fade_seconds.
var _intensity_target := 0.0
var _intensity_timer := 0.0


func _init(p_coord: Vector2i) -> void:
	coord = p_coord


## `established` = the weather has been going for a while already (cells appearing at the grid edge),
## so clouds and rain start at full strength instead of building up.
func set_type(w: WeatherType, fade_seconds: float, established: bool) -> void:
	type = w
	time_left = randf_range(w.min_duration, w.max_duration)
	_cover_target = randf_range(w.cover.x, w.cover.y)
	_cover_speed = absf(_cover_target - cover) / maxf(fade_seconds, 0.01)
	_intensity_timer = 0.0
	if established:
		time_left *= randf() # so neighbours don't all change at once
		cover = _cover_target
		intensity = 0.0
		precip_type = null
		if is_precipitating():
			_pick_intensity()
			intensity = _intensity_target
			precip_type = w


## For the console: `seconds` <= 0 sets it at once. Lasts until the next weather change.
func set_cover(value: float, seconds: float) -> void:
	_cover_target = clampf(value, 0.0, 1.0)
	if seconds <= 0.0: cover = _cover_target
	_cover_speed = absf(_cover_target - cover) / maxf(seconds, 0.01)


func update(delta: float, intensity_ease: float) -> void:
	time_left -= delta
	context_timer -= delta
	cover = move_toward(cover, _cover_target, _cover_speed * delta)

	var target := 0.0
	if is_precipitating():
		precip_type = type
		_intensity_timer -= delta
		if _intensity_timer <= 0.0: _pick_intensity()
		target = _intensity_target * temperature_scale
	intensity = move_toward(intensity, target, intensity_ease * delta)
	if intensity <= 0.0 and not is_precipitating(): precip_type = null


## True while precipitation is actually falling here (not just a wet weather with clouds still building).
## A fog-only weather (fog_end but no precipitation scene) counts too, so its intensity drives the fog;
## it doesn't wait for clouds.
func is_precipitating() -> bool:
	if type == null: return false
	if type.precipitation == null: return type.fog_end > 0.0
	return cover >= type.precipitation_min_cover


func _pick_intensity() -> void:
	_intensity_timer = randf_range(type.intensity_change_seconds.x, type.intensity_change_seconds.y)
	_intensity_target = clampf(randf_range(type.intensity.x, type.intensity.y), 0.0, 1.0)
