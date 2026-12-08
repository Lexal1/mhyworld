class_name PlayerSwimComponent extends PlayerComponent
## Water movement. Drag, slow sinking and ledge hops are Minecraft-style.
## Getting around is Warframe-style: crouch + jump is a "bullet burst" toward where you aim,
## and the speed bleeds off slowly. PlayerMovementComponent calls apply() every frame.

@export var underwater = Node

@export_group("Water")
@export var drag := 4.5 ## Velocity lost per second. Higher = thicker water.
@export var sink_accel := 6.0 ## Idle sinking pull. Sink speed is about sink_accel / drag.
@export var swim_accel := 16.0 ## Push while a move key is held.
@export var rise_accel := 14.0 ## Jump / crouch push up or down.

@export_group("Bullet burst")
@export var burst_speed := 13.0
@export var burst_glide_time := 0.3 ## Seconds of low drag after a burst.
@export var burst_glide_drag := 1.0
@export var burst_cooldown := 0.6

@export_group("Ledge hop")
@export var ledge_check_height := 1.1 ## Just over one block.
@export var ledge_hop_speed := 7.0

var swimming := false

var _cooldown := 0.0
var _glide := 0.0


## Returns true if the player is in water. In that case the velocity is already set.
func apply(direction: Vector3, delta: float) -> bool:
	var fill: float = player.world.fluid_fill_at(player.global_position, true)
	swimming = fill > 0.0
	if not swimming:
		_glide = 0.0
		return false

	_cooldown = maxf(_cooldown - delta, 0.0)
	_glide = maxf(_glide - delta, 0.0)
	var v := player.velocity

	if Input.is_action_pressed("crouch") and Input.is_action_just_pressed("jump") and _cooldown <= 0.0 and underwater.underwater:
		v = _aim_direction() * burst_speed
		_glide = burst_glide_time
		_cooldown = burst_cooldown

	var vertical := Input.get_axis("crouch", "jump")
	v += direction * swim_accel * delta
	v.y += (vertical * rise_accel if vertical != 0.0 else -sink_accel * fill) * delta
	var d := burst_glide_drag if _glide > 0.0 else drag
	v *= exp(-d * fill * delta) # less water = less drag

	if direction != Vector3.ZERO and player.is_on_wall() and _can_hop(direction):
		v.y = maxf(v.y, ledge_hop_speed)

	player.velocity = v
	return true


## Where you look (with pitch), bent by the move keys. No keys = straight ahead.
func _aim_direction() -> Vector3:
	var input := Input.get_vector("left", "right", "forward", "backward")
	if input == Vector2.ZERO: input = Vector2(0.0, -1.0)
	return (player.camera.global_basis * Vector3(input.x, 5.0, input.y)).normalized()


## True if there's dry, free space on top of whatever we're pushing against.
func _can_hop(direction: Vector3) -> bool:
	var up := Vector3.UP * ledge_check_height
	var ahead := direction.normalized()
	if player.test_move(player.global_transform, up): return false # no headroom
	if player.test_move(player.global_transform.translated(up), ahead * 0.3): return false # still blocked up there
	# Only hop if the spot we'd land on is out of the water. Otherwise a wall underwater would launch us.
	var probe := player.global_position + ahead * 0.5 \
		+ Vector3(0.0, ledge_check_height - PlayerFootstepComponent.FEET_OFFSET + 0.05, 0.0)
	return not player.world.is_in_fluid(probe, true)
