class_name FolderView extends HFlowContainer
## The white area behind the tiles: drop here to move into the open folder, right-click for "New",
## left-click to clear the selection.

signal dropped(dragged: InvFile)
signal context(global_pos: Vector2)
signal cleared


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
