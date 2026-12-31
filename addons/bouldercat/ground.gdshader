shader_type spatial;
// Ground of up to four materials that go over into each other: on flat ground, on steep ground, high up, and in patches.
// './bouldercat texture my_game textures/land --ground grass,rock,snow,dirt' makes its pictures. See docs/open-worlds.md.

uniform sampler2DArray colors : source_color, filter_linear_mipmap_anisotropic, repeat_enable; // And in alpha how high it is.
uniform sampler2DArray normals : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray surfaces : filter_linear_mipmap_anisotropic, repeat_enable; // Shadow in the gaps, rough, metal.
uniform vec4 meters = vec4(2.0); // How wide the picture of each of the four is.

group_uniforms Where;
// From this many degrees on it is steep, and entirely so 12 degrees later. 90: never.
uniform float steep_from : hint_range(0.0, 90.0) = 32.0;
// From this height on, in meters. It goes over in high_over meters.
uniform float high_from = 100000.0;
uniform float high_over = 12.0;
// How much of the flat ground has patches of the fourth, and how wide they are in meters.
uniform float patches : hint_range(0.0, 1.0) = 0.35;
uniform float patch_width = 14.0;
// 0 to 1: BcSky sets it in rain.
uniform float wet : hint_range(0.0, 1.0) = 0.0;

varying vec3 place;
varying vec3 up_side;

void vertex() {
	place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	up_side = MODEL_NORMAL_MATRIX * NORMAL;
}

float spot(vec2 p) {
	p = fract(p * vec2(0.1031, 0.1030));
	p += dot(p, p.yx + 33.33);
	return fract((p.x + p.y) * p.x * 57.0);
}

float cloud(vec2 p) {
	vec2 square = floor(p);
	vec2 part = smoothstep(0.0, 1.0, fract(p));
	return mix(mix(spot(square), spot(square + vec2(1.0, 0.0)), part.x), mix(spot(square + vec2(0.0, 1.0)), spot(square + vec2(1.0)), part.x), part.y);
}

// What was looked up so far, each times how much of it there is.
struct Found {
	vec3 color;
	vec3 normal; // In the world.
	vec3 surface;
	float much;
};

// Adds one picture, seen from one side. across and down are the ways its axes go in the world, and out is where the surface looks.
void add(inout Found found, int layer, vec2 at, vec2 dx, vec2 dy, vec3 across, vec3 down, vec3 out_of, float much) {
	vec3 uv = vec3(at, float(layer));
	vec3 bump = textureGrad(normals, uv, dx, dy).xyz * 2.0 - 1.0;
	found.color += textureGrad(colors, uv, dx, dy).rgb * much;
	found.normal += (out_of * bump.z + across * bump.x - down * bump.y) * much;
	found.surface += textureGrad(surfaces, uv, dx, dy).rgb * much;
	found.much += much;
}

void fragment() {
	vec3 up = normalize(up_side);
	// Patches with ragged edges.
	float large = cloud(place.xz / patch_width);
	float ragged = cloud(place.xz / patch_width * 4.7 + 31.0) * 0.6 + cloud(place.xz / patch_width * 13.0 + 7.0) * 0.4;
	float slope = degrees(acos(clamp(up.y, -1.0, 1.0)));

	vec4 much;
	much.y = steep_from < 90.0 ? smoothstep(steep_from, steep_from + 12.0, slope + (ragged - 0.5) * 9.0) : 0.0;
	much.z = (1.0 - much.y) * smoothstep(high_from, high_from + high_over, place.y + (ragged - 0.5) * high_over * 1.4 + (large - 0.5) * high_over);
	much.w = (1.0 - much.y - much.z) * smoothstep(0.0, 0.16, large * 0.7 + ragged * 0.3 - (1.0 - patches) * 0.8 - 0.06) * step(0.001, patches);
	much.x = max(1.0 - much.y - much.z - much.w, 0.0);

	// What stands out of the ground goes over the edge first: stones into the grass, not both at half.
	vec2 at[4];
	vec4 high = vec4(-1.0);
	for (int i = 0; i < 4; i++) {
		at[i] = place.xz / meters[i];
		if (much[i] > 0.004) {
			vec2 side = i == 1 ? (abs(up.x) > abs(up.z) ? vec2(place.z, -place.y) : vec2(place.x, -place.y)) / meters[i] : at[i];
			high[i] = textureLod(colors, vec3(side, float(i)), 1.0).a * 0.45 + much[i];
		}
	}
	float top = max(max(high.x, high.y), max(high.z, high.w)) - 0.18;
	much = max(high - top, vec4(0.0));
	much /= much.x + much.y + much.z + much.w;

	Found found = Found(vec3(0.0), vec3(0.0), vec3(0.0), 0.0);
	vec3 dx = dFdx(place);
	vec3 dy = dFdy(place);
	for (int i = 0; i < 4; i++) {
		if (much[i] < 0.004) {
			continue;
		}
		float size = 1.0 / meters[i];
		if (i == 1) {
			// From two sides, so that a cliff isn't smeared out. And in two sizes, against a pattern.
			float along_x = smoothstep(0.35, 0.65, abs(up.x) / max(abs(up.x) + abs(up.z), 0.001));
			float larger = smoothstep(0.3, 0.7, cloud(vec2(place.x + place.z, place.y * 1.7) * size * 0.31));
			for (int k = 0; k < 2; k++) {
				float share = much[i] * (k == 0 ? 1.0 - larger : larger);
				float scale = k == 0 ? size : size * 0.37;
				if (share * along_x > 0.004) {
					add(found, i, vec2(place.z, -place.y) * scale, vec2(dx.z, -dx.y) * scale, vec2(dy.z, -dy.y) * scale, vec3(0.0, 0.0, 1.0), vec3(0.0, -1.0, 0.0), up, share * along_x);
				}
				if (share * (1.0 - along_x) > 0.004) {
					add(found, i, vec2(place.x, -place.y) * scale, vec2(dx.x, -dx.y) * scale, vec2(dy.x, -dy.y) * scale, vec3(1.0, 0.0, 0.0), vec3(0.0, -1.0, 0.0), up, share * (1.0 - along_x));
				}
			}
			continue;
		}
		// Twice, and which one shows changes from place to place. So no pattern can be seen from a hill.
		float which = smoothstep(0.35, 0.65, cloud(place.xz * size * 0.43 + float(i) * 17.0));
		if (which < 0.99) {
			add(found, i, at[i], dx.xz * size, dy.xz * size, vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), up, much[i] * (1.0 - which));
		}
		if (which > 0.01) { // A quarter turn, somewhere else.
			add(found, i, vec2(at[i].y, -at[i].x) + vec2(0.37, 0.71), vec2(dx.z, -dx.x) * size, vec2(dy.z, -dy.x) * size, vec3(0.0, 0.0, 1.0), vec3(-1.0, 0.0, 0.0), up, much[i] * which);
		}
	}
	vec3 surface = found.surface / found.much;
	// Large light and dark parts, which every real field has.
	float shade = mix(0.86, 1.12, cloud(place.xz / 61.0) * 0.6 + large * 0.4);
	ALBEDO = found.color / found.much * shade * (1.0 - 0.35 * wet);
	ROUGHNESS = mix(surface.g, min(surface.g, 0.5), wet);
	METALLIC = surface.b;
	AO = surface.r;
	AO_LIGHT_AFFECT = 0.3;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(found.normal), 0.0)).xyz);
}
