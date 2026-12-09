class_name BlockSupport extends Resource
## "This block only exists while one of `blocks` is nearby." SupportSystem breaks it otherwise.
## The search area is a box around the block: it reaches `reach` blocks out along every
## enabled direction (and 0 along disabled ones). Down only + reach 1 = just the block below.

enum Dir { UP = 1, DOWN = 2, NORTH = 4, SOUTH = 8, EAST = 16, WEST = 32 }

@export var blocks: Array[StringName] = [] ## Block ids that hold this block up. Any one is enough.
@export_range(1, 8) var reach := 1 ## How far out to look, in blocks.
@export_flags("Up", "Down", "North (-Z)", "South (+Z)", "East (+X)", "West (-X)") var directions: int = Dir.DOWN
@export var drop_item := true ## Drop the block as an item when it breaks off.

var _ids := PackedInt32Array() # registry indices of `blocks`, filled lazily


## Box of offsets searched around the block, as (min corner, max corner), both inclusive.
func box() -> AABB:
	var lo := Vector3i(
		-reach if directions & Dir.WEST else 0,
		-reach if directions & Dir.DOWN else 0,
		-reach if directions & Dir.NORTH else 0)
	var hi := Vector3i(
		reach if directions & Dir.EAST else 0,
		reach if directions & Dir.UP else 0,
		reach if directions & Dir.SOUTH else 0)
	return AABB(Vector3(lo), Vector3(hi - lo))


## True if `offset` (from the supported block) is inside the search box.
func covers(offset: Vector3i) -> bool:
	var b := box()
	var lo := Vector3i(b.position)
	var hi := Vector3i(b.end)
	return offset != Vector3i.ZERO \
		and offset.x >= lo.x and offset.x <= hi.x \
		and offset.y >= lo.y and offset.y <= hi.y \
		and offset.z >= lo.z and offset.z <= hi.z


## True if the block index `idx` can hold this block up.
func is_supporter(idx: int) -> bool:
	if _ids.size() != blocks.size():
		_ids.clear()
		for id in blocks:
			var i := BlockRegistry.get_idx_of(id)
			if i < 0: printerr("BlockSupport: unknown block '%s'" % id)
			_ids.push_back(i)
	return _ids.has(idx)
