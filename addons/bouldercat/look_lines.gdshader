// Dark lines around things and along their edges, for BcLook. It only draws the lines, so glass, water and smoke stay as they are.
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, ambient_light_disabled;

uniform sampler2D depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec4 line_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float width = 1.0;
uniform float reach = 90.0;

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

// One divided by the distance. On a flat surface this goes in a straight line, however far it tilts away.
float near_at(vec2 uv, mat4 back) {
	float raw = texture(depth, uv).x;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	raw = raw * 2.0 - 1.0;
#endif
	vec4 place = back * vec4(uv * 2.0 - 1.0, raw, 1.0);
	return place.w / max(-place.z, 0.0001);
}

void fragment() {
	vec2 pixel = 1.0 / VIEWPORT_SIZE;
	vec2 e = pixel * max(1.0, VIEWPORT_SIZE.y / 720.0 * width);
	float middle = near_at(SCREEN_UV, INV_PROJECTION_MATRIX);
	float left = near_at(SCREEN_UV - vec2(e.x, 0.0), INV_PROJECTION_MATRIX);
	float right = near_at(SCREEN_UV + vec2(e.x, 0.0), INV_PROJECTION_MATRIX);
	float up = near_at(SCREEN_UV - vec2(0.0, e.y), INV_PROJECTION_MATRIX);
	float down = near_at(SCREEN_UV + vec2(0.0, e.y), INV_PROJECTION_MATRIX);
	float most = max(middle, max(max(left, right), max(up, down)));
	float bend = (abs(left + right - 2.0 * middle) + abs(up + down - 2.0 * middle)) / max(most, 0.00001);
	ALBEDO = line_color.rgb;
	ALPHA = line_color.a * smoothstep(0.0014, 0.006, bend) * exp(-1.0 / (most * reach));
}
