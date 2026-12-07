class_name PlayerHeldToolComponent extends PlayerComponent
## Shows the selected tool in the player's hand and swings it while mouse1 is held.
## The hand's position and the swing itself live in player.tscn (Head/Camera/Hand).

@export var pivot: Node3D ## What the swing animation moves. The tool's held_scene goes under it.
@export var anim: AnimationPlayer

var _held_id: StringName = &""
var _held: Node3D


func setup() -> void:
	player.hotbar.changed.connect(_refresh)
	player.hotbar.selected_changed.connect(func(_step: int): _refresh())
	_refresh()


func tick(_delta: float) -> void:
	if _held == null: return
	if Input.is_action_pressed("mouse1") and not Global.is_paused() and not anim.is_playing():
		anim.play(&"swing")


func held_tool() -> ToolDef:
	return ToolRegistry.get_by_id(_held_id) if _held_id != &"" else null


func _refresh() -> void:
	var h := player.hotbar
	var id: StringName = h.selected_item() if h.selected_kind() == InvFile.Kind.TOOL else &""
	if id == _held_id: return
	_held_id = id
	if _held != null:
		_held.queue_free()
		_held = null
	anim.stop()
	pivot.transform = Transform3D.IDENTITY # back to rest if we switched mid-swing

	var def := held_tool()
	if def == null or def.held_scene == null: return
	_held = def.held_scene.instantiate()
	pivot.add_child(_held)
	_no_shadows(_held) # a shovel's shadow floating in front of you looks wrong


func _no_shadows(n: Node) -> void:
	if n is GeometryInstance3D:
		(n as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in n.get_children(): _no_shadows(c)
