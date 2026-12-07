shader_type spatial;
// Rain drops, splashes and other precipitation. Unshaded (lighting a thin billboard looks wrong),
// so it is darkened by g_world_light instead, which DayNight sets from the time of day and cloud cover.
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;

global uniform float g_world_light;

uniform vec4 albedo : source_color = vec4(0.7, 0.8, 1.0, 0.5);
uniform float min_light = 0.12; // Floor so precipitation never goes fully black at night.
uniform bool fixed_y = true; // true = stays upright (streaks), false = always faces the camera (droplets).

void vertex() {
	vec3 y_axis = fixed_y ? vec3(0.0, 1.0, 0.0) : INV_VIEW_MATRIX[1].xyz;
	vec3 x_axis = normalize(cross(y_axis, INV_VIEW_MATRIX[2].xyz));
	vec3 z_axis = normalize(cross(x_axis, y_axis));
	// Keep the particle's own scale.
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
		vec4(x_axis * sx, 0.0),
		vec4(y_axis * sy, 0.0),
		vec4(z_axis, 0.0),
		MODEL_MATRIX[3]);
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	float light = max(g_world_light, min_light);
	ALBEDO = albedo.rgb * COLOR.rgb * light;
	ALPHA = albedo.a * COLOR.a;
}
