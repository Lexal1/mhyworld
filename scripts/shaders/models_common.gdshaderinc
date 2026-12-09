// Shared body of models.gdshader (alpha blended), models_cutout.gdshader (alpha scissor) and
// models_opaque.gdshader. Define MODELS_BLEND or MODELS_CUTOUT before including; neither = opaque.
// Chunks split their faces between the three by tile (see BlockSurfaces), so only translucent
// tiles pay for the transparent pass.
#include "res://scripts/shaders/cloud_noise.gdshaderinc"

uniform sampler2D albedo_texture: source_color, filter_nearest;

uniform vec2 texture_tile = vec2(1,1);

uniform bool  snap_enabled = true;
uniform float snap_resolution : hint_range(60.0, 480.0, 1.0) = 148.0;

uniform float affine_weight : hint_range(0.0, 1.0) = 0.1; //0 = no affine, 1 = full affine

uniform float emission_energy : hint_range(0.0, 8.0) = 1.0;

uniform vec4 albedo_color : source_color = vec4(1.0);

// Seasonal tile swaps (Seasons sets g_season_tiles). Only for meshes whose vertex colours carry the
// block index in g/b and the face in a (chunk terrain); everything else must leave this off.
uniform bool seasonal = false;
uniform vec2 atlas_tiles = vec2(16.0, 16.0); // Global.TEXTURE_ATLAS_SIZE
global uniform sampler2D g_season_tiles : filter_nearest; // 6 columns (faces) per half-season, one row per block
global uniform float g_season_time; // half-seasons since the year began (wraps), with the fraction
global uniform vec2 g_season_shape; // x = spread (in half-seasons), y = bias (higher = more blocks switch right at the turn)

// Grass tint (blocks with Block.tinted): UV2.y = 1 + noise (0..1) blends from a to b; 0 = untinted.
uniform vec4 grass_tint_a : source_color = vec4(1.0, 0.93, 0.62, 1.0); // noise 0: dry, warm
uniform vec4 grass_tint_b : source_color = vec4(0.72, 0.95, 0.78, 1.0); // noise 1: lush, cool
uniform float grass_tint_strength : hint_range(0.0, 1.0) = 1.0;
uniform int grass_tint_steps : hint_range(2, 16) = 5; // number of shades between a and b

varying float tint;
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
	vec2 uv = UV;
	if (seasonal) {
		ivec2 size = textureSize(g_season_tiles, 0);
		int block = int(round(COLOR.g * 255.0)) + int(round(COLOR.b * 255.0)) * 256;
		int face = int(round(COLOR.a * 255.0));
		int halves = size.x / 6;
		if (face < 6 && block < size.y && halves > 0) {
			// Each block (UV2.x = its random) switches a bit before or after the turn, most of them close to it.
			float k = UV2.x * 2.0 - 1.0;
			float when = g_season_time + sign(k) * pow(abs(k), g_season_shape.y) * 0.5 * g_season_shape.x;
			int half_season = int(mod(floor(when), float(halves)));
			vec4 t = round(texelFetch(g_season_tiles, ivec2(half_season * 6 + face, block), 0) * 255.0);
			uv += (t.rg - t.ba) / atlas_tiles; // shown tile - own tile
		}
	}
	clip_w    = clip_space_pos.w;
	uv_affine = uv * clip_w;
	uv_persp  = uv;
	tint = UV2.y;
	emit = 1.0 - COLOR.r; // no vertex color = white = no emission
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	
	POSITION = clip_space_pos;
}

void fragment() {
	vec2 uv_aff = uv_affine / clip_w;
	vec2 uv_final = mix(uv_persp, uv_aff, affine_weight);
	
	vec4 albedo = texture(albedo_texture, uv_final * texture_tile);
	ALBEDO = albedo.rgb * albedo_color.rgb;
	if (tint > 0.5) {
		float steps = float(max(grass_tint_steps, 2) - 1);
		float n = round(clamp(tint - 1.0, 0.0, 1.0) * steps) / steps;
		vec3 t = mix(grass_tint_a.rgb, grass_tint_b.rgb, n);
		ALBEDO *= mix(vec3(1.0), t, grass_tint_strength);
	}
	ALBEDO *= 1.0 - cloud_shadow(world_pos, TIME) * 0.25; // 0.45 = how dark shadows get
#if defined(MODELS_BLEND)
	ALPHA = albedo.a * albedo_color.a;
#elif defined(MODELS_CUTOUT)
	ALPHA = albedo.a * albedo_color.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
#endif
	
	EMISSION = albedo.rgb * emit * emission_energy;
}
