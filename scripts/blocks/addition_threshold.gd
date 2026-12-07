class_name AdditionThreshold extends Resource
## "Once `amount` units of `component` are in a block, do this."

@export var component: StringName = &""
@export var amount := 10
@export var becomes: StringName = &"" ## Block id to turn into. Empty = keep the block.
@export var grants: Array[PackedScene] = [] ## Scene roots must be a BlockComponent. Active once reached.
@export var suppresses: Array[StringName] = [] ## Node names of the block's own components to switch off.
@export var actions: Array[AdditionAction] = [] ## Run once when reached.
@export var fireproof := false ## Once reached, fire can't catch or keep burning this block.

var _grant_nodes: Array[BlockComponent] = []
var _built := false


## The grant scenes, instanced once and shared by every block (like a BlockDef's components).
func get_grants() -> Array[BlockComponent]:
	if not _built:
		_built = true
		for s in grants:
			var root := s.instantiate()
			if root is BlockComponent:
				BlockRegistry.adopt(root)
				_grant_nodes.push_back(root)
			else:
				printerr("AdditionThreshold: grant scene root isn't a BlockComponent")
				root.free()
	return _grant_nodes
