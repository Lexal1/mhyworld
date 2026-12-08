class_name SpaceSystem extends Node
## Altitude effects: low gravity, dark sky with stars, a planet below, and the cloud layer height.
## Must sit BELOW DayNight in the tree (it needs DayNight's sky material in _ready).

@export var player: Player
@export var day_night: DayNight

@export_group("Altitude") ## Fractions of Global.world_height.
@export var space_start := 1.0 ## Gravity and sky begin to change.
@export var space_full := 2.5  ## Fully in space.
@export var cloud_layer := 1.5 ## Height of the cloud layer.

@export_group("Gravity")
@export_range(0.0, 1.0) var min_gravity := 0.15 ## Gravity scale in full space.

@export_group("Planet map")
@export var map_resolution := 128

var space_amount := 0.0

var _sky: ShaderMaterial


func _ready() -> void:
	_sky = day_night.sky_material()
	_sky.set_shader_parameter("cloud_height", cloud_layer * Global.world_height)
	_sky.set_shader_parameter("planet_world_size", float(Global.world_size))
	# Created here on the main thread, so the worker below only reads the shared generator.
	var terrain := TerrainGenerator.for_seed(Global.world_seed)
	Global.Tasks.add_task(WorkerThreadPool.add_task(_build_planet.bind(terrain)))


func _process(_delta: float) -> void:
	var h := player.global_position.y / Global.world_height
	space_amount = smoothstep(space_start, space_full, h)
	player.gravity_scale = lerpf(1.0, min_gravity, space_amount)
	day_night.space_amount = space_amount
	_sky.set_shader_parameter("camera_pos", player.camera.global_position)
	_sky.set_shader_parameter("planet_center",
		Vector2(player.global_position.x, player.global_position.z) / Global.world_size)


## Top-down map of the world, one pixel per block of the sampled grid. Runs on a worker thread.
func _build_planet(terrain: TerrainGenerator) -> void:
	var n := map_resolution
	var step := float(Global.world_size) / n
	var img := Image.create(n, n, false, Image.FORMAT_RGB8)
	for x in n:
		for z in n:
			var col := terrain.sample_column(int((x + 0.5) * step), int((z + 0.5) * step))
			var shade := lerpf(0.75, 1.15, float(col.x) / Global.world_height) # higher = lighter
			img.set_pixel(x, z, (terrain.biomes[col.y].map_color * shade))
	_apply_planet.call_deferred(img)


func _apply_planet(img: Image) -> void:
	_sky.set_shader_parameter("planet_texture", ImageTexture.create_from_image(img))
