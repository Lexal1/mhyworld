class_name ToolRegistry extends RefCounted
## Every ToolDef in TOOL_DIR, loaded the first time one is asked for.

const TOOL_DIR := "res://assets/resources/data/tools/"

static var _tools: Dictionary = {} # StringName -> ToolDef
static var _loaded := false


static func get_by_id(id: StringName) -> ToolDef:
	_ensure_loaded()
	return _tools.get(id)


static func exists(id: StringName) -> bool: return get_by_id(id) != null


static func ids() -> Array:
	_ensure_loaded()
	return _tools.keys()


static func _ensure_loaded() -> void:
	if _loaded: return
	_loaded = true
	for filename in DirAccess.get_files_at(TOOL_DIR):
		var res := load(TOOL_DIR + filename.replace(".remap", ""))
		if res is ToolDef:
			_tools[res.id] = res
		else:
			printerr("%s isn't a ToolDef" % filename)
