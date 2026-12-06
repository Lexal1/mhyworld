class_name HotbarStrip extends HBoxContainer
## The hotbar as "apps" on the inventory taskbar: one button per filled slot.
## The HUD ring is hidden behind the taskbar while the inventory is open.

@export var app_scene: PackedScene

var _hotbar: Hotbar
var _inv: Inventory
var _buttons: Array[Button] = []


func _ready() -> void:
	for i in Hotbar.SLOT_COUNT:
		var b: Button = app_scene.instantiate()
		add_child(b)
		b.gui_input.connect(_on_app_input.bind(i))
		b.pressed.connect(_refresh) # buttons now take clicks: undo the toggle, the hotbar decides what's "pressed"
		_buttons.push_back(b)


func setup(h: Hotbar, inv: Inventory) -> void:
	_hotbar = h
	_inv = inv
	h.changed.connect(_refresh)
	h.selected_changed.connect(func(_step: int): _refresh())
	inv.changed.connect(_refresh) # counts change when you place a block
	_refresh()


func _refresh() -> void:
	for i in _buttons.size():
		var id := _hotbar.slots[i]
		var b := _buttons[i]
		b.visible = id != &""
		if id == &"": continue
		var kind: int = _hotbar.kinds[i]
		b.icon = FileIcon._component_icon(id) if kind == InvFile.Kind.COMPONENT else FileIcon._block_icon(id)
		b.tooltip_text = "%s x%d\nRight-click to remove" % [id, _inv.count_of(id, kind)]
		b.set_pressed_no_signal(i == _hotbar.selected)


func _on_app_input(event: InputEvent, i: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		_hotbar.set_slot(i, &"") # emits `changed`, so this strip and the HUD ring both refresh
