class_name ToolDef extends Resource
## A tool the player can carry and hold. One .tres per tool in assets/resources/tools/.

@export var id: StringName
@export var icon: Texture2D ## Hotbar and inventory picture.
@export var held_scene: PackedScene ## Shown in the player's hand while selected.
@export var size := 4096 ## Bytes it takes up in the inventory.
## Extra blocks mined on each side of the targeted one. 0 = just that block, 1 = 3x3.
@export_range(0, 4) var mine_radius := 0
