shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_disabled, vertex_lighting;

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;

uniform float snap_resolution : hint_range(60.0, 480.0, 1.0) = 100.0; // keep equal to the chunk material
uniform float pixel_density = 4.0; // noise cells per block (higher = finer PSX "pixels")

group_uniforms depth_fog;
uniform vec3 shallow_color : source_color = vec3(0.25, 0.6, 0.75);
uniform vec3 deep_color : source_color = vec3(0.05, 0.12, 0.35);
uniform float fog_distance = 8.0;   // blocks of water until fully "deep"
uniform float depth_bands = 6.0;    // colour steps between shallow and deep
uniform float min_alpha : hint_range(0.0, 1.0) = 0.4;
uniform float max_alpha : hint_range(0.0, 1.0) = 0.95;

group_uniforms foam;
uniform vec3 foam_color : source_color = vec3(0.9, 0.97, 1.0);
uniform float foam_width = 0.6;     // blocks of water depth that can have foam
uniform float foam_scale = 1.2;
uniform float foam_speed = 0.4;

group_uniforms surface;
uniform float ripple_scale = 0.8;
uniform float ripple_speed = 0.25;
uniform float ripple_threshold = 1.3;
uniform float ripple_strength : hint_range(0.0, 1.0) = 0.15;
uniform vec3 fresnel_color : source_color = vec3(0.7, 0.85, 1.0);
uniform float fresnel_strength : hint_range(0.0, 1.0) = 0.6;
group_uniforms;

varying vec3 world_pos;
varying vec3 world_normal;

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
			mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);

	// Same snapping as models.gdshader, or the water wobbles against the terrain.
	vec4 clip = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	if (!IN_SHADOW_PASS) {
		vec2 ndc = clip.xy / clip.w;
		ndc = round(ndc * snap_resolution) / snap_resolution;
		clip.xy = ndc * clip.w;
	}
	POSITION = clip;
}

void fragment() {
	// How much stuff is behind this pixel of water, in blocks (along the view ray).
	float scene_depth = texture(depth_texture, SCREEN_UV).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, scene_depth, 1.0);
	float thickness = max(-(behind.z / behind.w) + VERTEX.z, 0.0);

	// Depth fog: deeper = darker, more opaque. Banded to match the PSX look.
	float d = pow(clamp(thickness / fog_distance, 0.0, 1.0), 0.6);
	d = floor(d * depth_bands + 0.5) / depth_bands;
	vec3 col = mix(shallow_color, deep_color, d);
	float alpha = mix(min_alpha, max_alpha, d);

	vec2 cell = floor(world_pos.xz * pixel_density) / pixel_density; // chunky, stable in world space

	// Foam: thin water = contact with a block. Noise breaks it up, hard edges keep it pixelated.
	float n = vnoise(cell * foam_scale + vec2(TIME, -TIME * 0.7) * foam_speed);
	float width = foam_width * (0.85 + 0.15 * sin(TIME * 2.0 + n * 6.28));
	float edge = 1.0 - thickness / width;
	float foam = step(n, edge) * step(0.001, edge);

	// Glints drifting across the top surface.
	float top = step(0.7, world_normal.y);
	float r = vnoise(cell * ripple_scale + vec2(TIME * ripple_speed, 0.0))
			+ vnoise(cell * ripple_scale * 1.9 - vec2(0.0, TIME * ripple_speed));
	col += step(ripple_threshold, r) * top * ripple_strength;

	// Fresnel: more opaque and sky-tinted at grazing angles.
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	col = mix(col, fresnel_color, f * fresnel_strength * 0.5);
	alpha = mix(alpha, 1.0, f * fresnel_strength);

	ALBEDO = mix(col, foam_color, foam);
	ALPHA = max(alpha, foam);
}
