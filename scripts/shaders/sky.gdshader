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

// Centred on 0, so a threshold of 0 covers about half the sky.
// `octaves` < 4 only for the blurry ambient cubemap, where the fine detail can't be seen.
float fbm(vec3 p, int octaves) {
	float sum = 0.0;
	float amp = 0.5;
	for (int i = 0; i < octaves; i++) {
		sum += amp * perlin(p);
		p = p * 2.03 + vec3(17.1, 9.3, 3.7); // higher octaves also evolve faster in time
		amp *= 0.5;
	}
	return sum;
}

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
// `size` is the half-width in radians, same meaning as before.
vec3 body_uv(vec3 dir, vec3 body_dir, float size, vec3 up_axis) {
	float c = dot(dir, body_dir);
	if (c <= 0.0) return vec3(0.0);
	vec3 off = dir / c - body_dir;
	vec3 right = normalize(cross(body_dir, up_axis));
	vec2 p = vec2(dot(off, right), dot(off, up_axis)) / tan(size) * 0.5 + 0.5;
	p.y = 1.0 - p.y; // texture v runs downward
	float inside = step(0.0, p.x) * step(p.x, 1.0) * step(0.0, p.y) * step(p.y, 1.0);
	return vec3(p, inside);
}

// Picks one cell of a row-major atlas (frame 0 = top-left).
vec2 atlas_uv(vec2 uv, vec2 grid, float frame) {
	float f = mod(floor(frame), grid.x * grid.y);
	vec2 cell = vec2(mod(f, grid.x), floor(f / grid.x));
	return (cell + uv) / grid;
}

void sky() {
	vec3 dir = EYEDIR;
	float y = max(dir.y, 0.0); // below the horizon we just keep the horizon colour (matches the fog)

	// Base gradient
	float yq = floor(y * sky_bands + 0.5) / sky_bands; // PSX: hard colour bands, not a smooth gradient
	vec3 col = mix(sky_horizon, sky_top, pow(yq, 0.45));

	// Warm glow on the side of the sky facing the sun, strongest at sunrise/sunset
	vec2 flat_dir = normalize(dir.xz + vec2(1e-5));
	vec2 flat_sun = normalize(sun_dir.xz + vec2(1e-5));
	float facing = pow(max(dot(flat_dir, flat_sun), 0.0), 3.0);
	float band = 1.0 - smoothstep(0.0, 0.75, y);
	float glow_w = floor(dusk * facing * band * 0.85 * 5.0 + 0.5) / 5.0; // PSX: banded sunset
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
	col += halo_col * halo * sun_up * above;

	// Sun, moon and stars are left out of the ambient-light cubemap so they don't light the world twice.
	if (!AT_CUBEMAP_PASS) {
		// The sun's path rotates around this axis, so using it as "up" keeps the sprites upright.
		vec3 up_axis = transpose(celestial_basis) * vec3(0.0, 0.0, 1.0);

		// Stars and moon are scaled by star_amount, so skip them in the day (a uniform, so no divergence).
		if (star_amount > 0.0) {
			col += stars(dir) * star_amount * above; // first, so the moon draws over them

			vec3 m = body_uv(dir, -sun_dir, moon_size, up_axis);
			float mc = max(-sun_cos, 0.0);
			float mc2 = mc * mc;
			float mc6 = mc2 * mc2 * mc2;
			float mc12 = mc6 * mc6;
			float mc24 = mc12 * mc12;
			float moon_halo = floor(mc24 * mc24 * 4.0) / 4.0 * 0.15; // pow(mc, 48)
			col += vec3(0.5, 0.6, 1.0) * moon_halo * star_amount * above;
			if (m.z > 0.5) {
				vec4 t = textureLod(moon_texture, atlas_uv(m.xy, moon_atlas, moon_frame), 0.0);
				col = mix(col, t.rgb * 1.5, t.a * star_amount * horizon_cut);
			}
		}

		vec3 s = body_uv(dir, sun_dir, sun_size, up_axis);
		if (s.z > 0.5) {
			vec4 t = textureLod(sun_texture, atlas_uv(s.xy, sun_atlas, sun_frame), 0.0);
			vec3 tint = mix(vec3(1.0, 0.95, 0.85), glow_color, dusk * 0.7);
			col = mix(col, t.rgb * tint * 2.0, t.a * horizon_cut);
		}

		if (dir.y < 0.0 && space_amount > 0.0) {
			float R = mix(planet_size_near, planet_size_far, space_amount);
			vec2 off = dir.xz / sin(R);          // position on the disc, -1..1
			float r2 = dot(off, off);
			if (r2 < 1.0) {
				vec3 n = vec3(off.x, sqrt(1.0 - r2), off.y); // sphere normal (x, up, z)
				vec2 planet_uv = planet_center + off * 0.5;
				vec3 albedo = textureLod(planet_texture, planet_uv, 0.0).rgb;

				// Clouds: the same noise, wind and weather cells as the sky layer, so what's overhead is
				// what you see from orbit (just in bigger pixels). planet_uv is unwrapped, so this is a world XZ.
				vec2 pxz = planet_uv * planet_world_size;
				vec2 pcell = floor(pxz / cloud_size * planet_cloud_pixels);
				vec2 pmid = (pcell + 0.5) / planet_cloud_pixels * cloud_size;
				float pcover = weather_cover(pmid);
				if (pcover < 0.0) {
					pcover = cloud_cover;
				} else {
					// The map only covers the cells around the player and repeats its edge past that,
					// which would smear stripes across the planet, so fade to the average instead.
					vec2 rmin = g_weather_rect.xy;
					vec2 rmax = rmin + g_weather_rect.z * g_weather_rect.w;
					vec2 outside = max(max(rmin - pmid, pmid - rmax), vec2(0.0));
					pcover = mix(pcover, planet_far_cover, smoothstep(0.0, planet_far_fade, length(outside)));
				}
				vec2 cp = pcell / planet_cloud_pixels - cloud_offset;
				float cthr = mix(0.35, -0.55, pow(pcover, 1.5));
				float pcov = smoothstep(cthr, cthr + cloud_softness, fbm(vec3(cp, cloud_phase), 4));
				pcov *= smoothstep(0.0, 0.05, pcover); // exactly clear at 0
				pcov = floor(pcov * 3.0 + 0.5) / 3.0;       // PSX opacity steps
				albedo = mix(albedo, vec3(0.95), pcov * 0.9);
				float light = floor(clamp(dot(n, sun_dir), 0.0, 1.0) * 9.0 + 0.5) / 9.0; // PSX: banded
				vec3 planet = albedo * (0.06 + 0.94 * light);
				planet += vec3(0.3, 0.5, 1.0) * pow(1.0 - n.y, 3.0) * (0.15 + 0.85 * light); // edge haze
				float vis = floor(smoothstep(0.1, 0.6, space_amount) * 4.0 + 0.5) / 4.0;
				col = mix(col, planet, vis);
			}
		}
	}

	// Clouds: the sky is treated as a flat layer overhead
	float t = (cloud_height - camera_pos.y) / (dir.y + 1e-5);
	if (abs(dir.y) > 0.001 && t > 0.0 && space_amount < 1.0) {
		vec2 hit = camera_pos.xz + dir.xz * t;
		vec2 cell = floor(hit / cloud_size * cloud_pixels); // PSX: the cloud pixel this ray lands in

		// Everything that fades the clouds without the noise, worked out first so the costly noise can be
		// skipped wherever it couldn't show (fogged out, edge-on, inside the layer, clear weather).
		// Same depth fog as the terrain. Once per cloud pixel (from its centre), so the fade doesn't cut the
		// big pixels into curved slivers, and after the opacity steps, so it fades smoothly instead of in bands.
		vec2 mid = (cell + 0.5) / cloud_pixels * cloud_size;
		float cell_dist = length(vec3(mid.x - camera_pos.x, cloud_height - camera_pos.y, mid.y - camera_pos.z));
		float fog_fade = 1.0 - pow(clamp(cell_dist / max(fog_end, 0.001), 0.0, 1.0), fog_curve);
		float fade = smoothstep(0.0, 0.15, abs(dir.y))                      // was dir.y
				* smoothstep(0.0, 6.0, abs(cloud_height - camera_pos.y)) // thin out while inside the layer
				* (1.0 - space_amount);                                  // gone in space

		// Rounded to thirds below, so anything under 1/6 is no cloud at all.
		if (fog_fade > 0.0 && fade >= 1.0 / 6.0) {
			// Cover of the weather cell this bit of sky is over, so distant storms and clear patches show.
			// Sampled once per cloud pixel: per screen pixel, the edges would cut the big pixels into slivers.
			float cover = weather_cover(mid);
			if (cover < 0.0) cover = cloud_cover;
			fade *= smoothstep(0.0, 0.05, cover); // exactly clear at 0

			if (fade >= 1.0 / 6.0) {
				vec2 plane = cell / cloud_pixels - cloud_offset;
				vec3 p = vec3(plane, cloud_phase);
				// The ambient cubemap is blurred to mush, so the two finest octaves wouldn't show there.
				int octaves = AT_CUBEMAP_PASS ? 2 : 4;

				// Coverage: a lower threshold lets more of the noise count as cloud.
				// pow() makes the slider feel even (0.5 = partly cloudy, 1.0 = solid overcast).
				float thr = mix(0.35, -0.55, pow(cover, 1.5));
				float density = fbm(p, octaves);
				float cov = smoothstep(thr, thr + cloud_softness, density) * fade;
				cov = floor(cov * 3.0 + 0.5) / 3.0; // PSX: a few opacity steps instead of soft edges
				cov *= fog_fade;

				// The second noise lookup (for lighting) only where there's cloud to light.
				if (cov > 0.0) {
					// Cheap lighting: if it's thinner toward the sun, we're near a sunlit edge.
					float density_sun = fbm(p + vec3(flat_sun * 0.12, 0.0), octaves);
					float lit = step(density_sun, density); // PSX: two tones, lit or shaded

					// Heavy cover = darker, greyer clouds.
					float overcast = smoothstep(0.6, 1.0, cover);

					// Clouds on the sun's side of the sky glow more at dusk.
					float sun_side = max(dot(flat_dir, flat_sun), 0.0);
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
					if (AT_CUBEMAP_PASS) cloud *= 0.35;
					col = mix(col, cloud, cov * mix(0.95, 1.0, overcast));
				}
			}
		}
	}

	// Darker "ground" in the ambient cubemap, so downward faces aren't lit like the sky.
	if (AT_CUBEMAP_PASS) {
		col *= mix(1.0, 0.45, 1.0 - smoothstep(-0.25, 0.0, dir.y));
	}

	COLOR = col;
}
