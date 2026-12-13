extends Node3D

@onready var die: AudioStreamPlayer = $die
@onready var sky: WorldEnvironment = $World/Environment/Sky

func _ready() -> void:
	LimboConsole.register_command(func(): $Player.toggle_noclip(),
		"noclip", "Toggle noclip.")
	LimboConsole.register_command(func(): _on_player_die(),
		"kill", "Kill yourself.")
	LimboConsole.register_command(func(): $Player.toggle_fastbreak(),
		"fast_break", "Break blocks instantly.")
	LimboConsole.register_command(func(scene_name: String): _spawn_entity(scene_name),
		"spawn", "Spawn scenes/entities/<name>.tscn in front of you.")
	LimboConsole.register_command(func(amount: float): _hurt_target(amount),
		"hurt", "Damage the entity you're looking at.")
	LimboConsole.register_command(func(id: String, n: int): _give(StringName(id), n),
		"give", "Add an item, tool or component to your inventory.")
	LimboConsole.add_argument_autocomplete_source("give", 0, _giveable_ids)
	LimboConsole.register_command(func(): _ignite_target(),
		"ignite", "Set the block you're looking at on fire.")
	LimboConsole.register_command(func(radius: float): $World.fire.extinguish_in_radius($Player.global_position, radius),
		"extinguish", "Put out fires within <radius> blocks of you.")

func _spawn_entity(scene_name: String) -> void:
	var path := "res://scenes/entities/%s.tscn" % scene_name
	if not ResourceLoader.exists(path):
		LimboConsole.error("No entity scene at %s" % path)
		return
	var cam: Camera3D = $Player/Head/Camera
	$World.spawn_entity(load(path), cam.global_position - cam.global_basis.z * 3.0)


## Blocks and tools first; anything else is tried as a component (e.g. `give ordo 20`).
func _give(id: StringName, n: int) -> void:
	var inv: Inventory = $Player.inventory
	var left: int
	if ToolRegistry.exists(id) or BlockRegistry.get_by_id(id) != null:
		left = inv.add(id, n)
	elif FileIcon.COMPONENT_ORDER.has(id):
		left = inv.add_component(id, n)
	else:
		LimboConsole.error("No item, tool or component called '%s'" % id)
		return
	if left > 0: LimboConsole.warn("%d didn't fit." % left)


## Every id `give` takes, for tab-completion.
func _giveable_ids() -> Array:
	var out: Array = []
	for id in BlockRegistry.ids() + ToolRegistry.ids() + FileIcon.COMPONENT_ORDER:
		if id != &"air" and not out.has(String(id)): out.push_back(String(id))
	out.sort()
	return out


func _hurt_target(amount: float) -> void:
	var e: Entity = $Player.target_entity
	if e == null: return
	var health := e.get_component(HealthComponent) as HealthComponent
	if health != null: health.damage(amount, $Player)


func _on_player_die() -> void:
	Global.gameIsQuitting = true
	MusicManager.fade_out(0.5)
	sky.environment.background_mode = Environment.BG_KEEP
	die.play()
	await die.finished
	get_tree().quit()


func _ignite_target() -> void:
	var outline: MeshInstance3D = $Player/BlockOutline
	if outline.visible: $World.fire.ignite_at(outline.global_position)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		print("Mhyworld is closing, we gotta clean up!")
		Global.gameIsQuitting = true
		Global.Tasks.force_wait_for_tasks()
		get_tree().quit()
