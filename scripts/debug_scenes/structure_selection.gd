class_name StructureSelection extends MeshInstance3D
## World-space box around the blocks picked with `structure pos1/pos2`.

const PADDING := 0.02 ## Grows the box a little so it doesn't z-fight block faces.


## Shows the box over the blocks from `lo` (inclusive) spanning `size` blocks.
func show_box(lo: Vector3i, size: Vector3i) -> void:
	global_transform = Transform3D(
		Basis.from_scale(Vector3(size) + Vector3.ONE * PADDING * 2.0),
		Vector3(lo) + Vector3(size) * 0.5)
	visible = true


func hide_box() -> void:
	visible = false
