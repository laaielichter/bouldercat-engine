shader_type sky;
render_mode use_debanding;
// The sky of BcSky: air, sun, moon, stars and clouds. sky.gd works out the colors, because the light and the fog need them too.

uniform vec3 top = vec3(0.1, 0.26, 0.62); // All colors are linear, and may be brighter than 1.
uniform vec3 side = vec3(0.55, 0.72, 0.9);
uniform vec3 glow = vec3(0.0); // Around the sun, near the horizon.
uniform vec3 below = vec3(0.1);
uniform vec3 sun_color = vec3(1.0);
uniform vec3 sun_way = vec3(0.0, 1.0, 0.0); // To the sun.
uniform vec3 moon_way = vec3(0.0, -1.0, 0.0);
uniform vec3 cloud_light = vec3(1.0);
uniform vec3 cloud_shade = vec3(0.4);
uniform float stars = 0.0;
uniform float turn = 0.0; // Of the stars, in radians.
uniform float cover = 0.4; // 0 no clouds, 1 closed.
uniform float heavy = 0.0; // Dark clouds with rain in them.
uniform vec2 drift = vec2(0.0); // How far the clouds have moved.
uniform float flash = 0.0;
uniform sampler2D shapes : repeat_enable, filter_linear_mipmap, hint_default_black;

float thickness(vec2 p) {
	float large = textureLod(shapes, p * 0.11, 0.0).r;
	float middle = textureLod(shapes, p * 0.37 + drift * 0.05 + vec2(0.37, 0.11), 0.0).r;
	float small = textureLod(shapes, p * 1.31 - drift * 0.08, 0.0).r;
	float sum = large * 0.62 + middle * 0.27 + small * 0.11;
	float edge = mix(0.76, 0.2, cover);
	return smoothstep(edge, edge + mix(0.22, 0.4, cover), sum);
}

vec2 turned(vec2 p, float angle) {
	return vec2(p.x * cos(angle) - p.y * sin(angle), p.x * sin(angle) + p.y * cos(angle));
}

float star(vec3 way) {
	way.xy = turned(way.xy, turn);
	// Three grids on the sides of a cube, one star in some of the squares.
	vec3 far = abs(way);
	vec2 p = far.x > far.y && far.x > far.z ? way.yz / far.x : far.y > far.z ? way.xz / far.y : way.xy / far.z;
	p = p * 90.0 + (far.x > far.y && far.x > far.z ? 17.0 : far.y > far.z ? 311.0 : 733.0);
	vec2 square = floor(p);
	float number = fract(sin(dot(square, vec2(127.1, 311.7))) * 43758.5453);
	vec2 place = 0.2 + 0.6 * vec2(fract(number * 91.7), fract(number * 37.3));
	float size = 0.05 + 0.09 * fract(number * 13.7);
	return step(0.93, number) * smoothstep(size, 0.0, distance(fract(p), place)) * (0.3 + 2.0 * pow(fract(number * 53.1), 4.0));
}

void sky() {
	vec3 way = EYEDIR;
	float up = max(way.y, 0.0);
	float to_sun = dot(way, sun_way);
	vec3 color = mix(side, top, pow(smoothstep(0.0, 1.0, up * 1.25), 0.55));
	// The low sun colors the air on its own side.
	float same_side = pow(clamp(dot(normalize(way.xz + vec2(0.0001)), normalize(sun_way.xz + vec2(0.0001))) * 0.5 + 0.5, 0.0, 1.0), 3.0);
	color += glow * exp(-up * 6.0) * same_side;
	color += sun_color * (0.10 * pow(max(to_sun, 0.0), 12.0) + 0.35 * pow(max(to_sun, 0.0), 180.0)) * (1.0 - 0.9 * cover * cover);

	if (!AT_CUBEMAP_PASS && way.y > -0.02) {
		vec3 behind = vec3(0.0);
		if (stars > 0.0) {
			behind += vec3(0.85, 0.92, 1.0) * star(way) * stars * smoothstep(0.0, 0.2, up);
			float moon = smoothstep(0.99965, 0.9998, dot(way, moon_way));
			// Darker spots, so that it is no lamp.
			vec2 spot = (way.xy - moon_way.xy) * 30.0;
			behind += vec3(0.9, 0.93, 1.0) * moon * (1.1 - 0.7 * textureLod(shapes, spot, 1.0).r) * stars * 1.6;
			color += vec3(0.25, 0.32, 0.5) * 0.12 * pow(max(dot(way, moon_way), 0.0), 60.0) * stars;
		}
		behind += sun_color * smoothstep(0.99985, 0.99995, to_sun) * 30.0;
		color += behind;
	}

	if (cover > 0.0 && way.y > 0.0) {
		vec2 p = way.xz / (way.y + 0.12) + drift;
		float thick = thickness(p);
		if (thick > 0.0) {
			// A step towards the sun: is there more cloud in between?
			vec2 to_light = normalize(sun_way.xz + vec2(0.0001)) * 0.12;
			float between = AT_CUBEMAP_PASS ? thick : mix(thickness(p + to_light), thickness(p + to_light * 2.5), 0.4);
			float lit = exp(-between * mix(1.6, 3.2, heavy)) * mix(1.0, 0.55, thick * heavy);
			vec3 cloud = mix(cloud_shade, cloud_light, lit);
			cloud += sun_color * pow(max(to_sun, 0.0), 24.0) * (1.0 - thick) * 0.6; // Bright edges in front of the sun.
			cloud += vec3(0.8, 0.85, 1.0) * flash * (0.4 + thick);
			float seen = min(1.0, thick * 1.6) * smoothstep(0.0, mix(0.16, 0.05, cover), way.y);
			color = mix(color, cloud, seen);
		}
	}
	color = mix(color, below, smoothstep(0.0, -0.12, way.y));
	color += vec3(0.5, 0.55, 0.7) * flash * 0.25;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	color = mix(pow(color, vec3(1.0 / 2.4)) * 1.055 - 0.055, color * 12.92, lessThan(color, vec3(0.0031308))); // Here a sky is given in sRGB.
#endif
	COLOR = color;
}
