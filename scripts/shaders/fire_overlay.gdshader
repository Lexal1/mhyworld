shader_type spatial;
// Darkens whatever is behind it by multiplying, so block textures stay visible.
// The amount comes from the instance colour's alpha.
render_mode unshaded, fog_disabled, blend_mul, cull_back;

uniform float snap_resolution : hint_range(60.0, 480.0, 1.0) = 100.0; // keep equal to the chunk material
uniform vec3 char_color : source_color = vec3(0.08, 0.05, 0.05);

varying float amount;

void vertex() {
	amount = COLOR.a;
	// Same vertex snapping as models.gdshader, or the overlay wobbles against the block.
	vec4 clip = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	if (!IN_SHADOW_PASS) {
		vec2 ndc = clip.xy / clip.w;
		ndc = round(ndc * snap_resolution) / snap_resolution;
		clip.xy = ndc * clip.w;
	}
	POSITION = clip;
}

void fragment() {
	ALBEDO = mix(vec3(1.0), char_color, amount);
}
