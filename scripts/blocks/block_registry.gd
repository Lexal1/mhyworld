@tool
extends Node

const BLOCK_DIR := "res://assets/resources/data/blocks/"
const ADDITION_DIR := "res://assets/resources/data/additions/"

var _blocks: Array[Block] = []
var _idx_by_id: Dictionary = {} # StringName -> int
var solid_table := PackedByteArray() # solid_table[idx] = 1 if solid
var hook_table := PackedByteArray()  # hook_table[idx] = 1 if the block has components to run
var _scene_roots: Array[Node] = [] # templates stay alive; components live in them
var _flammable: Array[FlammableData] = [] # idx -> FlammableData, or null
var blanket: Array[AdditionThreshold] = [] ## Rules that apply to every block.


func _ready() -> void:
	var files := DirAccess.get_files_at(BLOCK_DIR)
	files.sort()
	for filename in files:
		var block_file := filename.replace(".remap", "")
		var res := load(BLOCK_DIR + block_file)
		var block: Block = null
		if res is Block:
			block = res
		elif res is PackedScene:
			var root := (res as PackedScene).instantiate()
			if root is BlockDef:
				_scene_roots.push_back(root) # never added to the tree
				block = root.build()
			else:
				printerr("%s root isn't a BlockDef" % block_file)
				root.free()
		if block == null:
			printerr("Failed to load block %s" % block_file)
			continue
		register(block, block_file)
		print("loaded block %s (%s)" % [block.id, block_file])
	_load_blanket()
	if not Engine.is_editor_hint(): _build_solid_table()


func register(block: Block, fname: String = "") -> void:
	if _blocks.has(block):
		printerr("Attempt to register a block (%s) twice!" % fname)
		return
	if id_exists(block.id):
		printerr("Duplicate ID '%s' while loading '%s'!" % [block.id, fname])
		return
	_idx_by_id[block.id] = _blocks.size()
	_blocks.push_back(block)


func _build_solid_table() -> void:
	solid_table.resize(_blocks.size())
	hook_table.resize(_blocks.size())
	_flammable.resize(_blocks.size())
	for i in _blocks.size():
		var b := _blocks[i]
		solid_table[i] = 1 if b.solid else 0
		hook_table[i] = 1 if (b is SceneBlock and not b.components.is_empty()) else 0
		_flammable[i] = b.flammable
		b.rules.clear()
		b.rules.append_array(blanket)
		b.rules.append_array(b.additions)
		b.can_fireproof = b.rules.any(func(t: AdditionThreshold) -> bool: return t.fireproof)


func get_by_id(id: StringName) -> Block:
	var idx: int = _idx_by_id.get(id, -1)
	return _blocks[idx] if idx >= 0 else null


func get_by_idx(idx: int) -> Block: return _blocks[idx]

func count() -> int: return _blocks.size()

func get_idx_of(id: StringName) -> int: return _idx_by_id.get(id, -1)

func get_idx_of_block(block: Block) -> int: return _blocks.find(block)

func id_exists(id: StringName) -> bool: return _idx_by_id.has(id)

func block_exists(block: Block) -> bool: return _blocks.has(block)

func get_flammable(idx: int) -> FlammableData: return _flammable[idx]

## Keeps a template node alive (and frees it on exit) without it being a block.
func adopt(root: Node) -> void:
	_scene_roots.push_back(root)


func _exit_tree() -> void:
	for r in _scene_roots: r.free()


func _load_blanket() -> void:
	var files := DirAccess.get_files_at(ADDITION_DIR)
	files.sort()
	for filename in files:
		var res := load(ADDITION_DIR + filename.replace(".remap", ""))
		if res is AdditionThreshold: blanket.push_back(res)
