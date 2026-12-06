class_name IgniteAction extends AdditionAction

func run(world: World, pos: Vector3, _player: Player) -> void:
	world.fire.ignite_at(pos)
