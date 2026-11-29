class_name SpireFeature extends TerrainFeature

@export var block: StringName = &"obsidian"
@export var min_height := 6
@export var max_height := 12
@export var width := 2

func get_extent() -> Vector3i:
	return Vector3i(width, max_height + 1, 0)

func generate(ctx: FeatureContext) -> void:
	var block := ctx.block(block)
	var h := ctx.rng.randi_range(min_height, max_height)
	for y in h:
		ctx.place(Vector3i(0, y, 0), block)
	var r := width if dy < h else width - 1
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			var corner := absi(dx) == r and absi(dz) == r
			if corner and ctx.rng.randf() < 0.5: continue
			ctx.place(Vector3i(dx, dy, dz), block)
