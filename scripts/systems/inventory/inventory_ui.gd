class_name InventoryUI extends Control
## Windows XP style Explorer window over the player's Inventory.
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
enum Cmd { OPEN, SPLIT, RECYCLE, RENAME, DELETE, NEW_FOLDER, NEW_TEXT, CLOSE }

const CMD_LABEL := {
	Cmd.OPEN: "Open",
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
var _current: InvFile
var _selected: InvFile ## Single selection, like clicking a file in Explorer.
var _ctx: InvFile      ## File the context menu was opened on (null = empty space)
var _back: Array[InvFile] = []
var _forward: Array[InvFile] = []
var _closing := false

var _title: Label
var _back_btn: Button
var _fwd_btn: Button
var _up_btn: Button
var _address: LineEdit
var _side: VBoxContainer
var _view: FolderView
var _st_count: Label
var _st_sel: Label
var _st_free: Label
var _menu: PopupMenu
var _prompt: ConfirmationDialog
var _prompt_line: LineEdit
var _prompt_cb := Callable()
var _editor: ConfirmationDialog
var _edit_text: TextEdit
var _edit_file: InvFile
var _start_btn: Button
var _start_menu: PopupMenu
var _info: Label
var _options: AcceptDialog
var _music_slider: HSlider

func _ready() -> void:
	z_index = 100 # the HUD is z 99; without this the crosshair draws over the inventory
	_inv = player.inventory
	_current = _inv.root
	_inv.changed.connect(_refresh)
	Global.on_resume.connect(hide) # Esc also closes us, via the pause toggle
	_build()
	_refresh()
	hide()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		if visible:
			_close()
		elif not Global.is_paused():
			Global.open_menu()
			$CRT.visible = true
			show()
			_refresh() # after show(), because _refresh skips work while hidden
		return

	# Explorer shortcuts. Skipped while a dialog or menu is up, so they can't hit the file behind it.
	if not visible or _dialog_open(): return
	if not (event is InputEventKey and event.pressed and not event.echo): return
	match event.keycode:
		KEY_DELETE: _do(Cmd.DELETE, _selected)
		KEY_F2: _do(Cmd.RENAME, _selected)
		KEY_ENTER, KEY_KP_ENTER: _do(Cmd.OPEN, _selected)
		KEY_BACKSPACE: _go_up()
		_: return
	get_viewport().set_input_as_handled()


func _dialog_open() -> bool:
	return _prompt.visible or _editor.visible or _menu.visible or _start_menu.visible or _options.visible


func _close() -> void:
	if _closing: return # the fade-out takes a moment, don't start it twice
	_closing = true
	$CRT.animation.play("tween_out")
	await $CRT.animation.animation_finished
	Global.resume_game() # emits on_resume, which hides us
	$CRT.visible = false
	_closing = false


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

	# Dialogs (rename box, notepad): beige body, blue title bar.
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

	var desktop := ColorRect.new()
	desktop.color = XP_DESKTOP
	desktop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(desktop)

	var outer := VBoxContainer.new()
	outer.set_anchors_preset(Control.PRESET_FULL_RECT)
	outer.add_theme_constant_override("separation", 0)
	add_child(outer)

	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 6)
	outer.add_child(margin)

	var frame := PanelContainer.new()
	frame.add_theme_stylebox_override("panel", _box(XP_FRAME, XP_FRAME, 3))
	margin.add_child(frame)

	var window := VBoxContainer.new()
	window.add_theme_constant_override("separation", 0)
	frame.add_child(window)
	window.add_child(_build_title_bar())

	var body_panel := PanelContainer.new()
	body_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_panel.add_theme_stylebox_override("panel", _box(XP_BEIGE, Color.TRANSPARENT, 0, 0, 4, 4))
	window.add_child(body_panel)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 3)
	body_panel.add_child(body)
	body.add_child(_build_menu_bar())
	body.add_child(_build_toolbar())
	body.add_child(_build_main())
	body.add_child(_build_status_bar())
	outer.add_child(_build_taskbar())

	_build_popups()


func _build_title_bar() -> Control:
	var bar := PanelContainer.new()
	bar.add_theme_stylebox_override("panel", _title_style())
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	bar.add_child(row)

	var icon := _tex_rect(_gui_icon(Icon.FOLDER), Vector2.ZERO, Vector2(16, 16))
	icon.custom_minimum_size = Vector2(16, 16)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon)

	_title = Label.new()
	_title.add_theme_color_override("font_color", Color.WHITE)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_title)

	var close := Button.new()
	close.text = "X"
	close.focus_mode = Control.FOCUS_NONE
	close.custom_minimum_size = Vector2(20, 20)
	close.add_theme_stylebox_override("normal", _box(Color("e0482b"), Color.WHITE, 1, 3))
	close.add_theme_stylebox_override("hover", _box(Color("f56a4d"), Color.WHITE, 1, 3))
	close.add_theme_stylebox_override("pressed", _box(Color("b53219"), Color.WHITE, 1, 3))
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		close.add_theme_color_override(c, Color.WHITE)
	close.pressed.connect(_close)
	row.add_child(close)
	return bar


func _build_menu_bar() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	row.add_child(_make_menu("File", _fill_file_menu))
	row.add_child(_make_menu("Edit", _fill_edit_menu))
	return row


func _make_menu(title: String, fill: Callable) -> MenuButton:
	var m := MenuButton.new()
	m.text = title
	m.focus_mode = Control.FOCUS_NONE
	var p := m.get_popup()
	p.about_to_popup.connect(func():
		p.clear()
		fill.call(p))
	p.id_pressed.connect(func(id: int): _do(id, _selected))
	return m


func _fill_file_menu(p: PopupMenu) -> void:
	var valid := _actions_for(_selected)
	p.add_item(CMD_LABEL[Cmd.NEW_FOLDER], Cmd.NEW_FOLDER)
	p.add_item(CMD_LABEL[Cmd.NEW_TEXT], Cmd.NEW_TEXT)
	p.add_separator()
	p.add_item(CMD_LABEL[Cmd.OPEN], Cmd.OPEN)
	p.set_item_disabled(p.item_count - 1, not valid.has(Cmd.OPEN))
	p.add_separator()
	p.add_item(CMD_LABEL[Cmd.CLOSE], Cmd.CLOSE)


func _fill_edit_menu(p: PopupMenu) -> void:
	var valid := _actions_for(_selected)
	for cmd in [Cmd.RENAME, Cmd.DELETE, Cmd.RECYCLE, Cmd.SPLIT]:
		p.add_item(CMD_LABEL[cmd], cmd)
		p.set_item_disabled(p.item_count - 1, not valid.has(cmd))


func _build_toolbar() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)

	_back_btn = _toolbar_button("Back", _go_back)
	_fwd_btn = _toolbar_button("Forward", _go_forward)
	_up_btn = _toolbar_button("Up", _go_up)
	_up_btn.tooltip_text = "Up one level (drop items here to move them up)"
	_up_btn.set_drag_forwarding(Callable(), _can_drop_up, _drop_up)
	row.add_child(_back_btn)
	row.add_child(_fwd_btn)
	row.add_child(_up_btn)
	row.add_child(VSeparator.new())

	var label := Label.new()
	label.text = "Address"
	row.add_child(label)

	_address = LineEdit.new()
	_address.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_address.text_submitted.connect(_go_path)
	row.add_child(_address)

	row.add_child(_toolbar_button("Go", func(): _go_path(_address.text)))
	return row


func _toolbar_button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	return b


func _build_main() -> Control:
	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 4)

	# Left task pane
	var side_panel := PanelContainer.new()
	side_panel.custom_minimum_size = Vector2(176, 0)
	side_panel.add_theme_stylebox_override("panel", _box(XP_SIDE, Color.TRANSPARENT, 0, 0, 6, 6))
	row.add_child(side_panel)
	var side_scroll := ScrollContainer.new()
	side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side_panel.add_child(side_scroll)
	_side = VBoxContainer.new()
	_side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_side.add_theme_constant_override("separation", 8)
	side_scroll.add_child(_side)

	# File area
	var view_panel := PanelContainer.new()
	view_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view_panel.add_theme_stylebox_override("panel", _box(Color.WHITE, XP_BORDER, 1, 0, 2, 2))
	row.add_child(view_panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	view_panel.add_child(scroll)

	_view = FolderView.new()
	_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL # empty space must accept drops and clicks
	_view.add_theme_constant_override("h_separation", 6)
	_view.add_theme_constant_override("v_separation", 6)
	_view.dropped.connect(func(dragged: InvFile): _inv.move(dragged, _current))
	_view.context.connect(func(pos: Vector2): _show_menu(null, pos))
	_view.cleared.connect(func(): _select(null))
	scroll.add_child(_view)
	return row


func _build_status_bar() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	_st_count = _status_label()
	_st_sel = _status_label()
	_st_free = _status_label()
	_st_free.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_st_count)
	row.add_child(_st_sel)
	row.add_child(_st_free)
	return row


func _status_label() -> Label:
	var l := Label.new()
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.clip_text = true
	l.add_theme_stylebox_override("normal", _box(XP_BEIGE, Color("aca899"), 1, 0, 4, 1))
	return l


func _build_popups() -> void:
	_menu = PopupMenu.new()
	_menu.id_pressed.connect(func(id: int): _do(id, _ctx))
	add_child(_menu)

	_prompt = ConfirmationDialog.new()
	_prompt_line = LineEdit.new()
	_prompt.add_child(_prompt_line)
	_prompt.register_text_enter(_prompt_line)
	_prompt.confirmed.connect(func(): _prompt_cb.call(_prompt_line.text))
	add_child(_prompt)

	# Opening a text file shows a little Notepad.
	_editor = ConfirmationDialog.new()
	_editor.ok_button_text = "Save"
	_editor.cancel_button_text = "Close"
	_edit_text = TextEdit.new()
	_editor.add_child(_edit_text)
	_editor.confirmed.connect(func(): _inv.set_text(_edit_file, _edit_text.text))
	add_child(_editor)
	_build_start_menu()

#endregion


#region Refresh

func _refresh() -> void:
	if not is_visible_in_tree(): return
	if _selected != null and not _current.children.has(_selected): _selected = null

	_title.text = _current.name if _current.parent != null else "Drive (C:)"
	_address.text = _current.path()
	_back_btn.disabled = _back.is_empty()
	_fwd_btn.disabled = _forward.is_empty()
	_up_btn.disabled = _current.parent == null

	for c in _view.get_children():
		_view.remove_child(c) # out of the layout now, freed at end of frame
		c.queue_free()

	var sorted := _current.children.duplicate()
	sorted.sort_custom(func(a: InvFile, b: InvFile) -> bool:
		if a.is_folder() != b.is_folder(): return a.is_folder() # folders first
		return a.display_name() < b.display_name())
	for f in sorted:
		_add_tile(f)

	_refresh_side()
	_refresh_status()


func _add_tile(f: InvFile) -> void:
	var t := FileTile.new(f)
	t.opened.connect(_open)
	t.selected.connect(_select)
	t.context.connect(_show_menu)
	t.dropped.connect(_on_dropped)
	_view.add_child(t)
	t.set_selected(f == _selected)


func _select(f: InvFile) -> void:
	get_viewport().gui_release_focus() # so keys like Delete reach us, not the address bar
	_selected = f
	for t in _view.get_children():
		if t is FileTile: t.set_selected(t.file == f)
	_refresh_side()
	_refresh_status()


func _refresh_status() -> void:
	var n := _current.children.size()
	_st_count.text = "%d object%s" % [n, "" if n == 1 else "s"]
	_st_sel.text = InventoryUI.format_size(_selected.size_bytes()) if _selected != null else ""
	_st_free.text = "Free space: %s" % InventoryUI.format_size(_inv.free_space())


## Shown in the middle of the status bar until the next refresh.
func _note(msg: String) -> void:
	_st_sel.text = msg


## The blue task pane on the left. Its links depend on what's selected, like in Explorer.
func _refresh_side() -> void:
	for c in _side.get_children():
		_side.remove_child(c)
		c.queue_free()

	var tasks := _group("File and Folder Tasks")
	_link(tasks, "Make a new folder", func(): _do(Cmd.NEW_FOLDER, null))
	_link(tasks, "Make a new text file", func(): _do(Cmd.NEW_TEXT, null))
	if _selected != null:
		for cmd in _actions_for(_selected):
			_link(tasks, _task_text(cmd, _selected), func(): _do(cmd, _selected))

	if _current.parent != null:
		var places := _group("Other Places")
		_link(places, "Drive (C:)", func(): _go(_inv.root))
		_link(places, "Parent folder", _go_up)

	var details := _group("Details")
	var shown := _selected if _selected != null else _current
	var d_name := Label.new()
	d_name.text = shown.display_name() if shown.parent != null else "Drive (C:)"
	d_name.add_theme_color_override("font_color", XP_LINK)
	_wrap_label(d_name)
	details.add_child(d_name)
	var info := Label.new()
	info.text = type_name(shown) + "\nSize: " + format_size(shown.size_bytes())
	if shown.is_stack(): info.text += "\nQuantity: %d" % shown.count
	_wrap_label(info)
	details.add_child(info)

	var drive := _group("Drive (C:)")
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.max_value = _inv.capacity
	bar.value = _inv.used()
	bar.custom_minimum_size = Vector2(0, 14)
	drive.add_child(bar)
	var usage := Label.new()
	usage.text = "%s used\n%s total" % [format_size(_inv.used()), format_size(_inv.capacity)]
	_wrap_label(usage)
	drive.add_child(usage)


## One collapsed-style box: blue header, light body. Returns the body to add things to.
func _group(title: String) -> VBoxContainer:
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 0)
	var head := PanelContainer.new()
	head.add_theme_stylebox_override("panel", _box(XP_GROUP_HEAD, Color.TRANSPARENT, 0, 3, 8, 4))
	var l := Label.new()
	l.text = title
	l.add_theme_color_override("font_color", XP_LINK)
	head.add_child(l)
	wrap.add_child(head)

	var body_panel := PanelContainer.new()
	body_panel.add_theme_stylebox_override("panel", _box(XP_GROUP_BODY, Color.WHITE, 1, 0, 8, 6))
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 4)
	body_panel.add_child(body)
	wrap.add_child(body_panel)
	_side.add_child(wrap)
	return body


func _link(body: Control, text: String, cb: Callable) -> void:
	var l := LinkButton.new()
	l.text = text
	l.underline = LinkButton.UNDERLINE_MODE_ON_HOVER
	l.focus_mode = Control.FOCUS_NONE
	l.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	l.add_theme_color_override("font_color", XP_LINK)
	l.add_theme_color_override("font_hover_color", XP_LINK_HOVER)
	l.pressed.connect(cb)
	body.add_child(l)


func _wrap_label(l: Label) -> void:
	l.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = 100


func _task_text(cmd: int, f: InvFile) -> String:
	var noun := "folder" if f.is_folder() else ("file" if f.kind == InvFile.Kind.TEXT else "stack")
	match cmd:
		Cmd.OPEN: return "Open this %s" % noun
		Cmd.SPLIT: return "Split this stack"
		Cmd.RECYCLE: return "Recycle this stack"
		Cmd.RENAME: return "Rename this %s" % noun
		Cmd.DELETE: return "Delete this %s" % noun
	return CMD_LABEL.get(cmd, "")

#endregion


#region Navigation

func _alive(f: InvFile) -> bool:
	return f == _inv.root or f.is_inside(_inv.root) # false if it was deleted since


func _go(f: InvFile, record := true) -> void:
	if f == null or not f.is_folder() or f == _current: return
	if record:
		_back.push_back(_current)
		_forward.clear()
	_current = f
	_selected = null
	_refresh()


func _go_back() -> void:
	while not _back.is_empty():
		var f: InvFile = _back.pop_back()
		if not _alive(f): continue
		_forward.push_back(_current)
		_current = f
		_selected = null
		_refresh()
		return


func _go_forward() -> void:
	while not _forward.is_empty():
		var f: InvFile = _forward.pop_back()
		if not _alive(f): continue
		_back.push_back(_current)
		_current = f
		_selected = null
		_refresh()
		return


func _go_up() -> void:
	if _current.parent != null: _go(_current.parent)


## Types a path like C:\Notes\Ideas into the address bar. Bad paths just reset the box.
func _go_path(path_text: String) -> void:
	var target := _resolve(path_text)
	if target == null:
		_address.text = _current.path()
		_note("Can't find that folder.")
		return
	_go(target)
	_address.text = _current.path()
	_address.release_focus()


func _resolve(path_text: String) -> InvFile:
	var parts := path_text.strip_edges().replace("/", "\\").split("\\", false)
	if parts.is_empty() or parts[0].to_lower() != _inv.root.name.to_lower(): return null
	var f := _inv.root
	for i in range(1, parts.size()):
		var next: InvFile = null
		for c in f.children:
			if c.is_folder() and c.name.to_lower() == parts[i].to_lower():
				next = c
				break
		if next == null: return null
		f = next
	return f


func _can_drop_up(_at: Vector2, data: Variant) -> bool:
	return _current.parent != null and data is Dictionary and data.has("inv_file")


func _drop_up(_at: Vector2, data: Variant) -> void:
	_inv.move(data["inv_file"], _current.parent)

#endregion


#region Actions

func _open(f: InvFile) -> void:
	if f.is_folder():
		_go(f)
	elif f.kind == InvFile.Kind.TEXT:
		_edit_file = f
		_editor.title = "%s - Notepad" % f.name
		_edit_text.text = f.text
		_editor.popup_centered(Vector2i(420, 320))


func _on_dropped(dragged: InvFile, onto: InvFile) -> void:
	if onto.is_folder():
		_inv.move(dragged, onto)
	elif onto.is_stack() and dragged.is_stack() and onto.kind == dragged.kind and onto.item_id == dragged.item_id:
		_inv.merge(dragged, onto)
	else:
		_inv.move(dragged, onto.parent) # dropped on a plain file: same folder as it


## What can be done to `f`. The right-click menu, Edit menu, task pane and keys all use this.
func _actions_for(f: InvFile) -> Array[int]:
	var a: Array[int] = []
	if f == null: return a
	if f.is_folder() or f.kind == InvFile.Kind.TEXT: a.push_back(Cmd.OPEN)
	if f.is_stack() and f.count > 1: a.push_back(Cmd.SPLIT)
	if f.kind == InvFile.Kind.ITEM:
		var b: Block = BlockRegistry.get_by_id(f.item_id)
		if b != null and not b.recycle.is_empty(): a.push_back(Cmd.RECYCLE)
	if not f.is_stack():
		a.push_back(Cmd.RENAME)
		if not f.contains_stacks(): a.push_back(Cmd.DELETE)
	return a


func _show_menu(f: InvFile, pos: Vector2) -> void:
	_ctx = f
	_menu.clear()
	if f != null:
		for cmd in _actions_for(f):
			_menu.add_item(CMD_LABEL[cmd], cmd)
	else:
		_menu.add_item(CMD_LABEL[Cmd.NEW_FOLDER], Cmd.NEW_FOLDER)
		_menu.add_item(CMD_LABEL[Cmd.NEW_TEXT], Cmd.NEW_TEXT)
	if _menu.item_count > 0:
		_menu.popup(Rect2i(Vector2i(pos), Vector2i.ZERO))


## Runs `cmd` on `f`. Ignores it if `f` can't take that action right now.
func _do(cmd: int, f: InvFile) -> void:
	match cmd:
		Cmd.NEW_FOLDER:
			_ask("New folder", "New Folder", func(t: String): _select(_inv.make_folder(_current, t)))
			return
		Cmd.NEW_TEXT:
			_ask("New text file", "note.txt", func(t: String):
				var made := _inv.make_text(_current, t)
				if made == null: _note("Not enough free space on the drive.")
				else: _select(made))
			return
		Cmd.CLOSE:
			_close()
			return

	if f == null or not _actions_for(f).has(cmd): return
	match cmd:
		Cmd.OPEN:
			_open(f)
		Cmd.RECYCLE:
			if not _inv.recycle(f): _note("Not enough free space to recycle.")
		Cmd.SPLIT:
			_ask("Split off how many? (1-%d)" % (f.count - 1), "1",
				func(t: String): _inv.split(f, t.to_int()))
		Cmd.RENAME:
			_ask("Rename", f.name, func(t: String): _inv.rename(f, t))
		Cmd.DELETE:
			_inv.delete(f)


func _ask(title: String, initial: String, cb: Callable) -> void:
	_prompt.title = title
	_prompt_line.text = initial
	_prompt_cb = cb
	_prompt.popup_centered(Vector2i(260, 100))
	_prompt_line.grab_focus()
	_prompt_line.select_all()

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

## One file or folder in the view. Click selects, double-click opens, right-click opens the menu.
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

#endregion


#region Start menu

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

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	_info = Label.new() # what the old pause menu label showed
	_info.add_theme_color_override("font_color", Color.WHITE)
	_info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_info)
	return bar


func _process(_delta: float) -> void:
	if visible:
		_info.text = "seed:%s  xyz:%s" % [Global.world_seed, Vector3i(player.position)]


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

	_options = AcceptDialog.new()
	_options.title = "Options"
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Music volume"
	row.add_child(label)
	_music_slider = HSlider.new()
	_music_slider.max_value = 1.0
	_music_slider.step = 0.01
	_music_slider.custom_minimum_size.x = 160
	_music_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_music_slider.value_changed.connect(_set_music_volume)
	row.add_child(_music_slider)
	_options.add_child(row)
	add_child(_options)


func _open_start_menu() -> void:
	_start_menu.reset_size()
	var p := Vector2i(_start_btn.global_position)
	var h := int(_start_menu.get_contents_minimum_size().y)
	_start_menu.popup(Rect2i(p.x, p.y - h, 0, 0)) # opens upwards, like XP


func _on_start_item(id: int) -> void:
	match id:
		Start.CONTINUE: _close()
		Start.OPTIONS:
			var bus := AudioServer.get_bus_index(MUSIC_BUS)
			if bus >= 0:
				_music_slider.set_value_no_signal(db_to_linear(AudioServer.get_bus_volume_db(bus)))
			_options.popup_centered(Vector2i(300, 100))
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
