class_name InventoryUI extends Control
## Windows XP style Explorer window over the player's Inventory.
## Layout: scenes/inventory.tscn. Look: assets/resources/theme_xp.tres.
## This script only fills the window with data and reacts to clicks.

const MUSIC_BUS := &"Music"
enum Start { CONTINUE, OPTIONS, DEBUG, SAVE, QUIT }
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
@export var tile_scene: PackedScene      ## file_tile.tscn
@export var task_link_scene: PackedScene ## task_link.tscn

var _inv: Inventory
var _current: InvFile
var _selected: InvFile ## Single selection, like clicking a file in Explorer.
var _ctx: InvFile      ## File the context menu was opened on (null = empty space)
var _back: Array[InvFile] = []
var _forward: Array[InvFile] = []
var _closing := false
var _prompt_cb := Callable()
var _edit_file: InvFile
var _dynamic_links: Array[LinkButton] = [] ## Task links that depend on the selection.

@onready var _title: Label = %Title
@onready var _close_btn: Button = %Close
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
@onready var _start_btn: Button = %StartButton
@onready var _info: Label = %Info
@onready var _menu: PopupMenu = %ContextMenu
@onready var _prompt: ConfirmationDialog = %Prompt
@onready var _prompt_line: LineEdit = %PromptLine
@onready var _editor: ConfirmationDialog = %Editor
@onready var _edit_text: TextEdit = %EditText
@onready var _start_menu: PopupMenu = %StartMenu
@onready var _options: AcceptDialog = %Options
@onready var _music_slider: HSlider = %MusicSlider


func _ready() -> void:
	z_index = 100 # the HUD is z 99; without this the crosshair draws over the inventory
	_inv = player.inventory
	_current = _inv.root
	_inv.changed.connect(_refresh)
	Global.on_resume.connect(hide) # Esc also closes us, via the pause toggle
	_connect_ui()
	if not OS.is_debug_build():
		_start_menu.remove_item(_start_menu.get_item_index(Start.DEBUG))
	_refresh()
	hide()


## Hooks the scene's nodes up to the code below. The nodes themselves live in inventory.tscn.
func _connect_ui() -> void:
	_close_btn.pressed.connect(_close)
	_hook_menu(_file_menu, _fill_file_menu)
	_hook_menu(_edit_menu, _fill_edit_menu)

	_back_btn.pressed.connect(_go_back)
	_fwd_btn.pressed.connect(_go_forward)
	_up_btn.pressed.connect(_go_up)
	_up_btn.set_drag_forwarding(Callable(), _can_drop_up, _drop_up)
	_address.text_submitted.connect(_go_path)
	_go_btn.pressed.connect(func(): _go_path(_address.text))

	_view.dropped.connect(func(dragged: InvFile): _inv.move(dragged, _current))
	_view.context.connect(func(pos: Vector2): _show_menu(null, pos))
	_view.cleared.connect(func(): _select(null))

	_new_folder_link.pressed.connect(func(): _do(Cmd.NEW_FOLDER, null))
	_new_text_link.pressed.connect(func(): _do(Cmd.NEW_TEXT, null))
	_drive_link.pressed.connect(func(): _go(_inv.root))
	_parent_link.pressed.connect(_go_up)

	_start_btn.pressed.connect(_open_start_menu)
	_start_menu.id_pressed.connect(_on_start_item)
	_menu.id_pressed.connect(func(id: int): _do(id, _ctx))
	_prompt.register_text_enter(_prompt_line)
	_prompt.confirmed.connect(func(): _prompt_cb.call(_prompt_line.text))
	_editor.confirmed.connect(func(): _inv.set_text(_edit_file, _edit_text.text))
	_music_slider.value_changed.connect(_set_music_volume)


## File/Edit items depend on what's selected, so they're filled each time the menu opens.
func _hook_menu(m: MenuButton, fill: Callable) -> void:
	var p := m.get_popup()
	p.about_to_popup.connect(func():
		p.clear()
		fill.call(p))
	p.id_pressed.connect(func(id: int): _do(id, _selected))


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


func _process(_delta: float) -> void:
	if visible:
		_info.text = "seed:%s  xyz:%s" % [Global.world_seed, Vector3i(player.position)]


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
	var t: FileTile = tile_scene.instantiate()
	t.file = f # before add_child: the tile reads it in _ready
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


## The blue task pane. The groups are in the scene; only the selection links and numbers change here.
func _refresh_side() -> void:
	for l in _dynamic_links:
		_task_links.remove_child(l)
		l.queue_free()
	_dynamic_links.clear()
	if _selected != null:
		for cmd in _actions_for(_selected):
			_add_task_link(_task_text(cmd, _selected), func(): _do(cmd, _selected))

	_places_group.visible = _current.parent != null

	var shown := _selected if _selected != null else _current
	_detail_name.text = shown.display_name() if shown.parent != null else "Drive (C:)"
	var info := type_name(shown) + "\nSize: " + format_size(shown.size_bytes())
	if shown.is_stack(): info += "\nQuantity: %d" % shown.count
	_detail_info.text = info

	_drive_bar.max_value = _inv.capacity
	_drive_bar.value = _inv.used()
	_drive_usage.text = "%s used\n%s total" % [format_size(_inv.used()), format_size(_inv.capacity)]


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
		Cmd.SPLIT: return "Split this stack"
		Cmd.RECYCLE: return "Recycle this stack"
		Cmd.RENAME: return "Rename this %s" % noun
		Cmd.DELETE: return "Delete this %s" % noun
	return CMD_LABEL.get(cmd, "")

#endregion


#region Menus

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


#region Start menu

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
	get_tree().change_scene_to_file("res://scenes/ui/title_screen.tscn")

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
