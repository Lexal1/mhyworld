class_name ExplorerView extends VBoxContainer
## The contents of ONE Explorer window. Layout: scenes/ui/explorer_view.tscn.
## This script only fills it with data and reacts to clicks.
## Any number can be open. They share the player's Inventory, but each keeps its own folder and history.

signal title_changed(text: String)
signal close_requested

const Cmd = InventoryUI.Cmd

@export var tile_scene: PackedScene      ## file_tile.tscn
@export var task_link_scene: PackedScene ## task_link.tscn

var shell: InventoryUI ## For prompts, notepads and opening more windows.
var current: InvFile
var selected: InvFile ## Single selection, like clicking a file in Explorer.

var _inv: Inventory
var _ctx: InvFile ## File the context menu was opened on (null = empty space).
var _back: Array[InvFile] = []
var _forward: Array[InvFile] = []
var _dynamic_links: Array[LinkButton] = [] ## Task links that depend on the selection.

@onready var _file_menu: MenuButton = %FileMenu
@onready var _edit_menu: MenuButton = %EditMenu
@onready var _back_btn: Button = %Back
@onready var _fwd_btn: Button = %Forward
@onready var _up_btn: Button = %Up
@onready var _address: LineEdit = %Address
@onready var _go_btn: Button = %Go
@onready var _view: FolderView = %View
@onready var _task_links: VBoxContainer = %TaskLinks
@onready var _new_folder_link: LinkButton = %NewFolderLink
@onready var _new_text_link: LinkButton = %NewTextLink
@onready var _places_group: Control = %PlacesGroup
@onready var _drive_link: LinkButton = %DriveLink
@onready var _parent_link: LinkButton = %ParentLink
@onready var _detail_name: Label = %DetailName
@onready var _detail_info: Label = %DetailInfo
@onready var _drive_bar: ProgressBar = %DriveBar
@onready var _drive_usage: Label = %DriveUsage
@onready var _st_count: Label = %StatusCount
@onready var _st_sel: Label = %StatusSel
@onready var _st_free: Label = %StatusFree
@onready var _menu: PopupMenu = %ContextMenu


## Call before adding the view to the tree.
func setup(p_shell: InventoryUI, p_inv: Inventory, start: InvFile) -> void:
	shell = p_shell
	_inv = p_inv
	current = start


func _ready() -> void:
	_hook_menu(_file_menu, _fill_file_menu)
	_hook_menu(_edit_menu, _fill_edit_menu)

	_back_btn.pressed.connect(_go_back)
	_fwd_btn.pressed.connect(_go_forward)
	_up_btn.pressed.connect(_go_up)
	_up_btn.set_drag_forwarding(Callable(), _can_drop_up, _drop_up)
	_address.text_submitted.connect(_go_path)
	_go_btn.pressed.connect(func(): _go_path(_address.text))

	_view.dropped.connect(func(dragged: InvFile): _inv.move(dragged, current))
	_view.context.connect(func(pos: Vector2): _show_menu(null, pos))
	_view.cleared.connect(func(): _select(null))

	_new_folder_link.pressed.connect(func(): _do(Cmd.NEW_FOLDER, null))
	_new_text_link.pressed.connect(func(): _do(Cmd.NEW_TEXT, null))
	_drive_link.pressed.connect(func(): _go(_inv.root))
	_parent_link.pressed.connect(_go_up)
	_menu.id_pressed.connect(func(id: int): _do(id, _ctx))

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
		KEY_DELETE: _do(Cmd.DELETE, selected)
		KEY_F2: _do(Cmd.RENAME, selected)
		KEY_ENTER, KEY_KP_ENTER: _do(Cmd.OPEN, selected)
		KEY_BACKSPACE: _go_up()
		_: return false
	return true


## File/Edit items depend on what's selected, so they're filled each time the menu opens.
func _hook_menu(m: MenuButton, fill: Callable) -> void:
	var p := m.get_popup()
	p.about_to_popup.connect(func():
		p.clear()
		fill.call(p))
	p.id_pressed.connect(func(id: int): _do(id, selected))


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
	var t: FileTile = tile_scene.instantiate()
	t.file = f # before add_child: the tile reads it in _ready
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
		if t is FileTile: t.set_selected(t.file == f)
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


## The blue task pane. The groups are in the scene; only the selection links and numbers change here.
func _refresh_side() -> void:
	for l in _dynamic_links:
		_task_links.remove_child(l)
		l.queue_free()
	_dynamic_links.clear()
	if selected != null:
		for cmd in _actions_for(selected):
			_add_task_link(_task_text(cmd, selected), func(): _do(cmd, selected))

	_places_group.visible = current.parent != null

	var shown := selected if selected != null else current
	_detail_name.text = shown.display_name() if shown.parent != null else "Drive (C:)"
	var info := InventoryUI.type_name(shown) + "\nSize: " + InventoryUI.format_size(shown.size_bytes())
	if shown.is_stack(): info += "\nQuantity: %d" % shown.count
	_detail_info.text = info

	_drive_bar.max_value = _inv.capacity
	_drive_bar.value = _inv.used()
	_drive_usage.text = "%s used\n%s total" % [
		InventoryUI.format_size(_inv.used()), InventoryUI.format_size(_inv.capacity)]


func _add_task_link(text: String, cb: Callable) -> void:
	var l: LinkButton = task_link_scene.instantiate()
	l.text = text
	l.pressed.connect(cb)
	_task_links.add_child(l)
	_dynamic_links.push_back(l)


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


#region Menus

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
	elif Inventory.transmute_rule(dragged, onto) != null: # same as adding it in-world, in bulk
		var t := Inventory.transmute_rule(dragged, onto)
		if _inv.transmute(dragged, onto) == 0:
			_note("Need %d %s per %s, and room for the result." % [t.amount, dragged.item_id, onto.item_id])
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
func _do(cmd: int, f: InvFile) -> void:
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
