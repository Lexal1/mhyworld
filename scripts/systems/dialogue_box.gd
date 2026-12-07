class_name DialogueBox extends PanelContainer
## Text box at the bottom of the screen with a typewriter effect.
## `speaker` is whoever owns the current line, so two occupants can't fight over the box.

@export var chars_per_second := 40.0

var speaker: Node

@onready var _label: Label = $Label
var _progress := 0.0
var _typing := false


func show_line(who: Node, text: String) -> void:
	speaker = who
	_label.text = text
	_label.visible_characters = 0
	_progress = 0.0
	_typing = true
	show()


func is_typing() -> bool: return _typing


## Finishes the current line instantly.
func skip() -> void:
	_typing = false
	_label.visible_characters = -1


func close() -> void:
	_typing = false
	speaker = null
	hide()


func _process(delta: float) -> void:
	if not _typing: return
	_progress += chars_per_second * delta
	if _progress >= _label.text.length():
		skip()
	else:
		_label.visible_characters = int(_progress)
