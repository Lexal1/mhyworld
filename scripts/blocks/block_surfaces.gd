class_name BlockSurfaces extends RefCounted
## Which chunk surface (and so which render pass) each block's faces go in, from the alpha of its tiles:
## OPAQUE = every texel solid, CUTOUT = some fully clear texels, BLEND = some partly clear texels.
## Only BLEND faces end up in the transparent pass; the rest are drawn opaque.
## Covers every tile a block can show, seasonal swaps included (Seasons calls add_tiles before chunks mesh).

enum { OPAQUE, CUTOUT, BLEND }
const COUNT := 3
const SHADERS: Array[Shader] = [
	preload("res://scripts/shaders/models_opaque.gdshader"),
	preload("res://scripts/shaders/models_cutout.gdshader"),
	preload("res://scripts/shaders/models.gdshader"),
]
## Alpha this close to 0 or 255 counts as fully clear / solid (the atlas is VRAM-compressed).
const ALPHA_TOLERANCE := 8

static var _extra_tiles: Dictionary[int, Array] = {} ## block index -> more tiles it can show (Vector2)
static var _classes := PackedByteArray() ## block index -> OPAQUE / CUTOUT / BLEND
static var _materials: Dictionary[ShaderMaterial, Array] = {} ## source material -> one per class
static var _lock := Mutex.new()


## Seasons: tiles `block` can switch to, besides its own.
static func add_tiles(block: int, tiles: Array) -> void:
	_lock.lock()
	var list: Array = _extra_tiles.get(block, [])
	list.append_array(tiles)
	_extra_tiles[block] = list
	_classes = PackedByteArray() # rebuilt on the next prepare()
	_lock.unlock()


## Main thread, before meshing: classifies the blocks and makes `source`'s variants. Returns the
## materials by class (all of them `source` itself if it doesn't use the chunk shader).
static func prepare(source: ShaderMaterial) -> Array:
	_lock.lock()
	if _classes.size() != BlockRegistry.count():
		_classify(source)
	if not _materials.has(source):
		_materials[source] = _variants(source)
	var out: Array = _materials[source]
	_lock.unlock()
	return out


## Block index -> class, after prepare(). A copy: callers on worker threads keep their own.
static func classes() -> PackedByteArray:
	_lock.lock()
	var out := _classes.duplicate()
	_lock.unlock()
	return out


static func _classify(source: ShaderMaterial) -> void:
	var n := BlockRegistry.count()
	_classes.resize(n)
	_classes.fill(BLEND) # without a readable atlas, keep everything as it was
	var tex := source.get_shader_parameter(&"albedo_texture") as Texture2D if source != null else null
	var img := tex.get_image() if tex != null else null
	if img == null or img.is_empty(): return
	if img.is_compressed(): img.decompress()
	var tile_px := Vector2i(Vector2(img.get_size()) / Global.TEXTURE_ATLAS_SIZE)
	var tile_class := {} # Vector2 -> class, so shared tiles are scanned once
	for i in n:
		var a := BlockRegistry.get_by_idx(i).atlas_position
		var tiles: Array = [a.TOP, a.BOTTOM, a.NORTH, a.SOUTH, a.EAST, a.WEST] if a != null else []
		tiles.append_array(_extra_tiles.get(i, []))
		var c := OPAQUE
		for t: Vector2 in tiles:
			if not tile_class.has(t): tile_class[t] = _tile_class(img, Vector2i(t) * tile_px, tile_px)
			c = maxi(c, tile_class[t])
		_classes[i] = c


static func _tile_class(img: Image, origin: Vector2i, size: Vector2i) -> int:
	var c := OPAQUE
	for y in size.y:
		for x in size.x:
			var p := origin + Vector2i(x, y)
			if p.x >= img.get_width() or p.y >= img.get_height(): continue
			var al := img.get_pixel(p.x, p.y).a8
			if al >= 255 - ALPHA_TOLERANCE: continue
			if al > ALPHA_TOLERANCE: return BLEND
			c = CUTOUT
	return c


## Copies of `source` on each class's shader, same parameters.
static func _variants(source: ShaderMaterial) -> Array:
	if source == null or source.shader != SHADERS[BLEND]:
		return [source, source, source]
	var out := []
	for k in COUNT:
		if SHADERS[k] == source.shader:
			out.push_back(source)
			continue
		var m := ShaderMaterial.new()
		m.shader = SHADERS[k]
		m.render_priority = source.render_priority
		for u in source.shader.get_shader_uniform_list():
			var v: Variant = source.get_shader_parameter(u.name)
			if v != null: m.set_shader_parameter(u.name, v)
		out.push_back(m)
	return out
