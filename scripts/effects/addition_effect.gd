class_name AdditionEffect extends Node3D
## Coloured specks flying from `from` into `to`. Layout: scenes/effects/addition_effect.tscn.

@onready var _particles: CPUParticles3D = $Particles


## Call every frame while adding.
func stream(from: Vector3, to: Vector3, color: Color) -> void:
	var offset := to - from
	var dist := offset.length()
	if dist < 0.01: return
	_particles.global_position = from
	_particles.direction = offset / dist # top_level + no rotation: local = global
	# Lifetime is fixed, so speed = distance / lifetime makes the specks land on the block.
	# Never slower than that, so none stop short in the air.
	var speed := dist / _particles.lifetime
	_particles.initial_velocity_min = speed
	_particles.initial_velocity_max = speed * 1.1
	_particles.color = color
	_particles.emitting = true


func stop() -> void:
	_particles.emitting = false
