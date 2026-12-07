class_name FileIcon extends Control
## One file's icon: a folder / text / file sprite from gui.png,
## with the item's or component's picture drawn on top of it.

enum Icon { FOLDER, TEXT, FILE }

const GUI_TEX := preload("res://assets/textures/gui.png")
const BLOCK_TEX := preload("res://assets/textures/mhycraftblocks.png")
const COMP_TEX := preload("res://assets/textures/components.png")
const ICON_PX := 16.0      ## Size of one icon in gui.png. Adjust if yours differ.
const ICON_ROW_Y := 144.0  ## Where the icon row starts (bottom half of the sheet).
const ICON_SCALE := 2.0
const COMP_PX := 32.0
## Order matches the sheet. "aer" is unused for now, but it still has to be listed so the later icons line up.
const COMPONENT_ORDER: Array[StringName] = [&"incognitus",
&"ordo",
&"terra",
&"aer",
&"herba",
&"perditio",
&"lux",
&"metallum",
&"gelum",
&"permutatio",
&"tenebrae",
&"ignis",
]

## Set this to show a file. Works before or after the icon enters the tree.
var file: InvFile:
	set(value):
		file = value
		if is_node_ready(): _apply()

@onready var _base: TextureRect = $Base
@onready var _overlay: TextureRect = $Overlay


func _ready() -> void:
	if file != null: _apply()


func _apply() -> void:
	var s := ICON_PX * ICON_SCALE
	var base := Icon.FILE
	if file.is_folder(): base = Icon.FOLDER
	elif file.kind == InvFile.Kind.TEXT: base = Icon.TEXT
	_base.texture = _gui_icon(base)

	_overlay.hide()
	if file.kind == InvFile.Kind.ITEM:
		var block_tex := _block_icon(file.item_id)
		if block_tex != null:
			_show_overlay(block_tex, Vector2(s * 0.25, s * 0.35), Vector2(s, s) * 0.5)
	elif file.kind == InvFile.Kind.COMPONENT:
		var comp_tex := _component_icon(file.item_id)
		if comp_tex != null:
			# 32px drawn at 32px, so the pixels stay crisp (no uneven scaling).
			_show_overlay(comp_tex, Vector2((s - COMP_PX) * 0.5, s - COMP_PX - 2.0), Vector2(COMP_PX, COMP_PX))
	elif file.kind == InvFile.Kind.TOOL:
		var tool_tex := _tool_icon(file.item_id)
		if tool_tex != null:
			_show_overlay(tool_tex, Vector2(s * 0.25, s * 0.35), Vector2(s, s) * 0.5)


func _show_overlay(tex: Texture2D, pos: Vector2, sz: Vector2) -> void:
	_overlay.texture = tex
	_overlay.position = pos
	_overlay.size = sz
	_overlay.show()


static func _gui_icon(i: int) -> AtlasTexture:
	var t := AtlasTexture.new()
	t.atlas = GUI_TEX
	t.region = Rect2(i * ICON_PX, ICON_ROW_Y, ICON_PX, ICON_PX)
	return t


## The picture for a hotbar slot or stack of `kind`.
static func icon_for(id: StringName, kind: int) -> Texture2D:
	match kind:
		InvFile.Kind.COMPONENT: return _component_icon(id)
		InvFile.Kind.TOOL: return _tool_icon(id)
	return _block_icon(id)


static func _tool_icon(id: StringName) -> Texture2D:
	var t := ToolRegistry.get_by_id(id)
	return t.icon if t != null else null


static func _block_icon(id: StringName) -> AtlasTexture:
	var b: Block = BlockRegistry.get_by_id(id)
	if b == null: return null

	# Non-cube blocks draw themselves with a sprite, so use that image.
	if not b.render_cube and b is SceneBlock:
		for c in b.components:
			if c is SpriteComponent:
				var st := AtlasTexture.new()
				st.atlas = c.texture
				st.region = c.region # already in pixels, no tile maths needed
				return st

	if b.atlas_position == null: return null
	var tile := BLOCK_TEX.get_size() / Global.TEXTURE_ATLAS_SIZE
	var t := AtlasTexture.new()
	t.atlas = BLOCK_TEX
	t.region = Rect2(b.atlas_position.TOP * tile, tile)
	return t


static func _component_icon(id: StringName) -> AtlasTexture:
	var i := COMPONENT_ORDER.find(id)
	var t := AtlasTexture.new()
	t.atlas = COMP_TEX
	if i < 0:
		t.region = Rect2(0, 0, COMP_PX, COMP_PX)
	else:
		var cols := maxi(int(COMP_TEX.get_width() / COMP_PX), 1) # icons per row
		var x := i % cols
		var y := floori(float(i) / cols)
		t.region = Rect2(x * COMP_PX, y * COMP_PX, COMP_PX, COMP_PX)
	return t
