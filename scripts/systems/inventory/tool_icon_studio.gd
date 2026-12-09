class_name ToolIconStudio extends Node
## Renders each tool's 3D model into a texture once, for the inventory and hotbar.
## Lives in global.tscn. The look (camera, lights, size) is the Stage SubViewport in tool_icon_studio.tscn:
## every tool gets a copy of it (its own 3D world), with its model scaled to fit a unit box at the origin.

static var _instance: ToolIconStudio

@export var stage: SubViewport ## Template, never rendered itself. Its Holder node gets the model.

var _icons := {} # tool id -> ViewportTexture


func _ready() -> void:
	_instance = self
	stage.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _exit_tree() -> void:
	if _instance == self: _instance = null


## The tool's 3D picture, or its flat ToolDef.icon if it has no model (or the studio isn't loaded).
static func icon_for(id: StringName) -> Texture2D:
	var t := ToolRegistry.get_by_id(id)
	if t == null: return null
	if _instance == null: return t.icon
	var tex := _instance._render(t)
	return tex if tex != null else t.icon


func _render(t: ToolDef) -> Texture2D:
	if _icons.has(t.id): return _icons[t.id]
	var scene := t.dropped_scene if t.dropped_scene != null else t.held_scene
	if scene == null: return null

	var vp := stage.duplicate() as SubViewport
	vp.name = String(t.id)
	add_child(vp)
	var holder := vp.get_node("Holder") as Node3D
	var model := scene.instantiate() as Node3D
	holder.add_child(model)
	holder.rotation_degrees = t.icon_rotation

	# Fit the model into a unit box centred on the origin, so any tool fills the frame the same.
	var box := _bounds(model, Transform3D.IDENTITY)
	var longest := maxf(box.get_longest_axis_size(), 0.001)
	model.scale = Vector3.ONE / longest
	model.position = -box.get_center() / longest
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE

	var tex := vp.get_texture()
	_icons[t.id] = tex
	return tex


## Bounding box of every mesh under `n`, in the space `n`'s parent sees it through `xf`.
func _bounds(n: Node3D, xf: Transform3D) -> AABB:
	var here := xf * n.transform
	var box := AABB()
	var first := true
	if n is VisualInstance3D:
		box = here * (n as VisualInstance3D).get_aabb()
		first = false
	for c in n.get_children():
		if not c is Node3D: continue
		var cb := _bounds(c, here)
		if cb.size == Vector3.ZERO: continue
		box = cb if first else box.merge(cb)
		first = false
	return box
