shader_type sky;

#include "res://scripts/shaders/weather_map.gdshaderinc"

// Colours, sun direction and time-of-day amounts are set by day_night.gd every frame.
uniform vec3 sky_top : source_color = vec3(0.25, 0.5, 0.85);
uniform vec3 sky_horizon : source_color = vec3(0.7, 0.83, 0.93);
uniform vec3 glow_color : source_color = vec3(1.0, 0.55, 0.25);
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);   // points TOWARD the sun
uniform mat3 celestial_basis;                 // world -> star field, so stars turn with the sun
uniform float dusk : hint_range(0.0, 1.0) = 0.0;        // 1 at sunrise/sunset
uniform float daylight : hint_range(0.0, 1.0) = 1.0;
uniform float star_amount : hint_range(0.0, 1.0) = 0.0; // 1 at night

// Look, tweak these on the material.
uniform float sun_size = 0.045;   // angular radius in radians (real sun is ~0.005, too tiny for a game)
uniform sampler2D sun_texture : source_color, filter_nearest, repeat_disable;
uniform vec2 sun_atlas = vec2(1.0, 1.0);   // columns, rows
uniform float sun_frame = 0.0;

uniform float moon_size = 0.05;
uniform sampler2D moon_texture : source_color, filter_nearest, repeat_disable;
uniform vec2 moon_atlas = vec2(4.0, 2.0);  // columns, rows
uniform float moon_frame = 0.0;

uniform float cloud_cover : hint_range(0.0, 1.0) = 0.5; // over the player, set by clouds.gd. The cloud layer uses the weather map instead when there is one.
uniform vec2 cloud_offset = vec2(0.0); // how far the clouds have blown, in noise units. weather.gd adds up the wind into this.
uniform float cloud_phase = 0.0;        // how far the shapes have morphed (time * cloud_evolve), set by weather.gd
uniform float cloud_evolve = 0.03;         // how fast the shapes morph in place (read by weather.gd, which sets cloud_phase)
uniform float cloud_softness = 0.2;        // higher = fluffier edges
uniform float sky_bands = 10.0;            // PSX: gradient colour steps from horizon to zenith
uniform float cloud_pixels = 32.0;         // PSX: cloud cells per noise unit (lower = chunkier)

uniform float space_amount : hint_range(0.0, 1.0) = 0.0; // day_night.gd
uniform vec3 camera_pos = vec3(0.0);                      // space_system.gd
uniform float cloud_height = 90.0;                        // world Y of the cloud layer
uniform float cloud_size = 64.0;                          // blocks per noise unit
uniform float fog_end = 320.0;  // fog.gd: the environment's fog_depth_end (times cloud_fog_scale), so clouds fade out in fog
uniform float fog_curve = 3.0;  // fog.gd: the environment's fog_depth_curve
uniform float heavy_fog : hint_range(0.0, 1.0) = 0.0; // fog.gd: 1 in thick fog. Hides the sun, moon and stars.
uniform float heavy_fog_flatten : hint_range(0.0, 1.0) = 0.85; // fog.gd: how close to one colour the sky gets at heavy_fog 1
uniform sampler2D planet_texture : source_color, filter_nearest, repeat_enable;
uniform vec2 planet_center = vec2(0.5); // player's position as 0..1 across the world (space_system.gd)
uniform float planet_size_near = 1.3;                     // radians, planet shrinks as you rise
uniform float planet_size_far = 0.7;
uniform float planet_world_size = 2048.0; // blocks across the world (space_system.gd)
uniform float planet_cloud_pixels = 4.0;  // PSX: planet cloud cells per noise unit (the sky layer's are too small to see from orbit)
uniform float planet_far_cover = 0.5;     // cover past the weather map, where no weather is simulated (weather.gd: the map's average)
uniform float planet_far_fade = 300.0;    // blocks past the map's edge over which the weather fades into planet_far_cover

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

// No sin(), so weather/cloud_noise.gd can reproduce it on the CPU (keep the two in step).
vec3 hash33(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return normalize(-1.0 + 2.0 * fract((p.xxy + p.yxx) * p.zyx) + vec3(1e-4));
}

// 3D Perlin (gradient) noise, roughly -0.5..0.5. The 3rd axis is time, so clouds morph instead of just sliding.
float perlin(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0); // quintic fade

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

// Octaves 0-1 and 2-3 of the cloud fbm, kept apart so the lighting lookup can reuse just the coarse half.
// lo + hi is exactly the old 4-octave fbm (weather/cloud_noise.gd must stay in step with it).
float fbm_lo(vec3 p) {
	return 0.5 * perlin(p) + 0.25 * perlin(p * 2.03 + vec3(17.1, 9.3, 3.7));
}
vec3 fbm_hi_point(vec3 p) { // where octave 2 starts, after two of fbm's p = p * 2.03 + offset steps
	p = p * 2.03 + vec3(17.1, 9.3, 3.7);
	return p * 2.03 + vec3(17.1, 9.3, 3.7);
}
float fbm_hi(vec3 p) {
	vec3 q = fbm_hi_point(p);
	return 0.125 * perlin(q) + 0.0625 * perlin(q * 2.03 + vec3(17.1, 9.3, 3.7));
}
float fbm4(vec3 p) { return fbm_lo(p) + fbm_hi(p); }

vec3 stars(vec3 dir) {
	vec3 d = (celestial_basis * dir) * 70.0;
	vec3 id = floor(d);
	vec3 f = fract(d) - 0.5;
	float h = hash31(id);
	float s = step(0.992, h) * step(length(f), 0.3); // PSX: hard-edged dots
	vec3 tint = mix(vec3(0.7, 0.8, 1.0), vec3(1.0, 0.9, 0.7), hash31(id + 7.0));
	return tint * s * (0.6 + 2.0 * fract(h * 97.0));
}

// Returns (u, v, inside). Maps a view direction onto a square facing `body_dir`.
// `size` is the half-width in radians. Branchless: behind the viewer, inside is 0.
vec3 body_uv(vec3 dir, vec3 body_dir, float size, vec3 up_axis) {
	float c = dot(dir, body_dir);
	float front = step(1e-4, c);
	vec3 off = dir / max(c, 1e-4) - body_dir;
	vec3 right = normalize(cross(body_dir, up_axis));
	vec2 p = vec2(dot(off, right), dot(off, up_axis)) / tan(size) * 0.5 + 0.5;
	p.y = 1.0 - p.y; // texture v runs downward
	vec2 in2 = step(vec2(0.0), p) * step(p, vec2(1.0));
	return vec3(clamp(p, 0.0, 1.0), in2.x * in2.y * front);
}

// Picks one cell of a row-major atlas (frame 0 = top-left).
vec2 atlas_uv(vec2 uv, vec2 grid, float frame) {
	float f = mod(floor(frame), grid.x * grid.y);
	vec2 cell = vec2(mod(f, grid.x), floor(f / grid.x));
	return (cell + uv) / grid;
}

// weather_cover() returns -1 without a weather map; fall back to `fallback` without branching.
float cover_or(float cover, float fallback) {
	return mix(cover, fallback, step(cover, -0.5));
}

// Branching here is only on uniforms or compile-time constants (AT_CUBEMAP_PASS), which every pixel
// takes the same way, so they cost nothing; per-pixel decisions are masks instead.
void sky() {
	vec3 dir = EYEDIR;
	float y = max(dir.y, 0.0); // below the horizon we just keep the horizon colour (matches the fog)

	// Base gradient
	float yq = floor(y * sky_bands + 0.5) / sky_bands; // PSX: hard colour bands, not a smooth gradient
	vec3 col = mix(sky_horizon, sky_top, pow(yq, 0.45));
	float fogged = heavy_fog * (1.0 - space_amount); // no weather fog up in space
	col = mix(col, sky_horizon, fogged * heavy_fog_flatten); // thick fog: the sky goes the fog's colour

	// Warm glow on the side of the sky facing the sun, strongest at sunrise/sunset
	vec2 flat_dir = normalize(dir.xz + vec2(1e-5));
	vec2 flat_sun = normalize(sun_dir.xz + vec2(1e-5));
	float sun_side = max(dot(flat_dir, flat_sun), 0.0);
	float facing = sun_side * sun_side * sun_side;
	float band = 1.0 - smoothstep(0.0, 0.75, y);
	float glow_w = floor(dusk * facing * band * 0.85 * (1.0 - fogged * heavy_fog_flatten) * 5.0 + 0.5) / 5.0; // PSX: banded sunset
	col = mix(col, glow_color, glow_w);

	// Halo around the sun
	float sun_cos = dot(dir, sun_dir);
	float above = mix(smoothstep(-0.1, 0.1, dir.y), 1.0, space_amount);
	float horizon_cut = mix(step(0.0, dir.y), 1.0, space_amount);
	float sun_up = smoothstep(-0.15, 0.05, sun_dir.y);
	vec3 halo_col = mix(vec3(1.0, 0.9, 0.7), glow_color, dusk);
	// Powers by multiplying rather than pow() (same result, no log/exp)
	float sc = max(sun_cos, 0.0);
	float sc2 = sc * sc;
	float sc6 = sc2 * sc2 * sc2;
	float sc12 = sc6 * sc6;
	float halo = sc12 * sc12 * 0.35 + sc6 * 0.12;
	halo = floor(halo * 24.0) / 32.0; // PSX: stepped halo
	float celestial = 1.0 - fogged; // sun, moon and stars fade out in thick fog
	col += halo_col * halo * sun_up * above * celestial;

	// Sun, moon and stars are left out of the ambient-light cubemap so they don't light the world twice.
	if (!AT_CUBEMAP_PASS) {
		// The sun's path rotates around this axis, so using it as "up" keeps the sprites upright.
		vec3 up_axis = transpose(celestial_basis) * vec3(0.0, 0.0, 1.0);

		// Stars and moon are scaled by star_amount, so skip them in the day (a uniform, so no divergence).
		float night = star_amount * celestial;
		if (night > 0.0) {
			col += stars(dir) * night * above; // first, so the moon draws over them

			float mc = max(-sun_cos, 0.0);
			float mc2 = mc * mc;
			float mc6 = mc2 * mc2 * mc2;
			float mc12 = mc6 * mc6;
			float mc24 = mc12 * mc12;
			float moon_halo = floor(mc24 * mc24 * 4.0) / 4.0 * 0.15; // pow(mc, 48)
			col += vec3(0.5, 0.6, 1.0) * moon_halo * night * above;

			vec3 m = body_uv(dir, -sun_dir, moon_size, up_axis);
			vec4 mt = textureLod(moon_texture, atlas_uv(m.xy, moon_atlas, moon_frame), 0.0);
			col = mix(col, mt.rgb * 1.5, mt.a * night * horizon_cut * m.z);
		}

		vec3 s = body_uv(dir, sun_dir, sun_size, up_axis);
		vec4 st = textureLod(sun_texture, atlas_uv(s.xy, sun_atlas, sun_frame), 0.0);
		vec3 sun_tint = mix(vec3(1.0, 0.95, 0.85), glow_color, dusk * 0.7);
		col = mix(col, st.rgb * sun_tint * 2.0, st.a * horizon_cut * s.z * celestial);

		// The planet below you, only while in space (a uniform, so no divergence).
		if (space_amount > 0.0) {
			float R = mix(planet_size_near, planet_size_far, space_amount);
			vec2 off = dir.xz / sin(R);          // position on the disc, -1..1
			float r2 = dot(off, off);
			float on_disc = step(dir.y, 0.0) * step(r2, 1.0);
			vec3 n = vec3(off.x, sqrt(max(1.0 - r2, 0.0)), off.y); // sphere normal (x, up, z)
			vec2 planet_uv = planet_center + off * 0.5;
			vec3 albedo = textureLod(planet_texture, planet_uv, 0.0).rgb;

			// Clouds: the same noise, wind and weather cells as the sky layer, so what's overhead is
			// what you see from orbit (just in bigger pixels). planet_uv is unwrapped, so this is a world XZ.
			vec2 pxz = planet_uv * planet_world_size;
			vec2 pcell = floor(pxz / cloud_size * planet_cloud_pixels);
			vec2 pmid = (pcell + 0.5) / planet_cloud_pixels * cloud_size;
			float pmap = weather_cover(pmid);
			// The map only covers the cells around the player and repeats its edge past that,
			// which would smear stripes across the planet, so fade to the average instead.
			vec2 rmin = g_weather_rect.xy;
			vec2 rmax = rmin + g_weather_rect.z * g_weather_rect.w;
			vec2 outside = max(max(rmin - pmid, pmid - rmax), vec2(0.0));
			float pfar = mix(pmap, planet_far_cover, smoothstep(0.0, planet_far_fade, length(outside)));
			float pcover = mix(pfar, cloud_cover, step(pmap, -0.5)); // no map: the cover over the player
			vec2 cp = pcell / planet_cloud_pixels - cloud_offset;
			float cthr = mix(0.35, -0.55, pow(pcover, 1.5));
			float pcov = smoothstep(cthr, cthr + cloud_softness, fbm4(vec3(cp, cloud_phase)));
			pcov *= smoothstep(0.0, 0.05, pcover); // exactly clear at 0
			pcov = floor(pcov * 3.0 + 0.5) / 3.0;       // PSX opacity steps
			albedo = mix(albedo, vec3(0.95), pcov * 0.9);
			float light = floor(clamp(dot(n, sun_dir), 0.0, 1.0) * 9.0 + 0.5) / 9.0; // PSX: banded
			vec3 planet = albedo * (0.06 + 0.94 * light);
			float rim = 1.0 - n.y;
			planet += vec3(0.3, 0.5, 1.0) * (rim * rim * rim) * (0.15 + 0.85 * light); // edge haze
			float vis = floor(smoothstep(0.1, 0.6, space_amount) * 4.0 + 0.5) / 4.0;
			col = mix(col, planet, vis * on_disc);
		}
	}

	// Clouds: the sky is treated as a flat layer overhead. Gone entirely in space (a uniform).
	if (space_amount < 1.0) {
		float dh = cloud_height - camera_pos.y;
		float t_raw = dh / (dir.y + 1e-5);
		// Rays that never reach the layer are masked out; t is clamped so they stay finite (0 * inf = NaN).
		float ray_ok = step(0.001, abs(dir.y)) * step(0.0, t_raw);
		float t = clamp(t_raw, 0.0, 1e5);
		vec2 hit = camera_pos.xz + dir.xz * t;
		vec2 cell = floor(hit / cloud_size * cloud_pixels); // PSX: the cloud pixel this ray lands in

		// Same depth fog as the terrain. Once per cloud pixel (from its centre), so the fade doesn't cut the
		// big pixels into curved slivers, and after the opacity steps, so it fades smoothly instead of in bands.
		vec2 mid = (cell + 0.5) / cloud_pixels * cloud_size;
		float cell_dist = length(vec3(mid.x - camera_pos.x, dh, mid.y - camera_pos.z));
		float fog_fade = 1.0 - pow(clamp(cell_dist / max(fog_end, 0.001), 0.0, 1.0), fog_curve);

		// Cover of the weather cell this bit of sky is over, so distant storms and clear patches show.
		// Sampled once per cloud pixel: per screen pixel, the edges would cut the big pixels into slivers.
		float cover = cover_or(weather_cover(mid), cloud_cover);

		float fade = smoothstep(0.0, 0.15, abs(dir.y))         // edge-on
				* smoothstep(0.0, 6.0, abs(dh))                // thin out while inside the layer
				* (1.0 - space_amount)                         // gone in space
				* smoothstep(0.0, 0.05, cover)                 // exactly clear at 0
				* ray_ok;

		vec3 p = vec3(cell / cloud_pixels - cloud_offset, cloud_phase);

		// Coverage: a lower threshold lets more of the noise count as cloud.
		// pow() makes the slider feel even (0.5 = partly cloudy, 1.0 = solid overcast).
		float thr = mix(0.35, -0.55, pow(cover, 1.5));
		// The ambient cubemap is blurred to mush, so the two finest octaves wouldn't show there.
		float lo = fbm_lo(p);
		float density = AT_CUBEMAP_PASS ? lo : lo + fbm_hi(p);
		float cov = smoothstep(thr, thr + cloud_softness, density) * fade;
		cov = floor(cov * 3.0 + 0.5) / 3.0; // PSX: a few opacity steps instead of soft edges
		cov *= fog_fade;

		// Cheap lighting: if it's thinner toward the sun, we're near a sunlit edge. Only the coarse
		// octaves (the fine ones barely move a lit/shaded edge), compared against the same octaves here.
		float lo_sun = fbm_lo(p + vec3(flat_sun * 0.12, 0.0));
		float lit = step(lo_sun, lo); // PSX: two tones, lit or shaded

		// Heavy cover = darker, greyer clouds.
		float overcast = smoothstep(0.6, 1.0, cover);

		// Clouds on the sun's side of the sky glow more at dusk.
		float tint = dusk * mix(0.5, 1.0, sun_side * sun_side);
		vec3 lit_col = mix(vec3(1.0), glow_color, tint) * mix(1.0, 0.6, overcast);

		// Shaded undersides go from blue-grey (day) to purple (dusk).
		vec3 shade_tone = mix(vec3(0.55, 0.6, 0.75), vec3(0.45, 0.4, 0.6), dusk);
		vec3 shade_col = lit_col * mix(shade_tone, vec3(0.5, 0.52, 0.58), overcast);

		// Keep clouds lit while the sun is near the horizon, but not once it's well below it.
		float dusk_light = dusk * smoothstep(-0.2, 0.0, sun_dir.y) * 0.8;
		float brightness = max(mix(0.05, 1.0, daylight), dusk_light);
		vec3 cloud = mix(shade_col, lit_col, lit) * brightness;
		// The ambient light is sampled from this sky. Bright white clouds would flood the world with light
		// (more cloud = brighter), so the ambient copy of the clouds is much dimmer than what you see.
		cloud *= AT_CUBEMAP_PASS ? 0.35 : 1.0;
		col = mix(col, cloud, cov * mix(0.95, 1.0, overcast));
	}

	// Darker "ground" in the ambient cubemap, so downward faces aren't lit like the sky.
	col *= AT_CUBEMAP_PASS ? mix(1.0, 0.45, 1.0 - smoothstep(-0.25, 0.0, dir.y)) : 1.0;

	COLOR = col;
}
