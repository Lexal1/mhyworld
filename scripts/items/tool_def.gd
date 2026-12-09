class_name ToolDef extends Resource
## A tool the player can carry and hold. One .tres per tool in assets/resources/tools/.

@export var id: StringName
@export var icon: Texture2D ## Flat fallback, used only if the tool has no model to render (see ToolIconStudio).
@export var held_scene: PackedScene ## Shown in the player's hand while selected.
@export var dropped_scene: PackedScene ## Shown when lying in the world as an item. Empty = held_scene.
@export var icon_rotation := Vector3(0, 35, 0) ## Degrees the model is turned for its inventory/hotbar picture.
## Off = every one is its own inventory file that never merges (e.g. a bucket remembers what it holds).
@export var stackable := true
@export var size := 4096 ## Bytes it takes up in the inventory.
## Extra blocks mined on each side of the targeted one. 0 = just that block, 1 = 3x3.
@export_range(0, 4) var mine_radius := 0
