shader_type spatial;
render_mode cull_disabled;
// Leaves and grass that move in the wind, for models of './bouldercat model'. The alpha of a color says how far that point can
// move, in meters. BcSky sets wind and wet by itself on what is in its `outside`; without it, set wind yourself.

uniform vec3 wind = vec3(2.0, 0.0, 1.0); // Meters per second, in the world.
uniform float wet : hint_range(0.0, 1.0) = 0.0;
uniform float white : hint_range(0.0, 1.0) = 0.0; // Snow on what faces up.
uniform vec3 color : source_color = vec3(1.0); // To make some of them browner: multiplied with the colors of the model.
varying float up_side;

void vertex() {
	vec3 place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float speed = length(wind.xz);
	vec3 along = speed > 0.01 ? vec3(wind.x, 0.0, wind.z) / speed : vec3(0.0);
	float strong = min(speed, 20.0) * 0.25;
	// Gusts go over the land with the wind, and each leaf shivers by itself.
	float gust = sin(dot(place, along) * 0.35 - TIME * (0.8 + speed * 0.25)) * 0.5 + 0.7;
	float shiver = sin(TIME * (3.0 + strong) + dot(place, vec3(7.1, 5.3, 6.7)));
	vec3 moved = (along * (gust + shiver * 0.35) + vec3(0.0, shiver * 0.3, 0.0)) * strong * COLOR.a;
	VERTEX += inverse(mat3(MODEL_MATRIX)) * moved;
	up_side = normalize(MODEL_NORMAL_MATRIX * NORMAL).y;
}

void fragment() {
	vec3 own = mix(pow((COLOR.rgb + vec3(0.055)) / 1.055, vec3(2.4)), COLOR.rgb / 12.92, lessThan(COLOR.rgb, vec3(0.04045)));
	float snow = smoothstep(0.0, 0.3, up_side - (1.0 - white) * 0.9) * min(white * 3.0, 1.0);
	ALBEDO = mix(own * color * mix(1.0, 0.6, wet), vec3(0.82, 0.86, 0.92), snow);
	ROUGHNESS = mix(mix(0.75, 0.35, wet), 0.9, snow);
	SPECULAR = 0.3;
	BACKLIGHT = own * 0.35 * (1.0 - snow); // Light shines through a leaf.
	if (!FRONT_FACING) {
		NORMAL = -NORMAL; // Lit as the outside of the tree, also from behind.
	}
}
