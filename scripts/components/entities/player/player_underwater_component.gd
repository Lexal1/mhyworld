class_name PlayerUnderwaterComponent extends PlayerComponent
## Tells the HUD when the camera is under fluid, and fades the underwater fog in and out.

const FOG_FADE_TIME := 0.3 ## Seconds to fade the fog in or out.

var underwater := false

var _day_night: DayNight


func setup() -> void:
	_day_night = player.world.get_node_or_null("Environment/DayNight") as DayNight


func tick(delta: float) -> void:
	var now: bool = player.world.is_in_fluid(player.camera.global_position)
	if now != underwater:
		underwater = now
		player.hud.set_underwater(now)
	if _day_night != null:
		_day_night.underwater_amount = move_toward(
			_day_night.underwater_amount, 1.0 if underwater else 0.0, delta / FOG_FADE_TIME)
