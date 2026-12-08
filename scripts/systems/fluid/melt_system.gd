class_name MeltSystem extends Node
## Melts fluids that have a melt temperature (FluidBlock.melt_above, e.g. snow) around the player,
## faster the warmer the biome is right now (Seasons.climate). Random columns are checked many times
## a second; each check melts, on average, what that column would have melted since its last check.
## Only the top of each column melts, and only near the player (far away chunks keep their snow).

@export var world: World
@export var player: Node3D
@export var seasons: Seasons ## Empty = biomes keep their base temperature.
@export var radius := 24.0 ## Blocks around the player that melt.
@export var checks_per_second := 200.0
@export var scan_height := 16 ## Blocks above and below the player searched for each column's top.

var _terrain: TerrainGenerator
var _meltable := {} ## FluidBlock -> block index
var _debt := 0.0


func _ready() -> void:
	_terrain = TerrainGenerator.for_seed(Global.world_seed)
	for i in BlockRegistry.count():
		var f := BlockRegistry.get_by_idx(i) as FluidBlock
		if f != null and f.melt_speed > 0.0 and f.melt_above < 1.0: _meltable[f] = i


func _process(delta: float) -> void:
	if _meltable.is_empty() or player == null or radius <= 0.0: return
	_debt += checks_per_second * delta
	var n := mini(floori(_debt), 64) # a long frame never turns into a huge burst
	_debt = minf(_debt - n, 1.0)
	var seconds_per_check := PI * radius * radius / checks_per_second # how long a column goes unchecked
	for k in n: _check(seconds_per_check)


func _check(elapsed: float) -> void:
	var off := Vector2.from_angle(randf() * TAU) * radius * sqrt(randf())
	var x := floori(player.global_position.x + off.x)
	var z := floori(player.global_position.z + off.y)
	var y := floori(player.global_position.y) + scan_height
	var bottom := floori(player.global_position.y) - scan_height
	while y > bottom:
		var b := world.get_block_at(Vector3(x, y, z))
		if b == null: return # chunk busy or not loaded
		if b.id != &"air":
			var fluid := b as FluidBlock
			if fluid == null or not _meltable.has(fluid): return
			var heat := _temperature(x, z) - fluid.melt_above
			if heat <= 0.0: return
			var units := fluid.melt_speed * heat * elapsed
			var whole := floori(units)
			if randf() < units - whole: whole += 1 # keep the fraction on average
			if whole > 0: world.remove_fluid(Vector3i(x, y, z), _meltable[fluid], whole)
			return
		y -= 1


func _temperature(x: int, z: int) -> float:
	var biome := _terrain.biomes[_terrain.sample_column(x, z).y]
	return seasons.climate(biome).x if seasons != null else biome.temperature
