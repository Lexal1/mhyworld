class_name InventoryUI extends Control
## A Windows XP-style desktop over the player's Inventory.
## This is the shell: desktop, icons, taskbar, start menu, and managing the OSWindows.
## Window contents live in ExplorerView (folders) and in small builders here (notepad, options, prompts).
## Everything is built in code, so inventory.tscn doesn't change.

const GUI_TEX := preload("res://assets/textures/gui.png")
const BLOCK_TEX := preload("res://assets/textures/mhycraftblocks.png")
const FONT := preload("res://assets/resources/consola.ttf")
const ICON_PX := 16.0     ## Size of one icon in gui.png. Adjust if yours differ.
const ICON_ROW_Y := 144.0  ## Where the icon row starts (bottom half of the sheet).
const ICON_SCALE := 2.0
const COMP_TEX := preload("res://assets/textures/components.png")
const COMP_PX := 32.0
## Order matches the sheet. "aer" is unused for now, but it still has to be listed so the later icons line up.
const COMPONENT_ORDER: Array[StringName] = [&"ordo", &"terra", &"aer", &"herba", &"perditio", &"lux", &"metallum"]
const MUSIC_BUS := &"Music"
enum Start { CONTINUE, OPTIONS, DEBUG, SAVE, QUIT }

const EXPLORER_SIZE := Vector2(520, 340)
const FIRST_WINDOW_POS := Vector2(100, 12) ## Leaves the desktop icon column free.
const CASCADE := Vector2(28, 28)           ## Each new window opens a bit down and right of the last.
const ICON_SPACING := 84.0

# XP "Luna" palette
const XP_DESKTOP := Color("3a6ea5")
const XP_FRAME := Color("0054e3")
const XP_BEIGE := Color("ece9d8")
const XP_BORDER := Color("7f9db9")
const XP_SELECT := Color("316ac5")
const XP_LINK := Color("215dc6")
const XP_LINK_HOVER := Color("428eff")
const XP_SIDE := Color("7ba2e7")
const XP_GROUP_HEAD := Color("c6d3f7")
const XP_GROUP_BODY := Color("d6dff7")

enum Icon { FOLDER, TEXT, FILE }
enum Cmd { OPEN, OPEN_NEW, SPLIT, RECYCLE, RENAME, DELETE, NEW_FOLDER, NEW_TEXT, CLOSE }

const CMD_LABEL := {
	Cmd.OPEN: "Open",
	Cmd.OPEN_NEW: "Open in new window",
	Cmd.SPLIT: "Split stack...",
	Cmd.RECYCLE: "Recycle",
	Cmd.RENAME: "Rename",
	Cmd.DELETE: "Delete",
	Cmd.NEW_FOLDER: "New Folder",
	Cmd.NEW_TEXT: "New Text Document",
	Cmd.CLOSE: "Close",
}

@export var player: Node

var _inv: Inventory
var _closing := false

var _desk: ColorRect ## The desktop. Icons and windows are its children, in draw order (last = front).
var _icons: Array[DesktopIcon] = []
var _windows: Array[OSWindow] = []
var _focused: OSWindow
var _task_row: HBoxContainer
var _task_buttons := {} # OSWindow -> Button
var _notepads := {}     # InvFile -> OSWindow, so a file opens in one notepad at a time
var _options_win: OSWindow

var _start_btn: Button
var _start_menu: PopupMenu
var _info: Label
var _clock: Label
var _day_night: DayNight


func _ready() -> void:
	z_index = 100 # the HUD is z 99; without this the crosshair draws over the inventory
	_inv = player.inventory
	_inv.changed.connect(_on_inventory_changed)
	Global.on_resume.connect(hide) # Esc also closes us, via the pause toggle
	_day_night = get_node_or_null("../World/Environment/DayNight") as DayNight
	_build()
	hide()
	open_explorer(_inv.root) # so the first Esc looks like it used to


func _input(event: InputEvent) -> void:
	# Runs before the GUI, so a click anywhere in a window brings it to the front first.
	if not visible or not (event is InputEventMouseButton and event.pressed): return
	if event.button_index != MOUSE_BUTTON_LEFT and event.button_index != MOUSE_BUTTON_RIGHT: return
	var at := get_global_mouse_position()
	for i in range(_desk.get_child_count() - 1, -1, -1): # front to back
		var win := _desk.get_child(i) as OSWindow
		if win != null and win.visible and not win.is_queued_for_deletion() \
				and win.get_global_rect().has_point(at):
			focus_window(win)
			return


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		if visible:
			_close()
		elif not Global.is_paused():
			Global.open_menu()
			$CRT.visible = true
			show()
			_refresh_all() # after show(), because explorers skip work while hidden
		return

	# Explorer shortcuts go to the focused Explorer window.
	if not visible or _start_menu.visible: return
	if not (event is InputEventKey and event.pressed and not event.echo): return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit: return # typing in a prompt or notepad
	var ex := _active_explorer()
	if ex != null and not ex.menu_open() and ex.handle_key(event):
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if not visible: return
	var p := Vector3i(player.position)
	_info.text = "%d, %d, %d" % [p.x, p.y, p.z]
	if is_instance_valid(_day_night): _clock.text = _day_night.get_time(true)


func _close() -> void:
	if _closing: return # the fade-out takes a moment, don't start it twice
	_closing = true
	$CRT.animation.play("tween_out")
	await $CRT.animation.animation_finished
	Global.resume_game() # emits on_resume, which hides us
	$CRT.visible = false
	_closing = false


func _on_inventory_changed() -> void:
	# Explorers refresh themselves. Notepads follow their file: renamed = new title, deleted = closed.
	for key in _notepads.keys():
		var file: InvFile = key
		var win: OSWindow = _notepads[file]
		if not is_instance_valid(win):
			_notepads.erase(file)
		elif not (file.is_inside(_inv.root)):
			close_window(win)
		else:
			win.title = "%s - Notepad" % file.name


#region Theme

static func _box(bg: Color, border := Color.TRANSPARENT, border_w := 0, radius := 0, pad_x := 0, pad_y := 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(border_w)
	s.set_corner_radius_all(radius)
	s.content_margin_left = pad_x + border_w
	s.content_margin_right = pad_x + border_w
	s.content_margin_top = pad_y + border_w
	s.content_margin_bottom = pad_y + border_w
	return s


## The blue title bar fades from light to dark, top to bottom.
static func _title_style() -> StyleBoxTexture:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.12, 0.88, 1.0])
	g.colors = PackedColorArray([Color("3d95ff"), Color("0058ee"), Color("0054e3"), Color("0040c0")])
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill = GradientTexture2D.FILL_LINEAR
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	gt.width = 4
	gt.height = 24
	var s := StyleBoxTexture.new()
	s.texture = gt
	s.content_margin_left = 6
	s.content_margin_right = 4
	s.content_margin_top = 3
	s.content_margin_bottom = 3
	return s


static func _make_theme() -> Theme:
	var t := Theme.new()
	t.default_font = FONT
	t.default_font_size = 12
	t.set_color("font_color", "Label", Color.BLACK)

	# Buttons: beige with a dark blue edge, orange edge on hover.
	t.set_stylebox("normal", "Button", _box(Color("f4f3ee"), Color("003c74"), 1, 3, 8, 2))
	t.set_stylebox("hover", "Button", _box(Color("fff0cf"), Color("f8b330"), 1, 3, 8, 2))
	t.set_stylebox("pressed", "Button", _box(Color("d8d6cc"), Color("003c74"), 1, 3, 8, 2))
	t.set_stylebox("disabled", "Button", _box(Color("f4f3ee"), Color("c9c7ba"), 1, 3, 8, 2))
	t.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		t.set_color(c, "Button", Color.BLACK)
	t.set_color("font_disabled_color", "Button", Color("aca899"))

	# Menu bar buttons: flat, blue when open or hovered.
	var flat := _box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, 6, 2)
	var sel := _box(XP_SELECT, Color.TRANSPARENT, 0, 0, 6, 2)
	for n in ["normal", "focus"]: t.set_stylebox(n, "MenuButton", flat)
	for n in ["hover", "pressed", "hover_pressed"]: t.set_stylebox(n, "MenuButton", sel)
	for n in ["font_color", "font_focus_color"]: t.set_color(n, "MenuButton", Color.BLACK)
	for n in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		t.set_color(n, "MenuButton", Color.WHITE)

	# Drop-down and right-click menus.
	t.set_stylebox("panel", "PopupMenu", _box(Color.WHITE, Color("aca899"), 1, 0, 2, 2))
	t.set_stylebox("hover", "PopupMenu", _box(XP_SELECT, Color.TRANSPARENT, 0, 0, 2, 0))
	t.set_color("font_color", "PopupMenu", Color.BLACK)
	t.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	t.set_color("font_disabled_color", "PopupMenu", Color("aca899"))
	t.set_constant("v_separation", "PopupMenu", 6)

	# Text boxes
	for type in ["LineEdit", "TextEdit"]:
		t.set_stylebox("normal", type, _box(Color.WHITE, XP_BORDER, 1, 0, 4, 2))
		t.set_stylebox("focus", type, _box(Color.WHITE, Color("003c74"), 1, 0, 4, 2))
		t.set_color("font_color", type, Color.BLACK)

	# Green progress bar
	t.set_stylebox("background", "ProgressBar", _box(Color.WHITE, XP_BORDER, 1, 2))
	t.set_stylebox("fill", "ProgressBar", _box(Color("2fc32f"), Color.TRANSPARENT, 0, 1))

	# Popup windows (right-click menus are embedded Windows): same blue frame as our own windows.
	t.set_stylebox("panel", "AcceptDialog", _box(XP_BEIGE, Color.TRANSPARENT, 0, 0, 8, 8))
	var wb := _box(XP_FRAME, XP_FRAME, 3)
	wb.content_margin_top = 22
	wb.expand_margin_top = 26
	t.set_stylebox("embedded_border", "Window", wb)
	t.set_stylebox("embedded_unfocused_border", "Window", wb)
	t.set_color("title_color", "Window", Color.WHITE)
	t.set_constant("title_height", "Window", 22)
	t.set_font_size("title_font_size", "Window", 12)
	return t

#endregion


#region Build

func _build() -> void:
	theme = _make_theme()

	var outer := VBoxContainer.new()
	outer.set_anchors_preset(Control.PRESET_FULL_RECT)
	outer.add_theme_constant_override("separation", 0)
	outer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(outer)

	_desk = ColorRect.new()
	_desk.color = XP_DESKTOP
	_desk.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_desk.clip_contents = true # windows can't spill over the taskbar
	_desk.gui_input.connect(_on_desk_input)
	outer.add_child(_desk)
	outer.add_child(_build_taskbar())

	_build_desktop_icons() # before any window, so windows always draw on top of icons
	_build_start_menu()


func _build_desktop_icons() -> void:
	var defs: Array = [
		[&"inventory", "My Inventory", Icon.FOLDER],
		[&"options", "Options", Icon.FILE],
	]
	if OS.is_debug_build(): defs.push_back([&"debug", "Debugging", Icon.TEXT])
	for i in defs.size():
		var icon := DesktopIcon.new(defs[i][0], defs[i][1], defs[i][2])
		icon.position = Vector2(12, 12 + i * ICON_SPACING)
		icon.picked.connect(_select_icon)
		icon.activated.connect(_open_shortcut)
		_desk.add_child(icon)
		_icons.push_back(icon)


func _on_desk_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_select_icon(null)


func _select_icon(picked: DesktopIcon) -> void:
	for icon in _icons: icon.set_selected(icon == picked)


func _open_shortcut(icon: DesktopIcon) -> void:
	match icon.key:
		&"inventory":
			var existing := _first_explorer()
			if existing != null: focus_window(existing)
			else: open_explorer(_inv.root)
		&"options": open_options()
		&"debug": LimboConsole.toggle_console()

#endregion


#region Windows

## Opens another Explorer window on `folder`.
func open_explorer(folder: InvFile) -> void:
	var view := ExplorerView.new(self, _inv, folder)
	var win := _open_window(view.window_title(), view, EXPLORER_SIZE, _gui_icon(Icon.FOLDER))
	view.title_changed.connect(func(t: String): win.title = t)
	view.close_requested.connect(func(): close_window(win))
	view.refresh()


## One notepad per text file. Opening it again just brings it to the front.
func open_notepad(file: InvFile) -> void:
	var existing: OSWindow = _notepads.get(file)
	if is_instance_valid(existing):
		focus_window(existing)
		return

	var box := VBoxContainer.new()
	var edit := TextEdit.new()
	edit.text = file.text
	edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	edit.custom_minimum_size = Vector2(160, 80)
	box.add_child(edit)
	var row := HBoxContainer.new()
	box.add_child(row)
	var status := Label.new()
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.clip_text = true
	row.add_child(status)
	var save := Button.new()
	save.text = "Save"
	row.add_child(save)

	var win := _open_window("%s - Notepad" % file.name, box, Vector2(360, 260), _gui_icon(Icon.TEXT))
	_notepads[file] = win
	save.pressed.connect(func():
		_inv.set_text(file, edit.text)
		status.text = "Saved." if file.text == edit.text else "Drive full: only part was saved.")


func open_options() -> void:
	if is_instance_valid(_options_win):
		focus_window(_options_win)
		return
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Music volume"
	row.add_child(label)
	var slider := HSlider.new()
	slider.max_value = 1.0
	slider.step = 0.01
	slider.custom_minimum_size.x = 160
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var bus := AudioServer.get_bus_index(MUSIC_BUS)
	if bus >= 0: slider.set_value_no_signal(db_to_linear(AudioServer.get_bus_volume_db(bus)))
	slider.value_changed.connect(_set_music_volume)
	row.add_child(slider)
	_options_win = _open_window("Options", row, Vector2(320, 90), _gui_icon(Icon.FILE), false, true)


## A small text prompt window. `cb` gets the text when OK is pressed.
func ask(title: String, initial: String, cb: Callable) -> void:
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(240, 0)
	var line := LineEdit.new()
	line.text = initial
	box.add_child(line)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(row)
	var ok := Button.new()
	ok.text = "OK"
	var cancel := Button.new()
	cancel.text = "Cancel"
	row.add_child(ok)
	row.add_child(cancel)

	var win := _open_window(title, box, Vector2(270, 100), _gui_icon(Icon.FILE), false, true)
	var submit := func():
		if win.is_queued_for_deletion(): return # Enter and OK in the same frame
		cb.call(line.text)
		close_window(win)
	ok.pressed.connect(submit)
	line.text_submitted.connect(func(_t: String): submit.call())
	cancel.pressed.connect(func(): close_window(win))
	line.grab_focus.call_deferred()
	line.select_all.call_deferred()


func _open_window(title: String, content: Control, win_size: Vector2, icon: Texture2D,
		resizable := true, centered := false) -> OSWindow:
	var win := OSWindow.new(title, content, win_size, icon, resizable)
	_desk.add_child(win) # last child = front
	win.position = _spawn_position(win, centered)
	_windows.push_back(win)
	win.minimize_requested.connect(_on_minimize)
	win.close_requested.connect(close_window)
	win.title_changed.connect(func(_w: OSWindow): _refresh_taskbar())
	_add_task_button(win)
	focus_window(win)
	return win


func _spawn_position(win: OSWindow, centered: bool) -> Vector2:
	var has_layout := _desk.size.x > 100.0 # not laid out yet if the inventory was never shown
	if centered and has_layout:
		return ((_desk.size - win.size) * 0.5).floor()
	var p := FIRST_WINDOW_POS + CASCADE * (_windows.size() % 6)
	if has_layout:
		p.x = clampf(p.x, 0.0, maxf(_desk.size.x - win.size.x, 0.0))
		p.y = clampf(p.y, 0.0, maxf(_desk.size.y - win.size.y, 0.0))
	return p


func focus_window(win: OSWindow) -> void:
	if win == null or win.is_queued_for_deletion(): return
	if win.is_minimized:
		win.restore()
		if win.content is ExplorerView: (win.content as ExplorerView).refresh() # skipped while hidden
	_desk.move_child(win, _desk.get_child_count() - 1)
	_focused = win
	_refresh_taskbar()


func _on_minimize(win: OSWindow) -> void:
	win.minimize()
	if _focused == win: _focused = _top_window()
	_refresh_taskbar()


func close_window(win: OSWindow) -> void:
	if win == null or win.is_queued_for_deletion(): return
	win.hide() # queue_free waits for the end of the frame
	_windows.erase(win)
	for key in _notepads.keys():
		if _notepads[key] == win: _notepads.erase(key)
	if win == _options_win: _options_win = null
	var b: Button = _task_buttons.get(win)
	if b != null: b.queue_free()
	_task_buttons.erase(win)
	win.queue_free()
	if _focused == win: _focused = _top_window()
	_refresh_taskbar()


## The frontmost window that is on screen (not minimized or closing).
func _top_window() -> OSWindow:
	for i in range(_desk.get_child_count() - 1, -1, -1):
		var win := _desk.get_child(i) as OSWindow
		if win != null and win.visible and not win.is_queued_for_deletion(): return win
	return null


func _first_explorer() -> OSWindow:
	for win in _windows:
		if win.content is ExplorerView: return win
	return null


func _active_explorer() -> ExplorerView:
	if _focused != null and not _focused.is_minimized and _focused.content is ExplorerView:
		return _focused.content as ExplorerView
	return null


func _refresh_all() -> void:
	for win in _windows:
		if win.content is ExplorerView: (win.content as ExplorerView).refresh()
	_refresh_taskbar()

#endregion


#region Taskbar

func _build_taskbar() -> Control:
	var bar := PanelContainer.new()
	bar.add_theme_stylebox_override("panel", _title_style())
	var row := HBoxContainer.new()
	bar.add_child(row)

	_start_btn = Button.new()
	_start_btn.text = "start"
	_start_btn.focus_mode = Control.FOCUS_NONE
	_start_btn.add_theme_stylebox_override("normal", _box(Color("3c9a3c"), Color("1f6b1f"), 1, 8, 12, 2))
	_start_btn.add_theme_stylebox_override("hover", _box(Color("4fb84f"), Color("1f6b1f"), 1, 8, 12, 2))
	_start_btn.add_theme_stylebox_override("pressed", _box(Color("2d7a2d"), Color("1f6b1f"), 1, 8, 12, 2))
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		_start_btn.add_theme_color_override(c, Color.WHITE)
	_start_btn.pressed.connect(_open_start_menu)
	row.add_child(_start_btn)

	# Window buttons. A scroll container with no bars, so lots of windows can never widen the taskbar.
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	row.add_child(scroll)
	_task_row = HBoxContainer.new()
	_task_row.add_theme_constant_override("separation", 3)
	scroll.add_child(_task_row)

	# Tray: your coordinates and the in-game time.
	var tray := PanelContainer.new()
	tray.mouse_filter = Control.MOUSE_FILTER_STOP # needed for the tooltip
	tray.tooltip_text = "seed: %s" % Global.world_seed
	tray.add_theme_stylebox_override("panel", _box(Color("1291eb"), Color("0b5cb5"), 1, 0, 6, 2))
	var tray_row := HBoxContainer.new()
	tray_row.add_theme_constant_override("separation", 10)
	tray.add_child(tray_row)
	_info = Label.new()
	_clock = Label.new()
	for l in [_info, _clock]:
		l.add_theme_color_override("font_color", Color.WHITE)
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		tray_row.add_child(l)
	row.add_child(tray)
	return bar


func _add_task_button(win: OSWindow) -> void:
	var b := Button.new()
	b.toggle_mode = true # "pressed" = this window is the focused one
	b.clip_text = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(120, 0)
	b.add_theme_stylebox_override("normal", _box(Color("3c81f3"), Color("1b4fb5"), 1, 3, 6, 2))
	b.add_theme_stylebox_override("hover", _box(Color("5b9bff"), Color("1b4fb5"), 1, 3, 6, 2))
	for n in ["pressed", "hover_pressed"]:
		b.add_theme_stylebox_override(n, _box(Color("1e52b7"), Color("0f3a8a"), 1, 3, 6, 2))
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(c, Color.WHITE)
	b.pressed.connect(func():
		if win.is_minimized or win != _focused: focus_window(win)
		else: _on_minimize(win)) # clicking the focused window's button hides it, like XP
	_task_row.add_child(b)
	_task_buttons[win] = b


func _refresh_taskbar() -> void:
	for key in _task_buttons.keys():
		var win: OSWindow = key
		var b: Button = _task_buttons[win]
		b.text = win.title
		b.tooltip_text = win.title
		b.set_pressed_no_signal(win == _focused and not win.is_minimized)

#endregion


#region Icons

## Folder/text/file sprite, with the block's top texture overlaid for items.
static func make_icon(f: InvFile) -> Control:
	var s := ICON_PX * ICON_SCALE
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(s, s)
	holder.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var base := Icon.FILE
	if f.is_folder(): base = Icon.FOLDER
	elif f.kind == InvFile.Kind.TEXT: base = Icon.TEXT
	holder.add_child(_tex_rect(_gui_icon(base), Vector2.ZERO, Vector2(s, s)))

	if f.kind == InvFile.Kind.ITEM:
		var block_tex := _block_icon(f.item_id)
		if block_tex != null:
			holder.add_child(_tex_rect(block_tex, Vector2(s * 0.25, s * 0.35), Vector2(s, s) * 0.5))
	if f.kind == InvFile.Kind.COMPONENT:
		var comp_tex := _component_icon(f.item_id)
		if comp_tex != null:
			# 32px drawn at 32px, so the pixels stay crisp (no uneven scaling).
			holder.add_child(_tex_rect(comp_tex, Vector2((s - COMP_PX) * 0.5, s - COMP_PX - 2.0), Vector2(COMP_PX, COMP_PX)))
	return holder


## Just the plain sprite from gui.png (for desktop shortcuts).
static func make_gui_icon(kind: int) -> Control:
	var s := ICON_PX * ICON_SCALE
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(s, s)
	holder.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(_tex_rect(_gui_icon(kind), Vector2.ZERO, Vector2(s, s)))
	return holder


static func _tex_rect(tex: Texture2D, pos: Vector2, sz: Vector2) -> TextureRect:
	var r := TextureRect.new()
	r.texture = tex
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE # before size, or the texture size wins
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.position = pos
	r.size = sz
	return r


static func _gui_icon(i: int) -> AtlasTexture:
	var t := AtlasTexture.new()
	t.atlas = GUI_TEX
	t.region = Rect2(i * ICON_PX, ICON_ROW_Y, ICON_PX, ICON_PX)
	return t


static func _block_icon(id: StringName) -> AtlasTexture:
	var b: Block = BlockRegistry.get_by_id(id)
	if b == null: return null

	# Non-cube blocks draw themselves with a sprite, so use that image.
	if not b.render_cube and b is SceneBlock:
		for c in b.components:
			if c is SpriteComponent:
				var st := AtlasTexture.new()
				st.atlas = c.texture
				st.region = c.region # already in pixels, no tile maths needed
				return st

	if b.atlas_position == null: return null
	var tile := BLOCK_TEX.get_size() / Global.TEXTURE_ATLAS_SIZE
	var t := AtlasTexture.new()
	t.atlas = BLOCK_TEX
	t.region = Rect2(b.atlas_position.TOP * tile, tile)
	return t


static func _component_icon(id: StringName) -> AtlasTexture:
	var i := COMPONENT_ORDER.find(id)
	if i < 0: return null # unknown component: just shows the plain file sprite
	var t := AtlasTexture.new()
	t.atlas = COMP_TEX
	t.region = Rect2(i * COMP_PX, 0, COMP_PX, COMP_PX)
	return t

#endregion


#region Inner controls

## One file or folder in an Explorer view. Click selects, double-click opens, right-click opens the menu.
class FileTile extends VBoxContainer:
	signal opened(file: InvFile)
	signal selected(file: InvFile)
	signal context(file: InvFile, global_pos: Vector2)
	signal dropped(dragged: InvFile, onto: InvFile)

	var file: InvFile
	var _icon: Control
	var _label: Label

	func _init(f: InvFile) -> void:
		file = f
		tooltip_text = "%s\n%s" % [InventoryUI.type_name(f), InventoryUI.format_size(f.size_bytes())]
		mouse_filter = Control.MOUSE_FILTER_STOP
		custom_minimum_size = Vector2(80, 0)
		add_theme_constant_override("separation", 2)

		_icon = InventoryUI.make_icon(f)
		add_child(_icon)

		_label = Label.new()
		_label.text = f.display_name()
		if f.is_stack(): _label.text += "\nx%d" % f.count
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		_label.custom_minimum_size.x = 80
		_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_label)

	## XP look: blue label with white text, and the icon tinted blue.
	func set_selected(on: bool) -> void:
		if on:
			var box := StyleBoxFlat.new()
			box.bg_color = InventoryUI.XP_SELECT
			_label.add_theme_stylebox_override("normal", box)
			_label.add_theme_color_override("font_color", Color.WHITE)
			_icon.modulate = Color(0.6, 0.72, 1.0)
		else:
			_label.remove_theme_stylebox_override("normal")
			_label.remove_theme_color_override("font_color")
			_icon.modulate = Color.WHITE

	func _gui_input(event: InputEvent) -> void:
		if not (event is InputEventMouseButton and event.pressed): return
		if event.button_index == MOUSE_BUTTON_LEFT:
			selected.emit(file)
			if event.double_click: opened.emit(file)
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			selected.emit(file)
			context.emit(file, event.global_position)

	func _get_drag_data(_at: Vector2) -> Variant:
		selected.emit(file)
		set_drag_preview(InventoryUI.make_icon(file))
		return {"inv_file": file}

	func _can_drop_data(_at: Vector2, data: Variant) -> bool:
		return data is Dictionary and data.has("inv_file") and data["inv_file"] != file

	func _drop_data(_at: Vector2, data: Variant) -> void:
		dropped.emit(data["inv_file"], file)


## The white area behind the tiles: drop here to move into the open folder, right-click for "New",
## left-click to clear the selection.
class FolderView extends HFlowContainer:
	signal dropped(dragged: InvFile)
	signal context(global_pos: Vector2)
	signal cleared

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _gui_input(event: InputEvent) -> void:
		if not (event is InputEventMouseButton and event.pressed): return
		if event.button_index == MOUSE_BUTTON_LEFT:
			cleared.emit()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			cleared.emit()
			context.emit(event.global_position)

	func _can_drop_data(_at: Vector2, data: Variant) -> bool:
		return data is Dictionary and data.has("inv_file")

	func _drop_data(_at: Vector2, data: Variant) -> void:
		dropped.emit(data["inv_file"])


## A shortcut on the desktop. Click selects, drag moves it, double-click opens it.
class DesktopIcon extends VBoxContainer:
	signal picked(icon: DesktopIcon)
	signal activated(icon: DesktopIcon)

	var key: StringName ## Which shortcut this is. InventoryUI decides what opening it does.

	var _icon: Control
	var _label: Label
	var _dragging := false
	var _grab := Vector2.ZERO ## Where inside the icon the mouse grabbed it.

	func _init(p_key: StringName, text: String, kind: int) -> void:
		key = p_key
		mouse_filter = Control.MOUSE_FILTER_STOP
		custom_minimum_size = Vector2(72, 0)
		add_theme_constant_override("separation", 2)

		_icon = InventoryUI.make_gui_icon(kind)
		add_child(_icon)

		_label = Label.new()
		_label.text = text
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_label.custom_minimum_size.x = 72
		_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_label.add_theme_color_override("font_color", Color.WHITE)
		_label.add_theme_color_override("font_shadow_color", Color.BLACK) # readable on any wallpaper
		_label.add_theme_constant_override("shadow_offset_x", 1)
		_label.add_theme_constant_override("shadow_offset_y", 1)
		add_child(_label)

	func set_selected(on: bool) -> void:
		if on:
			var box := StyleBoxFlat.new()
			box.bg_color = InventoryUI.XP_SELECT
			_label.add_theme_stylebox_override("normal", box)
			_icon.modulate = Color(0.6, 0.72, 1.0)
		else:
			_label.remove_theme_stylebox_override("normal")
			_icon.modulate = Color.WHITE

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

#endregion


#region Start menu

func _build_start_menu() -> void:
	_start_menu = PopupMenu.new()
	_start_menu.add_item("Continue", Start.CONTINUE)
	_start_menu.add_item("Options", Start.OPTIONS)
	if OS.is_debug_build():
		_start_menu.add_item("Debugging", Start.DEBUG)
	_start_menu.add_item("Save", Start.SAVE)
	_start_menu.set_item_disabled(_start_menu.get_item_index(Start.SAVE), true) # nothing to call yet
	_start_menu.add_separator()
	_start_menu.add_item("Quit", Start.QUIT)
	_start_menu.id_pressed.connect(_on_start_item)
	add_child(_start_menu)


func _open_start_menu() -> void:
	_start_menu.reset_size()
	var p := Vector2i(_start_btn.global_position)
	var h := int(_start_menu.get_contents_minimum_size().y)
	_start_menu.popup(Rect2i(p.x, p.y - h, 0, 0)) # opens upwards, like XP


func _on_start_item(id: int) -> void:
	match id:
		Start.CONTINUE: _close()
		Start.OPTIONS: open_options()
		Start.DEBUG: LimboConsole.toggle_console()
		Start.QUIT: _quit_to_title()


func _set_music_volume(v: float) -> void:
	var bus := AudioServer.get_bus_index(MUSIC_BUS)
	if bus < 0: return
	AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(v, 0.0001)))
	AudioServer.set_bus_mute(bus, v <= 0.0)


## Moved over from pause_menu.gd.
func _quit_to_title() -> void:
	Global.gameIsQuitting = true
	$"../World".process_mode = Node.PROCESS_MODE_DISABLED # stop queuing new chunk tasks
	Global.Tasks.force_wait_for_tasks()
	await get_tree().process_frame # let already-queued deferred calls run (they can add tasks)
	Global.Tasks.force_wait_for_tasks()
	Global.gameIsQuitting = false
	Global.paused = false
	Global.state = Global.GameState.TITLE
	get_tree().change_scene_to_file("res://scenes/title_screen.tscn")

#endregion


static func type_name(f: InvFile) -> String:
	match f.kind:
		InvFile.Kind.FOLDER: return "File Folder"
		InvFile.Kind.ITEM: return "Item stack"
		InvFile.Kind.COMPONENT: return "Component stack"
	return "Text Document"


## Formats a size in bytes as B, KB, MB or GB (1024 steps).
static func format_size(bytes: int) -> String:
	if bytes >= Inventory.GB: return "%s GB" % _trim(bytes / float(Inventory.GB))
	if bytes >= Inventory.MB: return "%s MB" % _trim(bytes / float(Inventory.MB))
	if bytes >= Inventory.KB: return "%s KB" % _trim(bytes / float(Inventory.KB))
	return "%d B" % bytes


## One decimal place, but no trailing ".0" ("2 MB", not "2.0 MB").
static func _trim(v: float) -> String:
	return ("%.1f" % v).trim_suffix(".0")
