class_name InventoryUI extends Control
## The inventory "desktop". Layout: scenes/ui/inventory.tscn. Look: assets/resources/theme_xp.tres.
## This is the shell: it opens and stacks windows, runs the taskbar and reacts to the start menu.
## Window contents are their own scenes: ExplorerView, NotepadView, OptionsView, PromptView.

enum Start { CONTINUE, OPTIONS, DEBUG, SAVE, QUIT }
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

const EXPLORER_SIZE := Vector2(520, 340)
const FIRST_WINDOW_POS := Vector2(100, 12) ## Leaves the desktop icon column free.
const CASCADE := Vector2(28, 28)           ## Each new window opens a bit down and right of the last.

@export var player: Node
@export_group("Scenes")
@export var window_scene: PackedScene
@export var explorer_scene: PackedScene
@export var notepad_scene: PackedScene
@export var options_scene: PackedScene
@export var prompt_scene: PackedScene
@export var task_button_scene: PackedScene

var _inv: Inventory
var _closing := false
var _icons: Array[DesktopIcon] = []
var _windows: Array[OSWindow] = []
var _focused: OSWindow
var _task_buttons := {} # OSWindow -> Button
var _notepads := {}     # InvFile -> OSWindow, so a file opens in one notepad at a time
var _options_win: OSWindow
var _day_night: DayNight

@onready var _desk: ColorRect = %Desk
@onready var _icon_layer: Control = %Icons
@onready var _window_layer: Control = %Windows ## Child order = draw order (last is in front).
@onready var _task_box: HBoxContainer = %TaskButtons
@onready var _start_btn: Button = %StartButton
@onready var _start_menu: PopupMenu = %StartMenu
@onready var _tray: Control = %Tray
@onready var _info: Label = %Info
@onready var _clock: Label = %Clock
@onready var _taskbar: Control = $Outer/Taskbar
@onready var _strip: HotbarStrip = %HotbarStrip


func _ready() -> void:
	z_index = 100 # the HUD is z 99; without this the crosshair draws over the inventory
	_inv = player.inventory
	_strip.setup(player.hotbar, _inv)
	for c: Control in [_taskbar, _start_btn, _tray, _task_box.get_parent()]:
		_make_hotbar_drop(c)
	_inv.changed.connect(_on_inventory_changed)
	Global.on_resume.connect(hide) # Esc also closes us, via the pause toggle
	_day_night = get_node_or_null("../World/Environment/DayNight") as DayNight
	_tray.tooltip_text = "seed: %s" % Global.world_seed

	if not OS.is_debug_build():
		_start_menu.remove_item(_start_menu.get_item_index(Start.DEBUG))
		%DebugIcon.free()
	for c in _icon_layer.get_children():
		if c is DesktopIcon:
			c.picked.connect(_select_icon)
			c.activated.connect(_open_shortcut)
			_icons.push_back(c)

	hide()
	open_explorer(_inv.root) # so the first Esc looks like it used to


func _input(event: InputEvent) -> void:
	# Runs before the GUI, so a click anywhere in a window brings it to the front first.
	if not visible or not (event is InputEventMouseButton and event.pressed): return
	if event.button_index != MOUSE_BUTTON_LEFT and event.button_index != MOUSE_BUTTON_RIGHT: return
	var at := get_global_mouse_position()
	for i in range(_window_layer.get_child_count() - 1, -1, -1): # front to back
		var win := _window_layer.get_child(i) as OSWindow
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
			$AnimationPlayer.play("fade_in")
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
	$AnimationPlayer.play("fade_out")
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
		elif not file.is_inside(_inv.root):
			close_window(win)
		else:
			win.title = "%s - Notepad" % file.name


#region Desktop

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


#region Opening windows

## Opens another Explorer window on `folder`.
func open_explorer(folder: InvFile) -> void:
	var view: ExplorerView = explorer_scene.instantiate()
	view.setup(self, _inv, folder)
	var win := _open_window(view.window_title(), view, EXPLORER_SIZE, FileIcon.Icon.FOLDER)
	view.title_changed.connect(func(t: String): win.title = t)
	view.close_requested.connect(func(): close_window(win))
	view.refresh()


## One notepad per text file. Opening it again just brings it to the front.
func open_notepad(file: InvFile) -> void:
	var existing: OSWindow = _notepads.get(file)
	if is_instance_valid(existing):
		focus_window(existing)
		return
	var view: NotepadView = notepad_scene.instantiate()
	var win := _open_window("%s - Notepad" % file.name, view, Vector2(360, 260), FileIcon.Icon.TEXT)
	view.load_text(file.text)
	_notepads[file] = win
	view.save_requested.connect(func(text: String):
		_inv.set_text(file, text) # may keep only part of it if the drive is full
		view.show_status("Saved." if file.text == text else "Drive full: only part was saved."))


func open_options() -> void:
	if is_instance_valid(_options_win):
		focus_window(_options_win)
		return
	_options_win = _open_window("Options", options_scene.instantiate(), Vector2(400, 120),
		FileIcon.Icon.FILE, false, true)


## A small text prompt window. `cb` gets the text when OK is pressed.
func ask(title: String, initial: String, cb: Callable) -> void:
	var view: PromptView = prompt_scene.instantiate()
	var win := _open_window(title, view, Vector2(270, 100), FileIcon.Icon.FILE, false, true)
	view.start(initial)
	view.submitted.connect(func(text: String):
		if win.is_queued_for_deletion(): return # Enter and OK in the same frame
		cb.call(text)
		close_window(win))
	view.cancelled.connect(func(): close_window(win))

#endregion


#region Window management

func _open_window(title: String, content: Control, win_size: Vector2, icon_kind: int,
		resizable := true, centered := false) -> OSWindow:
	var win: OSWindow = window_scene.instantiate()
	win.title = title
	win.icon = FileIcon._gui_icon(icon_kind)
	win.resizable = resizable
	win.size = win_size
	_window_layer.add_child(win)
	win.set_content(content) # after add_child: the window's nodes exist now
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
	_window_layer.move_child(win, _window_layer.get_child_count() - 1)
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
	for i in range(_window_layer.get_child_count() - 1, -1, -1):
		var win := _window_layer.get_child(i) as OSWindow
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

func _add_task_button(win: OSWindow) -> void:
	var b: Button = task_button_scene.instantiate()
	_make_hotbar_drop(b)
	b.pressed.connect(func():
		if win.is_minimized or win != _focused: focus_window(win)
		else: _on_minimize(win)) # clicking the focused window's button hides it, like XP
	_task_box.add_child(b)
	_task_buttons[win] = b


func _refresh_taskbar() -> void:
	for key in _task_buttons.keys():
		var win: OSWindow = key
		var b: Button = _task_buttons[win]
		b.text = win.title
		b.tooltip_text = win.title
		b.set_pressed_no_signal(win == _focused and not win.is_minimized) # "pressed" = focused

func _make_hotbar_drop(c: Control) -> void:
	c.set_drag_forwarding(Callable(), _can_drop_on_taskbar, _drop_on_taskbar)


func _can_drop_on_taskbar(_at: Vector2, data: Variant) -> bool:
	return data is Dictionary and data.has("inv_file") and (data["inv_file"] as InvFile).is_stack()


func _drop_on_taskbar(_at: Vector2, data: Variant) -> void:
	var f := data["inv_file"] as InvFile
	player.hotbar.assign(f.item_id, f.kind)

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
		Start.OPTIONS: open_options()
		Start.DEBUG: LimboConsole.toggle_console()
		Start.QUIT: _quit_to_title()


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
		InvFile.Kind.TOOL: return "Tool"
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
