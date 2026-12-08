class_name PlayerUnderwaterComponent extends PlayerComponent
## Tells the HUD when the camera is under fluid, and fades the underwater fog in and out.

const FOG_FADE_TIME := 0.5 ## Seconds to fade the fog in or out.

var underwater := false

var _fog: Fog


func setup() -> void:
	_fog = player.world.get_node_or_null("Environment/Fog") as Fog


func tick(delta: float) -> void:
	var now: bool = player.world.is_in_fluid(player.camera.global_position, true)
	if now != underwater:
		underwater = now
		player.hud.set_underwater(now)
	if _fog != null:
		_fog.underwater_amount = move_toward(
			_fog.underwater_amount, 1.0 if underwater else 0.0, delta / FOG_FADE_TIME)
