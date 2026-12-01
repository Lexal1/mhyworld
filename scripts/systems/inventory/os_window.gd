class_name OSWindow extends PanelContainer
## A window on the inventory desktop. Layout: scenes/ui/os_window.tscn (content goes into %Content).
## Drag the title bar to move it, the bottom-right corner to resize.
## Bringing it to the front and the taskbar button are InventoryUI's job. This only asks (via signals).

signal minimize_requested(win: OSWindow)
signal close_requested(win: OSWindow)
signal title_changed(win: OSWindow)

const KEEP_ON_SCREEN := 64.0 ## Pixels of the title bar that must stay inside the desktop.
const GRIP := 12.0

@export var title := "":
	set(value):
		if value == title: return
		title = value
		if is_node_ready(): %Title.text = value
		title_changed.emit(self)
@export var icon: Texture2D
@export var resizable := true
@export var minimum_window_size := Vector2(200, 100)

var content: Control
var is_minimized := false

var _dragging := false
var _drag_from := Vector2.ZERO
var _start_pos := Vector2.ZERO
var _resizing := false
var _resize_from := Vector2.ZERO
var _start_size := Vector2.ZERO


func _ready() -> void:
	%Title.text = title
	%Icon.texture = icon
	%Icon.visible = icon != null
	%GripRow.visible = resizable
	%Grip.draw.connect(_draw_grip)


## Puts a scene's root inside the window. Call after the window is in the tree.
func set_content(c: Control) -> void:
	content = c
	%Content.add_child(c)


func minimize() -> void:
	is_minimized = true
	hide()


func restore() -> void:
	is_minimized = false
	show()


func _on_minimize_pressed() -> void: minimize_requested.emit(self)

func _on_close_pressed() -> void: close_requested.emit(self)


func _draw_grip() -> void:
	for i in 3:
		var o := 3.0 + i * 3.0
		%Grip.draw_line(Vector2(GRIP, GRIP - o), Vector2(GRIP - o, GRIP), Color("aca899"))


#region Moving and resizing
# Godot keeps sending mouse motion to the control that was pressed, even outside it,
# so a fast drag can't "escape" the title bar.

func _on_bar_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		if _dragging:
			_drag_from = get_global_mouse_position()
			_start_pos = position
	elif event is InputEventMouseMotion and _dragging:
		position = _clamped(_start_pos + get_global_mouse_position() - _drag_from)


func _on_grip_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_resizing = event.pressed
		if _resizing:
			_resize_from = get_global_mouse_position()
			_start_size = size
	elif event is InputEventMouseMotion and _resizing:
		var target := _start_size + get_global_mouse_position() - _resize_from
		var par := get_parent_control()
		var limit := par.size - position if par != null else Vector2(99999, 99999)
		size = target.max(minimum_window_size).min(limit.max(minimum_window_size))


## Keeps the title bar reachable, so a window can't be lost off-screen.
func _clamped(p: Vector2) -> Vector2:
	var par := get_parent_control()
	if par == null: return p
	return Vector2(
		clampf(p.x, KEEP_ON_SCREEN - size.x, par.size.x - KEEP_ON_SCREEN),
		clampf(p.y, 0.0, maxf(par.size.y - 24.0, 0.0)))

#endregion
