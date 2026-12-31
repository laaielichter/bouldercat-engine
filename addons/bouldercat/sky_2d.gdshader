shader_type canvas_item;
render_mode unshaded;
// The sky of BcSky2D: air, sun, moon, stars and clouds, as seen from the side. sky_2d.gd gives the colors, which are linear.

uniform vec3 top = vec3(0.1, 0.26, 0.62);
uniform vec3 side = vec3(0.55, 0.72, 0.9);
uniform vec3 glow = vec3(0.0); // Around a low sun.
uniform vec3 sun_color = vec3(1.0);
uniform vec3 cloud_light = vec3(1.0);
uniform vec3 cloud_shade = vec3(0.4);
uniform float stars = 0.0;
uniform vec2 sun_place = vec2(0.5, 1.0); // Across the screen from 0 to 1, and how high from -1 to 1.
uniform vec2 moon_place = vec2(0.5, -1.0);
uniform float cover = 0.4; // 0 no clouds, 1 closed.
uniform float heavy = 0.0;
uniform float drift = 0.0;
uniform vec2 camera = vec2(0.0); // The sky goes along a little.
uniform float flash = 0.0;
uniform vec2 size = vec2(1152.0, 648.0);
uniform float point = 1.0;
uniform sampler2D shapes : repeat_enable, filter_linear_mipmap;

float thickness(vec2 p, float edge) {
	float sum = textureLod(shapes, p * vec2(0.16, 0.34), 0.0).r * 0.6 + textureLod(shapes, p * vec2(0.55, 0.9) + 0.37, 0.0).r * 0.28 + textureLod(shapes, p * vec2(1.7, 2.3) + 0.11, 0.0).r * 0.12;
	return smoothstep(edge, edge + 0.16, sum);
}

float random(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// Where something at such a height stands, with 0 at the top of the screen.
vec2 on_screen(vec2 place, float wide) {
	return vec2(place.x * wide, 0.86 - place.y * 0.78);
}

void fragment() {
	vec2 pixel = floor(UV * size / point) * point;
	float wide = size.x / size.y;
	vec2 p = pixel / size.y; // The height of the screen is 1.
	float up = 1.0 - p.y;
	vec3 color = mix(side, top, pow(smoothstep(0.1, 1.15, up), 0.8));
	vec2 to_sun = p - on_screen(sun_place, wide);
	float sun_far = length(to_sun);
	color += glow * exp(-abs(to_sun.y) * 4.0) * exp(-abs(to_sun.x) * 1.1) * 0.8;
	color += sun_color * (0.35 * exp(-sun_far * 9.0) + 0.12 * exp(-sun_far * 2.5));
	color = mix(color, max(color * 1.25, sun_color * 1.6 + 0.1), smoothstep(0.047, 0.043, sun_far) * smoothstep(0.0, 0.3, sun_color.r));
	if (stars > 0.0) {
		vec2 far = p * 70.0 + camera * 20.0;
		float number = random(floor(far));
		vec2 place = 0.2 + 0.6 * vec2(fract(number * 91.7), fract(number * 37.3));
		float star = step(0.94, number) * step(distance(fract(far), place), max(0.06 + 0.06 * fract(number * 13.7), 35.0 * point / size.y));
		color += vec3(0.85, 0.92, 1.0) * star * stars * smoothstep(0.1, 0.5, up) * (0.25 + 0.75 * fract(number * 53.1));
		vec2 to_moon = p - on_screen(moon_place, wide);
		float moon_far = length(to_moon);
		float spots = 1.0 - 0.45 * smoothstep(0.45, 0.65, textureLod(shapes, to_moon * 3.0 + 0.3, 0.0).r);
		color += vec3(0.25, 0.32, 0.5) * 0.25 * exp(-moon_far * 8.0) * stars;
		color = mix(color, vec3(0.86, 0.9, 1.0) * spots, smoothstep(0.036, 0.033, moon_far) * stars);
	}
	if (cover > 0.0) {
		vec2 light = on_screen(sun_place.y > -0.05 ? sun_place : moon_place, wide) - p;
		light *= 0.035 / max(length(light), 0.15);
		for (int i = 0; i < 2; i++) { // Far ones low in the sky, and near ones above them.
			float near = float(i);
			float scale = mix(2.6, 1.25, near);
			vec2 q = (p + camera * mix(0.5, 1.0, near)) * scale + vec2(drift * mix(0.35, 0.8, near) + near * 7.3, near * 3.1);
			float edge = mix(0.68, 0.1, cover) + mix(0.0, 0.05, near);
			float thick = thickness(q, edge);
			if (thick > 0.0) {
				float between = thickness(q + light * scale, edge) * 0.6 + thickness(q + light * scale * 2.4, edge) * 0.4;
				vec3 cloud = mix(cloud_light, cloud_shade, clamp(between * mix(0.85, 1.1, heavy), 0.0, 1.0));
				cloud = mix(cloud, side, mix(0.45, 0.0, near)); // Air in between.
				cloud += vec3(0.8, 0.85, 1.0) * flash * (0.3 + thick * 0.7);
				float seen = thick * mix(0.75, 0.92, near) * smoothstep(0.02, mix(0.3, 0.45, near), up + cover * 0.25);
				color = mix(color, cloud, seen);
			}
		}
	}
	color += vec3(0.5, 0.55, 0.7) * flash * 0.3;
	color = mix(pow(color, vec3(1.0 / 2.4)) * 1.055 - 0.055, color * 12.92, vec3(lessThan(color, vec3(0.0031308))));
	COLOR = vec4(color, 1.0);
}
