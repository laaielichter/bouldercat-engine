shader_type spatial;
render_mode cull_disabled, depth_draw_always;
// The sea of BcWater. The waves are the same sum as in water.gd, so what floats lies on the water that is drawn.

const int WAVES = 8;

uniform vec4 bc_waves[WAVES]; // Direction in x and z, waves per 2 pi meters, height.
uniform float bc_speeds[WAVES];
uniform float bc_time = 0.0;
uniform float choppy = 0.7;
uniform vec4 bc_area = vec4(0.0); // Middle and half the size, in x and z. Size 0: everywhere.
uniform vec3 shallow_color : source_color = vec3(0.13, 0.42, 0.42);
uniform vec3 deep_color : source_color = vec3(0.01, 0.07, 0.12);
uniform vec3 foam_color : source_color = vec3(0.9, 0.95, 0.95);
uniform float clearness = 5.0; // How many meters deep the bottom can still be seen.
uniform float foam = 0.6; // How deep the water is where it foams at the shore, in meters.
uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;

varying vec2 rest; // Where this water would be without waves.
varying float crest;

void vertex() {
	vec3 place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	rest = place.xz;
	// Far away the points are too far apart for the waves; there only the light shows them.
	float near = 1.0 - smoothstep(150.0, 500.0, distance(place.xz, CAMERA_POSITION_WORLD.xz));
	crest = 0.0;
	for (int i = 0; i < WAVES; i++) {
		vec4 wave = bc_waves[i];
		float phase = dot(wave.xy, rest) * wave.z - bc_speeds[i] * bc_time;
		place.y += sin(phase) * wave.w * near;
		place.xz += wave.xy * cos(phase) * wave.w * choppy * near;
		crest += sin(phase) * wave.w;
	}
	VERTEX = (inverse(MODEL_MATRIX) * vec4(place, 1.0)).xyz;
}

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// From the surface to what is behind it, in meters along the view.
float water_behind(vec2 uv, mat4 from_projection, float surface) {
	float depth = textureLod(depth_texture, uv, 0.0).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 there = from_projection * vec4(vec3(uv, depth) * 2.0 - 1.0, 1.0);
#else
	vec4 there = from_projection * vec4(uv * 2.0 - 1.0, depth, 1.0);
#endif
	return surface - there.z / there.w;
}

void fragment() {
	if (bc_area.z > 0.0 && any(greaterThan(abs(rest - bc_area.xy), bc_area.zw))) {
		discard;
	}
	float far = length(VERTEX);
	vec3 look = normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz);
	vec2 slope = vec2(0.0);
	float high = 0.001;
	for (int i = 0; i < WAVES; i++) {
		vec4 wave = bc_waves[i];
		// A wave smaller than a pixel would only flicker. Seen from aside, pixels cover more water.
		float seen = clamp(1.5 - wave.z * far * 0.0015 / max(abs(look.y), 0.03), 0.0, 1.0);
		slope += wave.xy * cos(dot(wave.xy, rest) * wave.z - bc_speeds[i] * bc_time) * wave.z * wave.w * seen;
		high += wave.w;
	}
	// Ripples, too small to be real waves.
	float small = 1.0 - smoothstep(5.0, 60.0, far);
	vec2 p = rest * 1.7;
	vec2 drift = vec2(bc_time * 0.35, bc_time * 0.22);
	float here = noise(p + drift) + noise(p * 2.3 - drift);
	slope += vec2(noise(p + vec2(0.1, 0.0) + drift) + noise((p + vec2(0.1, 0.0)) * 2.3 - drift) - here, noise(p + vec2(0.0, 0.1) + drift) + noise((p + vec2(0.0, 0.1)) * 2.3 - drift) - here) * 0.8 * small;
	vec3 up = normalize(vec3(-slope.x, 1.0, -slope.y));
	// Water mirrors the sky or another wave, never the ground below it.
	vec3 mirrored = reflect(look, up);
	if (FRONT_FACING && mirrored.y < 0.03) {
		up = normalize(normalize(vec3(mirrored.x, 0.03, mirrored.z)) - look);
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(FRONT_FACING ? up : -up, 0.0)).xyz);

	// How much water there is behind this point.
	vec2 bent = SCREEN_UV + (NORMAL.xy - normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz).xy) * 0.06 / (1.0 + far * 0.05);
	float straight = water_behind(SCREEN_UV, INV_PROJECTION_MATRIX, VERTEX.z);
	float thick = water_behind(bent, INV_PROJECTION_MATRIX, VERTEX.z);
	if (thick < 0.0) { // Something in front of the water: don't smear it over the water.
		bent = SCREEN_UV;
		thick = straight;
	}
	vec3 behind = textureLod(screen_texture, bent, 0.0).rgb;
	float murk = 1.0 - exp(-max(thick, 0.0) * 2.0 / clearness);
	vec3 water = mix(shallow_color, deep_color, 1.0 - exp(-max(thick, 0.0) / clearness));

	float grain = noise(rest * 3.0 + drift) * 0.6 + noise(rest * 7.0 - drift) * 0.4;
	float white = (1.0 - smoothstep(0.0, foam, straight)) * step(0.35, grain + 0.3 * (1.0 - straight / max(foam, 0.001)));
	white = max(white, smoothstep(0.55, 0.85, crest / high) * smoothstep(0.45, 0.75, grain) * smoothstep(0.3, 1.0, high));
	white *= foam > 0.0 && FRONT_FACING ? 1.0 : 0.0;

	ALBEDO = mix(water * murk, foam_color, white);
	EMISSION = behind * (1.0 - murk) * (1.0 - white) * mix(vec3(1.0), shallow_color * 2.0, 0.3);
	ROUGHNESS = mix(0.06 + 0.2 * smoothstep(20.0, 600.0, far), 0.8, white);
	SPECULAR = 0.35;
	METALLIC = 0.0;
}
