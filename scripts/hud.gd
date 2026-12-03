class_name HUD extends Control

@onready var ver: Label = $Ver
@onready var fps: Label = $FPS
@onready var crosshair: Crosshair = $MarginContainer/Control/Crosshair
@onready var hotbar_ui: HotbarUI = $Hotbar
@onready var underwater_tint: ColorRect = $UnderwaterTint

var dialogue: DialogueBox


func _ready() -> void:
	dialogue = DialogueBox.new()
	add_child(dialogue)
	if OS.is_debug_build():
		ver.text = "Mhyworld c." + GitStatus.get_hash_string()
	else:
		ver.text = "Mhyworld a" + ProjectSettings.get_setting("application/config/version")


func _process(_delta: float) -> void:
	fps.text = "%d FPS" % Engine.get_frames_per_second()


func bind_hotbar(h: Hotbar) -> void:
	hotbar_ui.setup(h)


func set_underwater(on: bool) -> void:
	underwater_tint.visible = on
