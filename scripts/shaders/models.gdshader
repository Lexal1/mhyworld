shader_type spatial;
render_mode blend_mix, cull_back, depth_prepass_alpha, /*shadows_disabled,*/ specular_disabled, vertex_lighting;
#include "res://scripts/shaders/cloud_noise.gdshaderinc"

uniform sampler2D albedo_texture: source_color, filter_nearest;

uniform vec2 texture_tile = vec2(1,1);

uniform bool  snap_enabled = true;
uniform float snap_resolution : hint_range(60.0, 480.0, 1.0) = 148.0;

uniform float affine_weight : hint_range(0.0, 1.0) = 0.1; //0 = no affine, 1 = full affine

uniform float emission_energy : hint_range(0.0, 8.0) = 1.0;

uniform vec4 albedo_color : source_color = vec4(1.0);

varying vec2 uv_affine;
varying vec2 uv_persp;
varying float clip_w;

varying vec3 world_pos;

varying float emit;

void vertex() {
	vec4 view_space_pos = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec4 clip_space_pos = PROJECTION_MATRIX * view_space_pos;

	if (snap_enabled && !IN_SHADOW_PASS) {
		vec2 ndc = clip_space_pos.xy / clip_space_pos.w;
		ndc = round(ndc * snap_resolution) / snap_resolution;
		clip_space_pos.xy = ndc * clip_space_pos.w;
	}
	clip_w    = clip_space_pos.w;
	uv_affine = UV * clip_w;
	uv_persp  = UV;
	emit = 1.0 - COLOR.r; // no vertex color = white = no emission
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	
	POSITION = clip_space_pos;
}

void fragment() {
	vec2 uv_aff = uv_affine / clip_w;
	vec2 uv_final = mix(uv_persp, uv_aff, affine_weight);
	
	vec4 albedo = texture(albedo_texture, uv_final * texture_tile);
	ALBEDO = albedo.rgb * albedo_color.rgb;
	ALBEDO *= 1.0 - cloud_shadow(world_pos, TIME) * 0.25; // 0.45 = how dark shadows get
	ALPHA = albedo.a * albedo_color.a;
	
	EMISSION = albedo.rgb * emit * emission_energy;
}
