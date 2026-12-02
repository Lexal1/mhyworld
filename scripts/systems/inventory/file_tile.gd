class_name FileTile extends VBoxContainer
## One file or folder in the view. Click selects, double-click opens, right-click opens the menu.

signal opened(file: InvFile)
signal selected(file: InvFile)
signal context(file: InvFile, global_pos: Vector2)
signal dropped(dragged: InvFile, onto: InvFile)

const ICON_SCENE := preload("res://scenes/ui/inventory/file_icon.tscn") ## Drag preview. (Was file_tile.tscn, which isn't a FileIcon.)
const SELECTED_TINT := Color(0.6, 0.72, 1.0)

var file: InvFile ## Set before adding the tile to the tree.

@onready var _icon: FileIcon = $Icon
@onready var _label: Label = $Label


func _ready() -> void:
	tooltip_text = "%s\n%s" % [InventoryUI.type_name(file), InventoryUI.format_size(file.size_bytes())]
	_icon.file = file
	_label.text = file.display_name()
	if file.is_stack(): _label.text += "\nx%d" % file.count


## XP look: blue label with white text (TileLabelSelected in the theme), and the icon tinted blue.
func set_selected(on: bool) -> void:
	_label.theme_type_variation = &"TileLabelSelected" if on else &""
	_icon.modulate = SELECTED_TINT if on else Color.WHITE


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
	var preview: FileIcon = ICON_SCENE.instantiate()
	preview.file = file
	set_drag_preview(preview)
	return {"inv_file": file}


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return data is Dictionary and data.has("inv_file") and data["inv_file"] != file


func _drop_data(_at: Vector2, data: Variant) -> void:
	dropped.emit(data["inv_file"], file)
