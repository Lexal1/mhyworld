class_name Hotbar extends RefCounted
## Nine slots of item ids. What gets drawn is HotbarUI's job.

signal changed                         ## A slot's item changed.
signal selected_changed(step: int)     ## Scrolled. step is -1 or +1.

const SLOT_COUNT := 9

var slots: Array[StringName] = []
var selected := 0


func _init() -> void:
	slots.resize(SLOT_COUNT)
	slots.fill(&"")


func selected_item() -> StringName: return slots[selected]


func scroll(step: int) -> void:
	selected = posmod(selected + step, SLOT_COUNT) # wraps, like a cylinder
	selected_changed.emit(step)


func set_slot(i: int, id: StringName) -> void:
	slots[i] = id
	changed.emit()


## Used by the inventory drop: selected slot if empty, else first empty slot, else replaces selected.
func assign(id: StringName) -> void:
	if slots.has(id): return
	var i := selected if slots[selected] == &"" else slots.find(&"")
	set_slot(selected if i < 0 else i, id)
