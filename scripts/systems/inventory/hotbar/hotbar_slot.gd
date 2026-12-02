class_name HotbarSlot extends Control
## One square of the hotbar. Layout: scenes/ui/hotbar_slot.tscn.

const TILT_DEGREES := 45.0

@onready var _icon: TextureRect = %Icon


func set_item(id: StringName) -> void:
	_icon.texture = FileIcon._block_icon(id) if id != &"" else null


## 0 = flat square, 1 = selected (diamond). The icon is turned back so the item stays upright.
## `d` = signed distance from the selected position, in slots. 0 = diamond, ±1 = flat square.
## The angle follows d continuously, so the turn direction matches the scroll direction.
func set_tilt(d: float) -> void:
	rotation_degrees = TILT_DEGREES * (1.0 - clampf(d, -1.0, 1.0))
	_icon.rotation_degrees = -rotation_degrees
