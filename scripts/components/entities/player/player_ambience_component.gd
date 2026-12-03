class_name PlayerAmbienceComponent extends PlayerComponent
## Plays the looping ambience of the biome the player is in, crossfading between biomes.

const CHECK_INTERVAL := 0.5 ## Seconds between biome checks. Sampling noise every frame is wasteful.
const SILENT_DB := -60.0
const BUS := &"Ambience"

@export var fade_time := 2.0
@export var player_a: AudioStreamPlayer
@export var player_b: AudioStreamPlayer

var _terrain: TerrainGenerator
var _biome := -1
var _active: AudioStreamPlayer
var _timer := 0.0
var _tween: Tween
var _space: SpaceSystem
var _bus := -1

func setup() -> void:
	_terrain = TerrainGenerator.for_seed(Global.world_seed)
	_active = player_b # the first change swaps to A
	_space = player.world.get_node_or_null("Environment/Space") as SpaceSystem
	_bus = AudioServer.get_bus_index(BUS)


func tick(delta: float) -> void:
	if _space != null and _bus >= 0:
		var level := maxf(1.0 - _space.space_amount, 0.0001) # avoid log(0)
		AudioServer.set_bus_volume_db(_bus, linear_to_db(level))

	_timer -= delta
	if _timer > 0.0: return
	_timer = CHECK_INTERVAL
	var idx := _terrain.sample_column(floori(player.position.x), floori(player.position.z)).y
	if idx == _biome: return
	_biome = idx
	_change_to(_terrain.biomes[idx])


func _change_to(biome: Biome) -> void:
	var old := _active
	if biome.ambience == old.stream and old.playing: return # neighbouring biomes can share a sound
	var next := player_b if old == player_a else player_a
	_active = next

	if _tween != null: _tween.kill()
	_tween = create_tween().set_parallel()
	if biome.ambience != null:
		next.stream = biome.ambience
		next.volume_db = SILENT_DB
		next.play()
		_tween.tween_property(next, "volume_db", biome.ambience_volume_db, fade_time)
	if old.playing:
		_tween.tween_property(old, "volume_db", SILENT_DB, fade_time)
		_tween.tween_callback(old.stop).set_delay(fade_time)
