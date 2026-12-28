// What the shaders of BcWater and BcFlow share.

uniform vec3 shallow_color : source_color = vec3(0.13, 0.42, 0.42);
uniform vec3 deep_color : source_color = vec3(0.01, 0.07, 0.12);
uniform vec3 foam_color : source_color = vec3(0.9, 0.95, 0.95);
uniform float clearness = 5.0; // How many meters deep the bottom can still be seen.
uniform float foam = 0.6; // How deep the water is where it foams at the shore, in meters.
uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;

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
