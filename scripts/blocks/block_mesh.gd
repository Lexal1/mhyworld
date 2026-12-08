class_name BlockMesh extends RefCounted
## Cube geometry shared by Chunk and BlockPreview.

const VERTICES := [
	Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(1, 1, 0),
	Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(0, 1, 1), Vector3(1, 1, 1),
]

# Each face is 4 corner indices into VERTICES.
const TOP    := [2, 3, 7, 6]
const BOTTOM := [0, 4, 5, 1]
const NORTH  := [7, 5, 4, 6] # +Z
const SOUTH  := [2, 0, 1, 3] # -Z
const EAST   := [3, 1, 5, 7] # +X
const WEST   := [6, 4, 0, 2] # -X


## Adds one textured quad (two triangles) to `st`.
static func add_face(st: SurfaceTool, face: Array, offset: Vector3, atlas_offset: Vector2, emission := 0.0, height := 1.0) -> void:
	var s := Vector3(1.0, height, 1.0)
	var a: Vector3 = VERTICES[face[0]] * s + offset
	var b: Vector3 = VERTICES[face[1]] * s + offset
	var c: Vector3 = VERTICES[face[2]] * s + offset
	var d: Vector3 = VERTICES[face[3]] * s + offset

	var tile := Vector2.ONE / Global.TEXTURE_ATLAS_SIZE
	var uv := atlas_offset * tile
	var uv_a := uv
	var uv_b := uv + Vector2(0, tile.y)
	var uv_c := uv + tile
	var uv_d := uv + Vector2(tile.x, 0)

	var col := Color(1.0 - emission, 1.0, 1.0, 1.0)
	st.add_triangle_fan([a, b, c], [uv_a, uv_b, uv_c], [col, col, col])
	st.add_triangle_fan([a, c, d], [uv_a, uv_c, uv_d], [col, col, col])

## Like add_face, but each top vertex gets its own height. `corners` is indexed [x + 2 * z].
static func add_face_corners(st: SurfaceTool, face: Array, offset: Vector3, atlas_offset: Vector2, corners: PackedFloat32Array) -> void:
	var v: Array[Vector3] = []
	for k in 4:
		var p: Vector3 = VERTICES[face[k]]
		var y := corners[int(p.x) + 2 * int(p.z)] if p.y > 0.5 else 0.0
		v.push_back(Vector3(p.x, y, p.z) + offset)

	var tile := Vector2.ONE / Global.TEXTURE_ATLAS_SIZE
	var uv := atlas_offset * tile
	var uv_a := uv
	var uv_b := uv + Vector2(0, tile.y)
	var uv_c := uv + tile
	var uv_d := uv + Vector2(tile.x, 0)
	var col := Color(1, 1, 1, 1)
	st.add_triangle_fan([v[0], v[1], v[2]], [uv_a, uv_b, uv_c], [col, col, col])
	st.add_triangle_fan([v[0], v[2], v[3]], [uv_a, uv_c, uv_d], [col, col, col])


## Stable 0..1 random for a world block position (same every remesh).
static func block_random(p: Vector3i) -> float:
	var h := (p.x * 73856093) ^ (p.y * 19349663) ^ (p.z * 83492791)
	h = (h ^ (h >> 13)) * 1274126177
	return float((h >> 8) & 0xFFFF) / 65536.0


## Packed arrays for one mesh surface. Chunks use this instead of SurfaceTool:
## no per-vertex Array allocations, no generate_normals pass, and indexed quads.
class Buffers extends RefCounted:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var uv2s := PackedVector2Array() ## x = the block's random 0..1 (when its seasonal tiles switch, see Seasons). y = grass tint: 0 = none, 1..2 = tinted by y - 1.
	var indices := PackedInt32Array()
	var face_count := 0

	func clear() -> void:
		verts = PackedVector3Array()
		normals = PackedVector3Array()
		uvs = PackedVector2Array()
		colors = PackedColorArray()
		uv2s = PackedVector2Array()
		indices = PackedInt32Array()
		face_count = 0

	## Flat cube face. Both triangles share one plane, so 4 vertices + 6 indices.
	## `block` (registry index) and `face_id` (0-5: TOP, BOTTOM, NORTH, SOUTH, EAST, WEST) go into the
	## vertex colour's g/b/a, so the shader can swap the tile per season (see Seasons). block < 0 = never swapped.
	## `random` (0..1, per block position) decides when this block switches to the next season's tiles.
	## `tints` (empty = untinted) holds one 0..1 grass tint per corner, in the face's vertex order.
	func add_face(face: Array, offset: Vector3, atlas_offset: Vector2, emission := 0.0, block := -1, face_id := 0, random := 0.5, tints := PackedFloat32Array()) -> void:
		var a: Vector3 = VERTICES[face[0]] + offset
		var b: Vector3 = VERTICES[face[1]] + offset
		var c: Vector3 = VERTICES[face[2]] + offset
		var d: Vector3 = VERTICES[face[3]] + offset
		var n := Plane(a, b, c).normal # same normal SurfaceTool.generate_normals gives
		var base := verts.size()
		verts.append(a); verts.append(b); verts.append(c); verts.append(d)
		normals.append(n); normals.append(n); normals.append(n); normals.append(n)
		_add_uvs(atlas_offset)
		var col := Color(1.0 - emission, 1.0, 1.0, 1.0)
		if block >= 0:
			col = Color(1.0 - emission, (block & 255) / 255.0, ((block >> 8) & 255) / 255.0, face_id / 255.0)
		colors.append(col); colors.append(col); colors.append(col); colors.append(col)
		if tints.size() == 4:
			for k in 4: uv2s.append(Vector2(random, 1.0 + tints[k]))
		else:
			var r := Vector2(random, 0.0)
			uv2s.append(r); uv2s.append(r); uv2s.append(r); uv2s.append(r)
		indices.append(base); indices.append(base + 1); indices.append(base + 2)
		indices.append(base); indices.append(base + 2); indices.append(base + 3)
		face_count += 1

	## Like add_face, but each top vertex gets its own height. `corners` is indexed [x + 2 * z].
	## The two triangles may not be coplanar, so each gets its own vertices and normal.
	func add_face_corners(face: Array, offset: Vector3, corners: PackedFloat32Array, atlas_offset: Vector2) -> void:
		var v: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
		for k in 4:
			var p: Vector3 = VERTICES[face[k]]
			var y := corners[int(p.x) + 2 * int(p.z)] if p.y > 0.5 else 0.0
			v[k] = Vector3(p.x, y, p.z) + offset
		var tile := Vector2.ONE / Global.TEXTURE_ATLAS_SIZE
		var uv := atlas_offset * tile
		var uv_b := uv + Vector2(0, tile.y)
		var uv_c := uv + tile
		var uv_d := uv + Vector2(tile.x, 0)
		_add_tri(v[0], v[1], v[2], uv, uv_b, uv_c)
		_add_tri(v[0], v[2], v[3], uv, uv_c, uv_d)
		face_count += 1

	func _add_tri(a: Vector3, b: Vector3, c: Vector3, ua: Vector2, ub: Vector2, uc: Vector2) -> void:
		var n := Plane(a, b, c).normal
		var base := verts.size()
		verts.append(a); verts.append(b); verts.append(c)
		normals.append(n); normals.append(n); normals.append(n)
		uvs.append(ua); uvs.append(ub); uvs.append(uc)
		colors.append(Color.WHITE); colors.append(Color.WHITE); colors.append(Color.WHITE)
		uv2s.append(Vector2.ZERO); uv2s.append(Vector2.ZERO); uv2s.append(Vector2.ZERO)
		indices.append(base); indices.append(base + 1); indices.append(base + 2)

	func _add_uvs(atlas_offset: Vector2) -> void:
		var tile := Vector2.ONE / Global.TEXTURE_ATLAS_SIZE
		var uv := atlas_offset * tile
		uvs.append(uv)
		uvs.append(uv + Vector2(0, tile.y))
		uvs.append(uv + tile)
		uvs.append(uv + Vector2(tile.x, 0))

	## Null when there are no faces. Pass `mesh` to add the faces to it as another surface instead
	## (it is returned as is if there are none).
	func to_mesh(material: Material, mesh: ArrayMesh = null) -> ArrayMesh:
		if face_count == 0: return mesh
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV2] = uv2s
		arrays[Mesh.ARRAY_INDEX] = indices
		if mesh == null: mesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, material)
		return mesh

	## Triangle soup for ConcavePolygonShape3D.set_faces(). Building it here means the main
	## thread never has to read the mesh back from the GPU like create_trimesh_collision() does.
	func collision_faces() -> PackedVector3Array:
		var out := PackedVector3Array()
		out.resize(indices.size())
		for i in indices.size():
			out[i] = verts[indices[i]]
		return out
