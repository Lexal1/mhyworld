class_name PromptView extends VBoxContainer
## One text box with OK / Cancel. Layout: scenes/ui/prompt_view.tscn.
## InventoryUI.ask() puts it in a window and decides what OK does.

signal submitted(text: String)
signal cancelled


## Call after the view is in the tree.
func start(initial: String) -> void:
	%Line.text = initial
	%Line.grab_focus.call_deferred()
	%Line.select_all.call_deferred()


func _on_line_submitted(_text: String) -> void: submitted.emit(%Line.text)

func _on_ok_pressed() -> void: submitted.emit(%Line.text)

func _on_cancel_pressed() -> void: cancelled.emit()
