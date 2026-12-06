class_name AdditionAction extends Resource
## Runs once when an AdditionThreshold is reached. Shared by every block that uses the threshold,
## so never store per-block state on `self`. Runs on the main thread, after the chunk lock is released.

## `pos` is the centre of the block that was added to (world space).
func run(_world: World, _pos: Vector3, _player: Player) -> void: pass
