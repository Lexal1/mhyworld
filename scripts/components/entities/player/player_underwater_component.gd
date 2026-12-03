class_name PlayerUnderwaterComponent extends PlayerComponent
## Tells the HUD when the camera is under fluid, so it can show the tint.

var underwater := false


func tick(_delta: float) -> void:
	var now: bool = player.world.is_in_fluid(player.camera.global_position)
	if now == underwater: return
	underwater = now
	player.hud.set_underwater(now)
