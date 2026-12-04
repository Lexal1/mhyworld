# tree_feature.gd
class_name CactusFeature extends TerrainFeature

@export var trunk_block: StringName = &"cactus"
@export var min_height := 2
@export var max_height := 4

func generate(ctx: FeatureContext) -> void:
	var trunk := ctx.block(trunk_block)
	var h := ctx.rng.randi_range(min_height, max_height)
	for y in h:
		ctx.place(Vector3i(0, y, 0), trunk)
