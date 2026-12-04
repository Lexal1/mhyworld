class_name SpireFeature extends TerrainFeature

@export var block: StringName = &"obsidian"
@export var min_height := 15
@export var max_height := 32
@export var base_radius := 2
@export_range(0.0, 2.0) var lean := 0.0 ## Sideways blocks per block of height. 0 = straight up.

func get_extent() -> Vector3i:
	# The tip can drift sideways by up to lean * height, so the placer must know.
	var drift := ceili(lean * max_height)
	return Vector3i(base_radius + drift, max_height + 1, 0)

func generate(ctx: FeatureContext) -> void:
	var idx := ctx.block(block)
	var h := ctx.rng.randi_range(min_height, max_height)
	var angle := ctx.rng.randf() * TAU # always drawn, so neighbouring chunks stay in sync
	var dir := Vector2(cos(angle), sin(angle))

	for y in h:
		var r := maxf(base_radius * (1.0 - float(y) / h), 0.5) # shrinks to a single-block tip
		var shift := dir * lean * y
		var cx := roundi(shift.x)
		var cz := roundi(shift.y)
		var reach := ceili(r)
		for dx in range(-reach, reach + 1):
			for dz in range(-reach, reach + 1):
				if dx * dx + dz * dz <= r * r:
					ctx.place(Vector3i(cx + dx, y, cz + dz), idx)
