#ifndef WEATHER_MAP_INCLUDED
#define WEATHER_MAP_INCLUDED

// Cloud cover of the weather cells around the player, set by weather.gd. One texel per cell (R = cover).
global uniform sampler2D g_weather_map;
global uniform vec4 g_weather_rect; // world X, world Z of the map's corner, cell size (blocks), cells across (0 = no map)

// Cloud cover (0..1) at a world XZ point, blended between cells (same blend as Weather._update_local).
// Past the map's edge it repeats the edge cells. Returns -1 when there's no map.
// texelFetch, so it doesn't depend on the sampler's filter/repeat settings.
float weather_cover(vec2 xz) {
	int n = int(g_weather_rect.w);
	if (n < 2) return -1.0;
	vec2 g = clamp((xz - g_weather_rect.xy) / g_weather_rect.z - 0.5, vec2(0.0), vec2(float(n - 1)));
	ivec2 i = min(ivec2(floor(g)), ivec2(n - 2));
	vec2 f = g - vec2(i);
	f = f * f * (3.0 - 2.0 * f); // smoothstep: rounder blobs than plain bilinear
	float a = texelFetch(g_weather_map, i, 0).r;
	float b = texelFetch(g_weather_map, i + ivec2(1, 0), 0).r;
	float c = texelFetch(g_weather_map, i + ivec2(0, 1), 0).r;
	float d = texelFetch(g_weather_map, i + ivec2(1, 1), 0).r;
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

#endif
