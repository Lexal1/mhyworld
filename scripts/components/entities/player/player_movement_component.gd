class_name PlayerMovementComponent extends PlayerComponent
## Walking, jumping and noclip. Speed comes from Entity.move_speed.

const JUMP_VELOCITY := 7.0
const NOCLIP_SPEED := 14.0 ## Double the jump velocity so flying up feels consistent.
const COYOTE_TIME := 0.1 ## Seconds after leaving a ledge where you can still jump.

var noclip := false
var _coyote := 0.0
var _swim: PlayerSwimComponent


func setup() -> void:
	_swim = player.get_component(PlayerSwimComponent) as PlayerSwimComponent


func toggle_noclip() -> void:
	noclip = not noclip
	player.collision_mask = 0 if noclip else 1


func tick(delta: float) -> void:
	var direction := _input_direction()
	if noclip:
		_fly()
	elif _swim != null and _swim.apply(direction, delta):
		return # in water: the swim component already set the velocity
	else:
		_walk(direction, delta)


func _input_direction() -> Vector3:
	var input := Input.get_vector("left", "right", "forward", "backward")
	return (player.head.transform.basis * Vector3(input.x, 0, input.y)).normalized()


## Moves along the camera's full view direction (pitch included), like Source's noclip.
## Jump/crouch still add straight up/down movement on top.
func _fly() -> void:
	var input := Input.get_vector("left", "right", "forward", "backward")
	var wish := player.camera.global_basis * Vector3(input.x, 0, input.y)
	wish.y += Input.get_axis("crouch", "jump")
	player.velocity = wish.limit_length(1.0) * NOCLIP_SPEED


func _walk(direction: Vector3, delta: float) -> void:
	var on_floor := player.is_on_floor()
	if on_floor:
		_coyote = COYOTE_TIME
	else:
		_coyote -= delta
		player.velocity += player.get_gravity() * player.gravity_scale * delta

	if Input.is_action_pressed("jump") and _coyote > 0.0:
		player.velocity.y = JUMP_VELOCITY
		_coyote = 0.0 # no second jump while rising

	var target := direction * player.move_speed * (1.0 - _snow_slowdown())
	if on_floor and direction != Vector3.ZERO:
		player.velocity.x = target.x # snappy on the ground
		player.velocity.z = target.z
	else:
		var friction := Entity.GROUND_FRICTION if on_floor else Entity.AIR_FRICTION
		player.velocity.x = lerpf(player.velocity.x, target.x, delta * friction)
		player.velocity.z = lerpf(player.velocity.z, target.z, delta * friction)


## How much the fluid around the feet (deep snow) slows walking, 0..1.
func _snow_slowdown() -> float:
	var feet := player.global_position - Vector3(0, PlayerFootstepComponent.FEET_OFFSET - 0.05, 0)
	return player.world.walk_slowdown_at(feet)
