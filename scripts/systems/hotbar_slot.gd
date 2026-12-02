class_name HotbarSlot extends Control
## One square of the hotbar. Layout: scenes/ui/hotbar_slot.tscn.

const TILT_DEGREES := 45.0

@onready var _icon: TextureRect = %Icon


func set_item(id: StringName) -> void:
	_icon.texture = FileIcon._block_icon(id) if id != &"" else null


## 0 = flat square, 1 = selected (diamond). The icon is turned back so the item stays upright.
func set_tilt(amount: float) -> void:
	rotation_degrees = TILT_DEGREES * amount
	_icon.rotation_degrees = -rotation_degrees
