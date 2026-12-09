class_name InvFile extends RefCounted
## One entry in the inventory's file tree: a folder, an item stack, a component stack, a tool or a text file.

enum Kind { FOLDER, ITEM, COMPONENT, TEXT, TOOL } # TOOL last, so saved kind numbers keep meaning the same
const COMPONENT_SIZE := 64 ## Bytes per component.
const TEXT_HEADER := 32    ## Bytes every text file costs, even when empty.

var kind := Kind.FOLDER
var name := ""                 # folders and text files
var item_id: StringName = &""  # stacks
var count := 1
var text := ""
var fluid_id: StringName = &"" # buckets: the fluid held
var fluid_amount := 0          # buckets: units held
var children: Array[InvFile] = []

# Weak, so parent <-> children doesn't make a reference cycle (RefCounted would leak it).
var _parent_ref: WeakRef
var parent: InvFile:
	get: return (_parent_ref.get_ref() as InvFile) if _parent_ref != null else null
	set(value): _parent_ref = weakref(value) if value != null else null


static func folder(n: String) -> InvFile:
	var f := InvFile.new()
	f.name = n
	return f


## True if this file or anything inside it is an item/component stack.
func contains_stacks() -> bool:
	if is_stack(): return true
	for c in children:
		if c.contains_stacks(): return true
	return false


static func stack(k: Kind, id: StringName, n: int) -> InvFile:
	var f := InvFile.new()
	f.kind = k
	f.item_id = id
	f.count = n
	return f


static func text_file(n: String) -> InvFile:
	var f := InvFile.new()
	f.kind = Kind.TEXT
	f.name = n
	return f


func is_folder() -> bool: return kind == Kind.FOLDER

func is_stack() -> bool: return kind == Kind.ITEM or kind == Kind.COMPONENT or kind == Kind.TOOL


func display_name() -> String:
	if not is_stack(): return name
	if fluid_amount > 0: return "%s (%s %d)" % [item_id, fluid_id, fluid_amount]
	return String(item_id)


## False for tools that keep their own state (buckets): they never share a file.
func stackable() -> bool:
	if kind != Kind.TOOL: return true
	var t := ToolRegistry.get_by_id(item_id)
	return t == null or t.stackable


func size_bytes() -> int:
	match kind:
		Kind.ITEM:
			var b: Block = BlockRegistry.get_by_id(item_id)
			return count * (b.size if b != null else 0)
		Kind.COMPONENT:
			return count * COMPONENT_SIZE
		Kind.TOOL:
			var t := ToolRegistry.get_by_id(item_id)
			return count * (t.size if t != null else 0)
		Kind.TEXT:
			return TEXT_HEADER + text.to_utf8_buffer().size()
	var total := 0
	for c in children: total += c.size_bytes()
	return total


func path() -> String:
	var p := parent
	return name if p == null else p.path() + "\\" + name


func is_inside(other: InvFile) -> bool:
	var p := parent
	while p != null:
		if p == other: return true
		p = p.parent
	return false
