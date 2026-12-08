shader_type spatial;
// Structure selection box: bright edges, faint faces. Visible through terrain.
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

uniform vec4 edge_color : source_color = vec4(0.2, 0.9, 1.0, 0.9);
uniform vec4 face_color : source_color = vec4(0.2, 0.9, 1.0, 0.06);
uniform float edge_width = 0.06; // in blocks

varying vec3 local_pos;
varying vec3 half_size;

void vertex() {
	vec3 scale = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	local_pos = VERTEX * scale; // BoxMesh is 1x1x1, so this is in blocks
	half_size = scale * 0.5;
}

void fragment() {
	vec3 d = half_size - abs(local_pos);
	// On an edge when close to the border on two axes.
	vec3 near = step(d, vec3(edge_width));
	float edge = step(1.5, near.x + near.y + near.z);
	vec4 c = mix(face_color, edge_color, edge);
	ALBEDO = c.rgb;
	ALPHA = c.a;
}
