class_name Hotbar extends RefCounted
## Nine slots of item ids. What gets drawn is HotbarUI's job.

signal changed                         ## A slot's item changed.
signal selected_changed(step: int)     ## Scrolled. step is -1 or +1.

const SLOT_COUNT := 9

var slots: Array[StringName] = []
var kinds: Array[int] = [] ## InvFile.Kind per slot: ITEM or COMPONENT.
var selected := 0
var _inventory: Inventory


func _init() -> void:
	slots.resize(SLOT_COUNT)
	slots.fill(&"")
	kinds.resize(SLOT_COUNT)
	kinds.fill(InvFile.Kind.ITEM)

func bind(inv: Inventory) -> void:
	_inventory = inv
	inv.changed.connect(_prune)

func selected_item() -> StringName: return slots[selected]
func selected_kind() -> int: return kinds[selected]


func scroll(step: int) -> void:
	selected = posmod(selected + step, SLOT_COUNT) # wraps, like a cylinder
	selected_changed.emit(step)


func set_slot(i: int, id: StringName, kind := InvFile.Kind.ITEM) -> void:
	slots[i] = id
	kinds[i] = kind
	changed.emit()


## Used by the inventory drop: selected slot if empty, else first empty slot, else replaces selected.
func assign(id: StringName, kind := InvFile.Kind.ITEM) -> void:
	if _inventory != null and _inventory.count_of(id, kind) <= 0: return
	for k in SLOT_COUNT:
		if slots[k] == id and kinds[k] == kind: return
	var i := selected if slots[selected] == &"" else slots.find(&"")
	set_slot(selected if i < 0 else i, id, kind)

## Empties slots whose item is no longer in the inventory.
func _prune() -> void:
	var dirty := false
	for i in SLOT_COUNT:
		if slots[i] != &"" and _inventory.count_of(slots[i], kinds[i]) <= 0:
			slots[i] = &""
			kinds[i] = InvFile.Kind.ITEM
			dirty = true
	if dirty: changed.emit()
