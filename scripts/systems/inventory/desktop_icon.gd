class_name DesktopIcon extends VBoxContainer
## A shortcut on the desktop. Click selects, drag moves it, double-click opens it.
## Place instances in inventory.tscn and set key / caption / kind there.
## InventoryUI decides what opening a given `key` does.

signal picked(icon: DesktopIcon)
signal activated(icon: DesktopIcon)

@export var key: StringName = &""
@export var caption := ""
@export_enum("Folder", "Text", "File") var kind := 0 ## Which sprite from gui.png (same order as FileIcon.Icon).

var _dragging := false
var _grab := Vector2.ZERO ## Where inside the icon the mouse grabbed it.

@onready var _icon: TextureRect = %Icon
@onready var _label: Label = %Caption


func _ready() -> void:
	_icon.texture = FileIcon._gui_icon(kind)
	_label.text = caption


## Same look as a selected FileTile (the variation lives in theme_xp.tres).
func set_selected(on: bool) -> void:
	_label.theme_type_variation = &"TileLabelSelected" if on else &""
	_icon.modulate = Color(0.6, 0.72, 1.0) if on else Color.WHITE


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			picked.emit(self)
			if event.double_click:
				_dragging = false
				activated.emit(self)
			else:
				_dragging = true
				_grab = get_global_mouse_position() - global_position
		else:
			_dragging = false
	elif event is InputEventMouseMotion and _dragging:
		var par := get_parent_control()
		if par == null: return
		var limit := (par.size - size).max(Vector2.ZERO) # stay on the desktop
		position = (get_global_mouse_position() - _grab - par.global_position).clamp(Vector2.ZERO, limit)
