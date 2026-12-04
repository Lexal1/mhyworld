@tool
extends Node

signal on_pause
signal on_resume
signal graphics_changed(preset: GraphicsPreset)

enum GameState { TITLE, GAMEPLAY, UI, DIALOG, CUTSCENE }
enum WorldSize { SMALL = 2048, MEDIUM = 4096, LARGE = 8192 }
enum WorldHeights { SMALL = 64, MEDIUM = 128, LARGE = 256 }

const CHUNK_SIZE := Vector3i(16, 16, 16)
const TEXTURE_ATLAS_SIZE := Vector2(16, 16)

const PRESET_POTATO := preload("res://assets/resources/data/graphics presets/baked_potato.tres")
const PRESET_1155 := preload("res://assets/resources/data/graphics presets/LGA_1155.tres")
const PRESET_NASA := preload("res://assets/resources/data/graphics presets/procrastinating_nasa_employee.tres")

var state := GameState.GAMEPLAY
var paused := false
var gameIsQuitting := false
var world_seed := int(Time.get_unix_time_from_system())
var world_size: int = WorldSize.SMALL ## Blocks across on each axis. Set before the world loads.
var world_height: int = WorldHeights.SMALL ## Blocks tall. Set before the world loads.

var Tasks := TaskManager.new()

@onready var canvas_layer: CanvasLayer = $CanvasLayer


var graphics_presets: Array[GraphicsPreset] = [PRESET_POTATO, PRESET_1155, PRESET_NASA]
var graphics: GraphicsPreset = PRESET_NASA ## Current preset. NASA = how the game looked before presets.


func _ready() -> void:
	if not Engine.is_editor_hint():
		canvas_layer.visible = true

func _input(event: InputEvent) -> void:
	if Engine.is_editor_hint(): return
	if event.is_action_pressed("debug2b"):
		var is_fullscreen := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		DisplayServer.window_set_mode(
			DisplayServer.WINDOW_MODE_WINDOWED if is_fullscreen else DisplayServer.WINDOW_MODE_FULLSCREEN)

## Maps any chunk coordinate into 0..(world_size / CHUNK_SIZE) on each axis.
func wrap_chunk(c: Vector3i) -> Vector3i:
	var n := world_size / CHUNK_SIZE.x # chunks across (same on X and Z)
	return Vector3i(posmod(c.x, n), c.y, posmod(c.z, n))

#region GameState

func set_game_state(g_state: GameState) -> void:
	if g_state == GameState.UI:
		paused = true
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		on_pause.emit()
	elif g_state == GameState.GAMEPLAY:
		paused = false
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		on_resume.emit()
	state = g_state


func pause_game() -> void: set_game_state(GameState.UI)

func resume_game() -> void: set_game_state(GameState.GAMEPLAY)

func is_paused() -> bool: return paused

func toggle_pause_state() -> void:
	set_game_state(GameState.GAMEPLAY if state == GameState.UI else GameState.UI)


## Freezes gameplay input for a menu, without the pause screen.
func open_menu() -> void:
	paused = true
	state = GameState.UI
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func set_graphics(preset: GraphicsPreset) -> void:
	if preset == graphics: return
	graphics = preset
	graphics_changed.emit(preset)

#endregion
