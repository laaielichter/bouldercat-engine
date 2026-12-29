shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;
// A layer of snow over another material, as its next pass. BcSky adds it while there is snow, and takes it away again.

uniform float white = 0.0;
varying vec3 place;
varying vec3 up_side;

void vertex() {
	place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	up_side = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float spot(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

float patches(vec2 p) {
	vec2 square = floor(p);
	vec2 part = smoothstep(0.0, 1.0, fract(p));
	return mix(mix(spot(square), spot(square + vec2(1.0, 0.0)), part.x), mix(spot(square + vec2(0.0, 1.0)), spot(square + vec2(1.0)), part.x), part.y);
}

void fragment() {
	// First on what lies flat, and in patches.
	float where = normalize(up_side).y - (1.0 - white) * (0.55 + 0.4 * patches(mod(place.xz, 4096.0) * 0.7)) - 0.12;
	ALPHA = smoothstep(0.0, 0.25, where) * min(1.0, white * 3.0) * 0.96;
	ALBEDO = vec3(0.82, 0.86, 0.92);
	ROUGHNESS = 0.9;
}
