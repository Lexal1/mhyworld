global uniform vec3 g_sun_dir;
global uniform vec2 g_cloud_offset; // how far the clouds have blown, in noise units
global uniform vec4 g_cloud_params; // height, size, pixels, evolve
global uniform vec2 g_cloud_shadow; // strength, cloud cover over the player (used when there's no weather map)
#include "res://scripts/shaders/weather_map.gdshaderinc"

vec3 hash33(vec3 p) {
	p = vec3(dot(p, vec3(127.1, 311.7, 74.7)),
			dot(p, vec3(269.5, 183.3, 246.1)),
			dot(p, vec3(113.5, 271.9, 124.6)));
	return normalize(-1.0 + 2.0 * fract(sin(p) * 43758.5453123) + vec3(1e-4));
}

float perlin(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float n000 = dot(hash33(i + vec3(0.0, 0.0, 0.0)), f - vec3(0.0, 0.0, 0.0));
	float n100 = dot(hash33(i + vec3(1.0, 0.0, 0.0)), f - vec3(1.0, 0.0, 0.0));
	float n010 = dot(hash33(i + vec3(0.0, 1.0, 0.0)), f - vec3(0.0, 1.0, 0.0));
	float n110 = dot(hash33(i + vec3(1.0, 1.0, 0.0)), f - vec3(1.0, 1.0, 0.0));
	float n001 = dot(hash33(i + vec3(0.0, 0.0, 1.0)), f - vec3(0.0, 0.0, 1.0));
	float n101 = dot(hash33(i + vec3(1.0, 0.0, 1.0)), f - vec3(1.0, 0.0, 1.0));
	float n011 = dot(hash33(i + vec3(0.0, 1.0, 1.0)), f - vec3(0.0, 1.0, 1.0));
	float n111 = dot(hash33(i + vec3(1.0, 1.0, 1.0)), f - vec3(1.0, 1.0, 1.0));
	return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y),
			mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z);
}

float fbm(vec3 p) {
	float sum = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 4; i++) {
		sum += amp * perlin(p);
		p = p * 2.03 + vec3(17.1, 9.3, 3.7);
		amp *= 0.5;
	}
	return sum;
}

// 0 = sunlit, 1 = in cloud shadow (already scaled by strength).
float cloud_shadow(vec3 p, float time) {
	float strength = g_cloud_shadow.x;
	if (strength <= 0.0 || g_sun_dir.y <= 0.05) return 0.0;
	float t = (g_cloud_params.x - p.y) / g_sun_dir.y;
	if (t <= 0.0) return 0.0; // above the cloud layer
	vec2 hit = p.xz + g_sun_dir.xz * t; // where the sun ray crosses the cloud layer
	vec2 cell = floor(hit / g_cloud_params.y * g_cloud_params.z); // same cloud pixel as the sky
	float cover = weather_cover((cell + 0.5) / g_cloud_params.z * g_cloud_params.y);
	if (cover < 0.0) cover = g_cloud_shadow.y;
	// Overcast = flat light, no shadows. Exactly clear at 0.
	strength *= (1.0 - smoothstep(0.35, 0.85, cover)) * smoothstep(0.0, 0.05, cover);
	if (strength <= 0.0) return 0.0;
	float threshold = mix(0.35, -0.55, pow(cover, 1.5)); // same as sky.gdshader
	vec2 plane = cell / g_cloud_params.z - g_cloud_offset;
	float density = fbm(vec3(plane, time * g_cloud_params.w));
	return step(threshold, density) * strength;
}