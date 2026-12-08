#ifndef WEATHER_MAP_INCLUDED
#define WEATHER_MAP_INCLUDED

// Cloud cover of the weather cells around the player, set by weather.gd. One texel per cell (R = cover).
global uniform sampler2D g_weather_map;
global uniform vec4 g_weather_rect; // world X, world Z of the map's corner, cell size (blocks), cells across (0 = no map)
global uniform vec4 g_weather_warp; // drift X, drift Z (blocks), warp amount (blocks), warp wavelength (blocks)

// Bends the lookup so cells read as blobs instead of squares. Sines rather than noise, so Weather.warp()
// on the CPU gives the same answer (keep the two in step). In the drifting frame, so shapes travel with storms.
vec2 weather_warp(vec2 xz) {
	if (g_weather_warp.w <= 0.0) return xz;
	vec2 q = (xz - g_weather_warp.xy) / g_weather_warp.w;
	vec2 w = vec2(
		sin(q.y + 1.7 * sin(q.x * 0.63)) + 0.5 * sin(q.y * 2.31 + q.x * 1.37),
		sin(q.x + 1.7 * sin(q.y * 0.71)) + 0.5 * sin(q.x * 2.17 - q.y * 1.29));
	return xz + w * (g_weather_warp.z / 1.5);
}

// Cloud cover (0..1) at a world XZ point, blended between cells (same blend as Weather._update_local).
// Past the map's edge it repeats the edge cells. Returns -1 when there's no map.
// texelFetch, so it doesn't depend on the sampler's filter/repeat settings.
float weather_cover(vec2 xz) {
	int n = int(g_weather_rect.w);
	if (n < 2) return -1.0;
	xz = weather_warp(xz);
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
