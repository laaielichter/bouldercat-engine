shader_type spatial;
render_mode cull_disabled, depth_draw_always;
// The water of BcFlow. "bc_state" has for each column: height, depth, and the speed in x and z.

#include "res://addons/bouldercat/water.gdshaderinc"

uniform sampler2D bc_state : filter_nearest, repeat_disable;
uniform float bc_square = 1.0;
uniform float bc_time = 0.0;

varying vec2 rest;
varying vec2 stream;
varying vec3 up_here;
varying float deep;

// The height of the column beside this one. Where that is dry the water ends, so it doesn't count.
float level_at(ivec2 at, float mine) {
	vec4 there = texelFetch(bc_state, clamp(at, ivec2(0), textureSize(bc_state, 0) - 1), 0);
	return there.y > 0.002 ? there.x : mine;
}

void vertex() {
	int wide = textureSize(bc_state, 0).x;
	ivec2 at = ivec2(VERTEX_ID % wide, VERTEX_ID / wide);
	vec4 here = texelFetch(bc_state, at, 0);
	VERTEX.y = here.x;
	deep = here.y > 0.002 ? here.y : 0.0;
	stream = here.zw;
	rest = VERTEX.xz;
	up_here = normalize(vec3(level_at(at - ivec2(1, 0), here.x) - level_at(at + ivec2(1, 0), here.x), 2.0 * bc_square, level_at(at - ivec2(0, 1), here.x) - level_at(at + ivec2(0, 1), here.x)));
	NORMAL = up_here;
}

float ripples(vec2 p) {
	return noise(p) + 0.6 * noise(p * 2.3 + 7.0);
}

void fragment() {
	if (deep < 0.004) {
		discard;
	}
	float far = length(VERTEX);
	vec3 look = normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz);
	// The ripples go along with the stream. Two layers take turns, so that neither is ever stretched far.
	float speed = length(stream);
	float phase_a = fract(bc_time * 0.6);
	float phase_b = fract(bc_time * 0.6 + 0.5);
	float turn = abs(1.0 - 2.0 * phase_a);
	vec2 still = vec2(bc_time * 0.2, bc_time * 0.13);
	vec2 p_a = (rest - stream * phase_a / 0.6) * 1.8 + still;
	vec2 p_b = (rest - stream * phase_b / 0.6) * 1.8 + still + 31.7;
	float here = mix(ripples(p_a), ripples(p_b), turn);
	vec2 slope = vec2(mix(ripples(p_a + vec2(0.1, 0.0)), ripples(p_b + vec2(0.1, 0.0)), turn), mix(ripples(p_a + vec2(0.0, 0.1)), ripples(p_b + vec2(0.0, 0.1)), turn)) - here;
	slope *= (0.6 + min(speed, 4.0) * 0.8) * (1.0 - smoothstep(20.0, 90.0, far)) * smoothstep(0.0, 0.3, deep);
	vec3 up = normalize(normalize(up_here) + vec3(-slope.x, 0.0, -slope.y));
	vec3 mirrored = reflect(look, up);
	if (FRONT_FACING && mirrored.y < 0.03) {
		up = normalize(normalize(vec3(mirrored.x, 0.03, mirrored.z)) - look);
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(FRONT_FACING ? up : -up, 0.0)).xyz);

	vec2 bent = SCREEN_UV + (NORMAL.xy - normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz).xy) * 0.05 / (1.0 + far * 0.05) * smoothstep(0.0, 0.5, deep);
	float thick = water_behind(bent, INV_PROJECTION_MATRIX, VERTEX.z);
	if (thick < 0.0) { // Something in front of the water: don't smear it over the water.
		bent = SCREEN_UV;
		thick = water_behind(SCREEN_UV, INV_PROJECTION_MATRIX, VERTEX.z);
	}
	vec3 behind = textureLod(screen_texture, bent, 0.0).rgb;
	float murk = 1.0 - exp(-max(thick, 0.0) * 2.0 / clearness);
	vec3 water = mix(shallow_color, deep_color, 1.0 - exp(-max(thick, 0.0) / clearness));
	// White where it is fast.
	float white = smoothstep(1.5, 5.0, speed) * smoothstep(0.5, 1.1, here) * (foam > 0.0 && FRONT_FACING ? 1.0 : 0.0);

	ALBEDO = mix(water * murk, foam_color, white);
	EMISSION = behind * (1.0 - murk) * (1.0 - white) * mix(vec3(1.0), shallow_color * 2.0, 0.3);
	ROUGHNESS = mix(0.06 + 0.2 * smoothstep(20.0, 600.0, far), 0.8, white);
	SPECULAR = 0.35;
	METALLIC = 0.0;
}
