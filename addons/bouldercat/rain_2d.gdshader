shader_type canvas_item;
render_mode unshaded;
// Rain, snow and fog of BcSky2D, over the whole screen at once. Places are those of the game, so nothing slides along with the camera.
// It falls in columns that lie aslant in the wind, and "hits" tells for each how far down it can come.

uniform bool front = true;
uniform vec2 origin; // The corner of the screen, in the game.
uniform vec2 extent = vec2(1152.0, 648.0);
uniform float rain = 0.0;
uniform float snow = 0.0;
uniform float fog = 0.0;
uniform float white = 0.0;
uniform float time = 0.0;
uniform vec2 blown = vec2(0.0);
uniform float slope = 0.0;
uniform float anchor = 0.0;
uniform float step_size = 8.0;
uniform float larger = 1.0;
uniform float point = 1.0;
uniform bool roofs = true;
uniform bool from_above = false;
uniform vec4 dry[16];
uniform int dry_count = 0;
uniform sampler2D hits : filter_nearest, repeat_disable;
uniform sampler2D shapes : repeat_enable, filter_linear_mipmap;

varying vec2 on_screen; // From 0 to 1.

void vertex() {
	on_screen = VERTEX;
}

float random(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

// p in points that are as large as they look on a screen of normal size.
float drops(vec2 p, float wide, float number, float speed) {
	float column = floor(p.x / wide);
	float shift = random(vec2(mod(column, 4096.0), number));
	float apart = 130.0;
	float y = p.y + shift * 977.0 - time * speed * (0.9 + 0.2 * fract(shift * 57.0));
	float drop = floor(y / apart);
	float chance = random(vec2(mod(column, 4096.0) + number * 17.0, mod(drop, 4096.0)));
	float along = fract(y / apart) * apart;
	float is_there = step(chance, rain * 0.85);
	float length_of = 16.0 + 20.0 * fract(chance * 57.0);
	float across = abs(fract(p.x / wide) - 0.2 - 0.6 * fract(chance * 31.0)) * wide;
	return is_there * step(along, length_of) * (along / length_of) * smoothstep(1.1, 0.5, across);
}

float flakes(vec2 p, float cell_size, float number, float speed) {
	p.y -= time * speed;
	p.x -= blown.x * speed / 60.0;
	vec2 cell = floor(p / cell_size);
	float chance = random(mod(cell, 4096.0) + number * 31.0);
	vec2 place = 0.25 + 0.5 * vec2(fract(chance * 91.7), fract(chance * 37.3));
	place.x += 0.2 * sin(time * (0.8 + chance) + chance * 40.0);
	float radius = 1.0 + 1.4 * fract(chance * 71.0);
	return step(chance, snow * 0.8) * smoothstep(radius + 0.5, radius - 0.5, distance(fract(p / cell_size), place) * cell_size);
}

void fragment() {
	vec2 place = origin + on_screen * extent;
	float unit = max(point, larger);
	if (point > 1.0) {
		place = (floor(place / unit) + 0.5) * unit;
	}
	bool open = true;
	for (int i = 0; i < dry_count; i++) {
		open = open && !(place.x > dry[i].x && place.y > dry[i].y && place.x < dry[i].z && place.y < dry[i].w);
	}
	float u = place.x - (place.y - anchor) * slope;
	vec2 hit = vec2(1e9, 0.0);
	if (roofs) {
		hit = texelFetch(hits, ivec2(int(mod(floor(u / step_size), 512.0)), 0), 0).rg;
	}
	float above = (hit.x - place.y) / larger; // How far it is to the ground, or to the roof.
	vec2 p = vec2(u, place.y) / larger;
	vec4 color = vec4(0.0);

	if (open && above > 0.0) {
		float falling = 0.0;
		float lying = 0.0;
		if (from_above) {
			if (rain > 0.0 && front) {
				// Drops that come from the eye down to the ground, and what splashes up there.
				vec2 cell = floor(p / 26.0);
				float number = random(mod(cell, 4096.0));
				float turn = time * (1.6 + number) + number * 9.0;
				float moment = fract(turn);
				float chance = random(mod(cell + floor(turn) * 7.0, 4096.0) + 0.5);
				vec2 middle = (0.25 + 0.5 * vec2(fract(chance * 91.7), fract(chance * 37.3))) * 26.0;
				vec2 from = fract(p / 26.0) * 26.0 - middle;
				float ring = 1.0 - smoothstep(0.4, 1.2, abs(length(from * vec2(1.0, 1.4)) - moment * 7.0));
				lying = step(chance, rain * 0.8) * ring * (1.0 - moment) * 0.8;
			}
			falling = rain > 0.0 ? drops(p + vec2(p.y * 0.12, 0.0), front ? 11.0 : 7.0, front ? 1.0 : 2.0, front ? 900.0 : 700.0) * 0.6 : 0.0;
		} else if (rain > 0.0) {
			falling = front ? drops(p, 13.0, 1.0, 1300.0) + 0.6 * drops(p + 5.0, 9.0, 2.0, 1050.0) : 0.45 * (drops(p, 6.0, 3.0, 850.0) + drops(p + 3.0, 5.0, 4.0, 700.0));
			if (front && above < 7.0 && hit.y > 0.5) { // Splashes.
				float column = floor(p.x / 9.0);
				float number = random(vec2(mod(column, 4096.0), 7.0));
				float turn = time * (3.0 + 2.0 * number) + number * 13.0;
				float moment = fract(turn);
				float chance = random(vec2(mod(column, 4096.0), floor(turn)));
				float from = abs(fract(p.x / 9.0) * 9.0 - 4.5);
				lying = step(chance, rain) * (1.0 - moment) * smoothstep(1.3, 0.5, distance(vec2(from, above), vec2(moment * 4.0, 1.0 + sin(moment * 3.14) * 4.5)));
			}
		}
		color = vec4(0.78, 0.86, 0.96, clamp(falling * 0.5 + lying * 0.75, 0.0, 1.0));
		if (snow > 0.0) {
			vec2 q = place / larger;
			float flake = front ? max(flakes(q, 34.0, 1.0, 62.0), flakes(q + 11.0, 46.0, 2.0, 85.0)) : 0.75 * max(flakes(q, 22.0, 3.0, 40.0), flakes(q + 7.0, 27.0, 4.0, 50.0));
			color = mix(color, vec4(1.0), flake * 0.95);
		}
	} else if (open && front && hit.y > 0.5 && white > 0.0) { // Snow that lies on it.
		float high = white * 8.0 * (0.65 + 0.35 * sin(p.x * 0.09) * sin(p.x * 0.031 + 2.0) + 0.2 * random(vec2(floor(p.x / 3.0), 3.0)));
		color = vec4(vec3(0.95, 0.97, 1.0) * mix(1.0, 0.86, clamp(-above / max(high, 0.01), 0.0, 1.0)), step(-above, high));
	}
	if (fog > 0.0) {
		vec2 q = place / larger * vec2(0.0011, 0.0024);
		float thick = textureLod(shapes, q + vec2(-blown.x * 0.0004, time * 0.002), 0.0).r * 0.6 + textureLod(shapes, q * 2.3 + vec2(-blown.x * 0.0009, 0.4), 0.0).r * 0.4;
		float much = fog * (front ? 0.45 : 0.3) * mix(0.55, 1.0, smoothstep(0.2, 0.8, thick));
		color = vec4(mix(color.rgb, vec3(0.78, 0.82, 0.86), much / max(much + color.a * (1.0 - much), 0.001)), much + color.a * (1.0 - much));
	}
	COLOR = color;
}
