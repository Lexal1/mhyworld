class_name OSWindow extends PanelContainer
## A window on the inventory desktop. Drag the title bar to move it, the bottom-right corner to resize.
## Bringing it to the front and the taskbar button are InventoryUI's job. This only asks (via signals).

signal minimize_requested(win: OSWindow)
signal close_requested(win: OSWindow)
signal title_changed(win: OSWindow)

const GRIP := 12.0
const KEEP_ON_SCREEN := 64.0 ## Pixels of the title bar that must stay inside the desktop.

var content: Control
var is_minimized := false
var resizable := true
var minimum_window_size := Vector2(200, 100)
var title := "":
	set(value):
		if value == title: return
		title = value
		if _title_label != null: _title_label.text = value
		title_changed.emit(self)

var _title_label: Label
var _dragging := false
var _drag_from := Vector2.ZERO
var _start_pos := Vector2.ZERO
var _resizing := false
var _resize_from := Vector2.ZERO
var _start_size := Vector2.ZERO


func _init(p_title: String, p_content: Control, p_size: Vector2, p_icon: Texture2D = null, p_resizable := true) -> void:
	content = p_content
	resizable = p_resizable
	add_theme_stylebox_override("panel", InventoryUI._box(InventoryUI.XP_FRAME, InventoryUI.XP_FRAME, 3))

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	add_child(box)
	box.add_child(_build_bar(p_icon))

	var body := PanelContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_stylebox_override("panel", InventoryUI._box(InventoryUI.XP_BEIGE, Color.TRANSPARENT, 0, 0, 4, 4))
	body.add_child(content)
	box.add_child(body)
	if resizable: box.add_child(_build_grip())

	title = p_title
	size = p_size


func minimize() -> void:
	is_minimized = true
	hide()


func restore() -> void:
	is_minimized = false
	show()


#region Build

func _build_bar(p_icon: Texture2D) -> Control:
	var bar := PanelContainer.new()
	bar.add_theme_stylebox_override("panel", InventoryUI._title_style())
	bar.gui_input.connect(_on_bar_input)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE # so presses reach the bar
	bar.add_child(row)

	if p_icon != null:
		var icon := TextureRect.new()
		icon.texture = p_icon
		icon.custom_minimum_size = Vector2(16, 16)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_SCALE
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(icon)

	_title_label = Label.new()
	_title_label.add_theme_color_override("font_color", Color.WHITE)
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.clip_text = true # a long title must not make the window wider
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_title_label)

	row.add_child(_title_button("_", Color("2a6df0"), Color("5b93ff"), Color("1b4fb5"),
		func(): minimize_requested.emit(self)))
	row.add_child(_title_button("X", Color("e0482b"), Color("f56a4d"), Color("b53219"),
		func(): close_requested.emit(self)))
	return bar


func _title_button(text: String, normal: Color, hover: Color, pressed: Color, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(20, 20)
	b.add_theme_stylebox_override("normal", InventoryUI._box(normal, Color.WHITE, 1, 3))
	b.add_theme_stylebox_override("hover", InventoryUI._box(hover, Color.WHITE, 1, 3))
	b.add_theme_stylebox_override("pressed", InventoryUI._box(pressed, Color.WHITE, 1, 3))
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(c, Color.WHITE)
	b.pressed.connect(cb)
	return b


func _build_grip() -> Control:
	var strip := PanelContainer.new()
	strip.add_theme_stylebox_override("panel", InventoryUI._box(InventoryUI.XP_BEIGE))
	var row := HBoxContainer.new()
	strip.add_child(row)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(spacer)

	var grip := Control.new()
	grip.custom_minimum_size = Vector2(GRIP, GRIP)
	grip.mouse_default_cursor_shape = Control.CURSOR_FDIAGSIZE
	grip.draw.connect(func():
		for i in 3:
			var o := 3.0 + i * 3.0
			grip.draw_line(Vector2(GRIP, GRIP - o), Vector2(GRIP - o, GRIP), Color("aca899")))
	grip.gui_input.connect(_on_grip_input)
	row.add_child(grip)
	return strip

#endregion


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
