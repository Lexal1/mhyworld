class_name NotepadView extends VBoxContainer
## A text editor for one InvFile. Layout: scenes/ui/notepad_view.tscn.
## It only edits text. InventoryUI decides how saving works (the drive may be full).

signal save_requested(text: String)


## Call after the view is in the tree.
func load_text(text: String) -> void:
	%Edit.text = text


func show_status(msg: String) -> void:
	%Status.text = msg


func _on_save_pressed() -> void:
	save_requested.emit(%Edit.text)
