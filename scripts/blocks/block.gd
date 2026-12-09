class_name Block extends Resource

@export var id: StringName = ""
@export var solid: bool = true
@export var atlas_position: BlockAtlasPosition
@export var hardness: float = 1.0
@export var render_cube := true ## false = no cube mesh (the block draws itself, e.g. via a component).
@export_range(0.0, 1.0) var emission := 0.0 ## 0 = normal, 1 = full brightness regardless of light.
@export var size := 4096 ## Inventory space, in bytes.
@export var recycle: Dictionary[StringName, int] = {} ## component id -> amount. Empty = can't be recycled.
@export var step_sound: AudioStream ## Played when walking on top of this block. Empty = silent.
@export var flammable: FlammableData ## null = fire ignores this block.
@export var additions: Array[AdditionThreshold] = [] ## Empty = accepts no components.
@export var support: BlockSupport ## null = stands on its own. Otherwise breaks without nearby supporting blocks.
@export var tinted := false ## Top face takes the world's grass tint, which drifts across the map (see TerrainGenerator.grass_tint_at).

var rules: Array[AdditionThreshold] = [] ## Blanket rules + own additions. Filled by BlockRegistry.
var can_fireproof := false ## Some rule makes it fireproof. Filled by BlockRegistry, so fire skips the lookup otherwise.

func _init(p_id: StringName = "", p_solid: bool = true, p_atlas_position: BlockAtlasPosition = null) -> void:
	id = p_id
	solid = p_solid
	atlas_position = p_atlas_position if p_atlas_position != null else _default_atlas()


static func _default_atlas() -> BlockAtlasPosition:
	return BlockAtlasPosition.new(
		Vector2(0, 0), Vector2(0, 0),
		Vector2(0, 0), Vector2(0, 0),
		Vector2(0, 0), Vector2(0, 0))


#region Hooks
## Plain blocks do nothing. SceneBlock overrides these, so callers never need has_method().

func on_block_created(_pos: Vector3i, _chunk_pos: Vector3i, _chunk: StaticBody3D) -> void: pass

func on_block_destroyed(pos: Vector3i, _chunk_pos: Vector3i, chunk: StaticBody3D) -> void:
	if rules.is_empty(): return
	var all: Variant = chunk.get("block_components") # null for the scene viewer's BlockHost
	if all == null: return
	for t in reached((all as Dictionary).get(pos, {})):
		for c in t.get_grants(): c.on_block_destroyed(self, Vector3(pos), chunk)

#endregion


#region Additions

## Most of `component` this block takes. 0 = it doesn't accept it.
func addition_cap(component: StringName) -> int:
	var cap := 0
	for t in rules:
		if t.component == component: cap = maxi(cap, t.amount)
	return cap


## Thresholds reached by `amounts` (component id -> units).
func reached(amounts: Dictionary) -> Array[AdditionThreshold]:
	var out: Array[AdditionThreshold] = []
	for t in rules:
		if amounts.get(t.component, 0) >= t.amount: out.push_back(t)
	return out


## True if `amounts` (component id -> units) reach a fireproofing threshold.
func fireproof_by(amounts: Dictionary) -> bool:
	for t in reached(amounts):
		if t.fireproof: return true
	return false


## Own components that additions have switched off at `pos`. Called by the mesher, so it takes the lock.
func suppressed_at(pos: Vector3i, chunk: Object) -> Array[StringName]:
	var out: Array[StringName] = []
	if rules.is_empty(): return out
	var m: Mutex = chunk.get("blocksMutex")
	if m == null: return out
	m.lock()
	var amounts: Dictionary = (chunk.get("block_components") as Dictionary).get(pos, {}).duplicate()
	m.unlock()
	for t in reached(amounts): out.append_array(t.suppresses)
	return out


## Runs once, the moment a threshold is crossed.
func on_threshold_reached(t: AdditionThreshold, pos: Vector3i, chunk: StaticBody3D) -> void:
	for c in t.get_grants(): c.on_block_created(self, Vector3(pos), chunk)
	_switch_off(t.suppresses, pos, chunk)


func _switch_off(_names: Array[StringName], _pos: Vector3i, _chunk: StaticBody3D) -> void: pass

#endregion


#region Tags
## Per-block data (e.g. a light node) lives in the chunk, never on the shared Block.

func set_tag(pos: Vector3, chunk: StaticBody3D, tag: Variant) -> void:
	chunk.block_tags[pos] = tag

func get_tag(pos: Vector3, chunk: StaticBody3D) -> Variant:
	return chunk.block_tags.get(pos) # null if missing, instead of an error

func has_tag(pos: Vector3, chunk: StaticBody3D) -> bool:
	return chunk.block_tags.has(pos)

func rm_tag(pos: Vector3, chunk: StaticBody3D) -> void:
	chunk.block_tags.erase(pos)

#endregion
