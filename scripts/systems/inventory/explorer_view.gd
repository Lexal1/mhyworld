class_name ExplorerView extends VBoxContainer
## The contents of ONE Explorer window: menu bar, toolbar, task pane, file area, status bar.
## Any number can be open. They share the player's Inventory, but each keeps its own folder and history.

signal title_changed(text: String)
signal close_requested

const Cmd = InventoryUI.Cmd

var shell: InventoryUI ## For prompts, notepads and opening more windows.
var current: InvFile
var selected: InvFile ## Single selection, like clicking a file in Explorer.

var _inv: Inventory
var _ctx: InvFile ## File the context menu was opened on (null = empty space).
var _back: Array[InvFile] = []
var _forward: Array[InvFile] = []

var _back_btn: Button
var _fwd_btn: Button
var _up_btn: Button
var _address: LineEdit
var _side: VBoxContainer
var _view: InventoryUI.FolderView
var _st_count: Label
var _st_sel: Label
var _st_free: Label
var _menu: PopupMenu


func _init(p_shell: InventoryUI, p_inv: Inventory, start: InvFile) -> void:
	shell = p_shell
	_inv = p_inv
	current = start
	add_theme_constant_override("separation", 3)
	add_child(_build_menu_bar())
	add_child(_build_toolbar())
	add_child(_build_main())
	add_child(_build_status_bar())

	_menu = PopupMenu.new()
	_menu.id_pressed.connect(func(id: int): do_command(id, _ctx))
	add_child(_menu)

	_inv.changed.connect(refresh)


func _exit_tree() -> void:
	# The inventory outlives this window, so stop listening or it would call a freed node.
	if _inv != null and _inv.changed.is_connected(refresh):
		_inv.changed.disconnect(refresh)


func window_title() -> String:
	return current.name if current.parent != null else "Drive (C:)"


func menu_open() -> bool:
	return _menu.visible


## Keyboard shortcuts. Returns true if the key was used.
func handle_key(event: InputEventKey) -> bool:
	match event.keycode:
		KEY_DELETE: do_command(Cmd.DELETE, selected)
		KEY_F2: do_command(Cmd.RENAME, selected)
		KEY_ENTER, KEY_KP_ENTER: do_command(Cmd.OPEN, selected)
		KEY_BACKSPACE: _go_up()
		_: return false
	return true


#region Build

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
	p.id_pressed.connect(func(id: int): do_command(id, selected))
	return m


func _fill_file_menu(p: PopupMenu) -> void:
	var valid := _actions_for(selected)
	p.add_item(InventoryUI.CMD_LABEL[Cmd.NEW_FOLDER], Cmd.NEW_FOLDER)
	p.add_item(InventoryUI.CMD_LABEL[Cmd.NEW_TEXT], Cmd.NEW_TEXT)
	p.add_separator()
	for cmd in [Cmd.OPEN, Cmd.OPEN_NEW]:
		p.add_item(InventoryUI.CMD_LABEL[cmd], cmd)
		p.set_item_disabled(p.item_count - 1, not valid.has(cmd))
	p.add_separator()
	p.add_item(InventoryUI.CMD_LABEL[Cmd.CLOSE], Cmd.CLOSE)


func _fill_edit_menu(p: PopupMenu) -> void:
	var valid := _actions_for(selected)
	for cmd in [Cmd.RENAME, Cmd.DELETE, Cmd.RECYCLE, Cmd.SPLIT]:
		p.add_item(InventoryUI.CMD_LABEL[cmd], cmd)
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
	side_panel.custom_minimum_size = Vector2(160, 0)
	side_panel.add_theme_stylebox_override("panel", InventoryUI._box(InventoryUI.XP_SIDE, Color.TRANSPARENT, 0, 0, 6, 6))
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
	view_panel.add_theme_stylebox_override("panel", InventoryUI._box(Color.WHITE, InventoryUI.XP_BORDER, 1, 0, 2, 2))
	row.add_child(view_panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	view_panel.add_child(scroll)

	_view = InventoryUI.FolderView.new()
	_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL # empty space must accept drops and clicks
	_view.add_theme_constant_override("h_separation", 6)
	_view.add_theme_constant_override("v_separation", 6)
	_view.dropped.connect(func(dragged: InvFile): _inv.move(dragged, current))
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
	l.add_theme_stylebox_override("normal", InventoryUI._box(InventoryUI.XP_BEIGE, Color("aca899"), 1, 0, 4, 1))
	return l

#endregion


#region Refresh

func refresh() -> void:
	if not is_visible_in_tree(): return # hidden or minimized: the shell refreshes us when we come back
	if not _alive(current): current = _inv.root # our folder was deleted
	if selected != null and not current.children.has(selected): selected = null

	title_changed.emit(window_title())
	if not _address.has_focus(): _address.text = current.path() # don't wipe what's being typed
	_back_btn.disabled = _back.is_empty()
	_fwd_btn.disabled = _forward.is_empty()
	_up_btn.disabled = current.parent == null

	for c in _view.get_children():
		_view.remove_child(c) # out of the layout now, freed at end of frame
		c.queue_free()

	var sorted := current.children.duplicate()
	sorted.sort_custom(func(a: InvFile, b: InvFile) -> bool:
		if a.is_folder() != b.is_folder(): return a.is_folder() # folders first
		return a.display_name() < b.display_name())
	for f in sorted:
		_add_tile(f)

	_refresh_side()
	_refresh_status()


func _add_tile(f: InvFile) -> void:
	var t := InventoryUI.FileTile.new(f)
	t.opened.connect(_open)
	t.selected.connect(_select)
	t.context.connect(_show_menu)
	t.dropped.connect(_on_dropped)
	_view.add_child(t)
	t.set_selected(f == selected)


func _select(f: InvFile) -> void:
	get_viewport().gui_release_focus() # so keys like Delete reach us, not the address bar
	selected = f
	for t in _view.get_children():
		if t is InventoryUI.FileTile: t.set_selected(t.file == f)
	_refresh_side()
	_refresh_status()


func _refresh_status() -> void:
	var n := current.children.size()
	_st_count.text = "%d object%s" % [n, "" if n == 1 else "s"]
	_st_sel.text = InventoryUI.format_size(selected.size_bytes()) if selected != null else ""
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
	_link(tasks, "Make a new folder", func(): do_command(Cmd.NEW_FOLDER, null))
	_link(tasks, "Make a new text file", func(): do_command(Cmd.NEW_TEXT, null))
	if selected != null:
		for cmd in _actions_for(selected):
			_link(tasks, _task_text(cmd, selected), func(): do_command(cmd, selected))

	if current.parent != null:
		var places := _group("Other Places")
		_link(places, "Drive (C:)", func(): _go(_inv.root))
		_link(places, "Parent folder", _go_up)

	var details := _group("Details")
	var shown := selected if selected != null else current
	var d_name := Label.new()
	d_name.text = shown.display_name() if shown.parent != null else "Drive (C:)"
	d_name.add_theme_color_override("font_color", InventoryUI.XP_LINK)
	_wrap_label(d_name)
	details.add_child(d_name)
	var info := Label.new()
	info.text = InventoryUI.type_name(shown) + "\nSize: " + InventoryUI.format_size(shown.size_bytes())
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
	usage.text = "%s used\n%s total" % [InventoryUI.format_size(_inv.used()), InventoryUI.format_size(_inv.capacity)]
	_wrap_label(usage)
	drive.add_child(usage)


## One box: blue header, light body. Returns the body to add things to.
func _group(title: String) -> VBoxContainer:
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 0)
	var head := PanelContainer.new()
	head.add_theme_stylebox_override("panel", InventoryUI._box(InventoryUI.XP_GROUP_HEAD, Color.TRANSPARENT, 0, 3, 8, 4))
	var l := Label.new()
	l.text = title
	l.add_theme_color_override("font_color", InventoryUI.XP_LINK)
	head.add_child(l)
	wrap.add_child(head)

	var body_panel := PanelContainer.new()
	body_panel.add_theme_stylebox_override("panel", InventoryUI._box(InventoryUI.XP_GROUP_BODY, Color.WHITE, 1, 0, 8, 6))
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
	l.add_theme_color_override("font_color", InventoryUI.XP_LINK)
	l.add_theme_color_override("font_hover_color", InventoryUI.XP_LINK_HOVER)
	l.pressed.connect(cb)
	body.add_child(l)


func _wrap_label(l: Label) -> void:
	l.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = 90


func _task_text(cmd: int, f: InvFile) -> String:
	var noun := "folder" if f.is_folder() else ("file" if f.kind == InvFile.Kind.TEXT else "stack")
	match cmd:
		Cmd.OPEN: return "Open this %s" % noun
		Cmd.OPEN_NEW: return "Open in a new window"
		Cmd.SPLIT: return "Split this stack"
		Cmd.RECYCLE: return "Recycle this stack"
		Cmd.RENAME: return "Rename this %s" % noun
		Cmd.DELETE: return "Delete this %s" % noun
	return InventoryUI.CMD_LABEL.get(cmd, "")

#endregion


#region Navigation

func _alive(f: InvFile) -> bool:
	return f == _inv.root or f.is_inside(_inv.root) # false if it was deleted since


func _go(f: InvFile, record := true) -> void:
	if f == null or not f.is_folder() or f == current: return
	if record:
		_back.push_back(current)
		_forward.clear()
	current = f
	selected = null
	refresh()


func _go_back() -> void:
	while not _back.is_empty():
		var f: InvFile = _back.pop_back()
		if not _alive(f): continue
		_forward.push_back(current)
		current = f
		selected = null
		refresh()
		return


func _go_forward() -> void:
	while not _forward.is_empty():
		var f: InvFile = _forward.pop_back()
		if not _alive(f): continue
		_back.push_back(current)
		current = f
		selected = null
		refresh()
		return


func _go_up() -> void:
	if current.parent != null: _go(current.parent)


## Types a path like C:\Notes\Ideas into the address bar. Bad paths just reset the box.
func _go_path(path_text: String) -> void:
	var target := _resolve(path_text)
	if target == null:
		_address.text = current.path()
		_note("Can't find that folder.")
		return
	_go(target)
	_address.text = current.path()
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
	return current.parent != null and data is Dictionary and data.has("inv_file")


func _drop_up(_at: Vector2, data: Variant) -> void:
	_inv.move(data["inv_file"], current.parent)

#endregion


#region Actions

func _open(f: InvFile) -> void:
	if f.is_folder():
		_go(f)
	elif f.kind == InvFile.Kind.TEXT:
		shell.open_notepad(f)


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
	if f.is_folder(): a.push_back(Cmd.OPEN_NEW)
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
			_menu.add_item(InventoryUI.CMD_LABEL[cmd], cmd)
	else:
		_menu.add_item(InventoryUI.CMD_LABEL[Cmd.NEW_FOLDER], Cmd.NEW_FOLDER)
		_menu.add_item(InventoryUI.CMD_LABEL[Cmd.NEW_TEXT], Cmd.NEW_TEXT)
	if _menu.item_count > 0:
		_menu.popup(Rect2i(Vector2i(pos), Vector2i.ZERO))


## Runs `cmd` on `f`. Ignores it if `f` can't take that action right now.
func do_command(cmd: int, f: InvFile) -> void:
	match cmd:
		Cmd.NEW_FOLDER:
			var here := current # the prompt is a window now, so you may navigate before pressing OK
			shell.ask("New folder", "New Folder", func(t: String): _select(_inv.make_folder(here, t)))
			return
		Cmd.NEW_TEXT:
			var here := current
			shell.ask("New text file", "note.txt", func(t: String):
				var made := _inv.make_text(here, t)
				if made == null: _note("Not enough free space on the drive.")
				else: _select(made))
			return
		Cmd.CLOSE:
			close_requested.emit()
			return

	if f == null or not _actions_for(f).has(cmd): return
	match cmd:
		Cmd.OPEN:
			_open(f)
		Cmd.OPEN_NEW:
			shell.open_explorer(f)
		Cmd.RECYCLE:
			if not _inv.recycle(f): _note("Not enough free space to recycle.")
		Cmd.SPLIT:
			shell.ask("Split off how many? (1-%d)" % (f.count - 1), "1",
				func(t: String): _inv.split(f, t.to_int()))
		Cmd.RENAME:
			shell.ask("Rename", f.name, func(t: String): _inv.rename(f, t))
		Cmd.DELETE:
			_inv.delete(f)

#endregion
