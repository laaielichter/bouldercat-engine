shader_type canvas_item;
// Slow waves of color behind the menu.

uniform vec3 low : source_color = vec3(0.07, 0.08, 0.13);
uniform vec3 high : source_color = vec3(0.2, 0.16, 0.38);

void fragment() {
	vec2 at = UV * vec2(3.0, 2.0);
	float wave = sin(at.x + TIME * 0.12) + sin(at.y * 1.7 - TIME * 0.09) + sin((at.x + at.y) * 1.3 + TIME * 0.07);
	COLOR = vec4(mix(low, high, smoothstep(-2.0, 2.6, wave)), 1.0);
}
