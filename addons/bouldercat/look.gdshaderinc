// The styles of BcLook. look.gd makes a shader of it for each one, with a line such as "#define FILM".

uniform sampler2D screen : hint_screen_texture, repeat_disable, filter_linear;
uniform float strength = 1.0;
uniform float size = 1.0; // Of dots, strokes and blocks.
uniform vec3 palette[32]; // As on the screen, so sRGB.
uniform int colors = 0;
uniform float lines = 0.0; // Dark lines where colors differ, for games without depth.
uniform vec3 line_color = vec3(0.0);

uniform bool linear = false; // With hdr_2d the screen isn't sRGB.

vec3 seen(vec2 uv) {
	vec3 c = texture(screen, uv).rgb;
	return linear ? mix(c * 12.92, 1.055 * pow(max(c, 0.0), vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c)) : c;
}

// Pixels of a picture of 720 lines. So a look is the same on every screen.
float unit(vec2 pixel) {
	return 1.0 / pixel.y / 720.0;
}

float light_of(vec3 c) {
	return dot(c, vec3(0.299, 0.587, 0.114));
}

float random(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

// The same, but without steps between the places.
float rough(vec2 p) {
	vec2 i = floor(p);
	vec2 f = smoothstep(0.0, 1.0, p - i);
	return mix(mix(random(i), random(i + vec2(1.0, 0.0)), f.x), mix(random(i + vec2(0.0, 1.0)), random(i + vec2(1.0, 1.0)), f.x), f.y);
}

vec2 turned(vec2 p, float angle) {
	float s = sin(angle);
	float c = cos(angle);
	return vec2(p.x * c - p.y * s, p.x * s + p.y * c);
}

// From 0 to 1 in 4 x 4 steps that lie as evenly as possible.
float bayer(vec2 cell) {
	ivec2 p = ivec2(mod(cell, 4.0));
	int v = ((p.x ^ p.y) & 1) << 3 | (p.y & 1) << 2 | ((p.x ^ p.y) & 2) | (p.y & 2) >> 1;
	return (float(v) + 0.5) / 16.0;
}

vec3 nearest(vec3 c) {
	vec3 best = c;
	float least = 1e9;
	for (int i = 0; i < colors; i++) {
		vec3 d = (palette[i] - c) * vec3(0.8, 1.1, 0.6);
		float far = dot(d, d);
		if (far < least) {
			least = far;
			best = palette[i];
		}
	}
	return best;
}

vec3 saturated(vec3 c, float much) {
	return max(mix(vec3(light_of(c)), c, much), 0.0);
}

float vignette(vec2 uv) {
	vec2 d = uv - 0.5;
	return 1.0 - dot(d, d);
}

// How much the colors around differ from each other.
float edge(vec2 uv, vec2 pixel) {
	vec2 e = pixel * unit(pixel) * 1.1;
	vec3 a = seen(uv + vec2(-e.x, -e.y));
	vec3 b = seen(uv + vec2(e.x, e.y));
	vec3 c = seen(uv + vec2(e.x, -e.y));
	vec3 d = seen(uv + vec2(-e.x, e.y));
	return length(a - b) + length(c - d);
}

vec3 with_lines(vec3 c, vec2 uv, vec2 pixel) {
	return lines > 0.0 ? mix(c, line_color, min(lines, 1.0) * smoothstep(0.35, 0.6, edge(uv, pixel))) : c;
}

vec3 look(vec2 uv, vec2 pixel) {
	vec2 at = uv / pixel / unit(pixel); // In those 720 lines.
	vec3 c = seen(uv);
#ifdef FILM
	vec2 d = uv - 0.5;
	vec2 off = d * dot(d, d) * 0.012;
	c = vec3(seen(uv - off).r, c.g, seen(uv + off).b);
	float l = light_of(c);
	c = mix(c, smoothstep(0.0, 1.0, c), 0.45);
	c *= mix(vec3(0.86, 1.0, 1.1), vec3(1.07, 1.0, 0.9), smoothstep(0.1, 0.7, l)); // Cool shadows, warm light.
	c = c * 0.97 + vec3(0.012, 0.016, 0.024);
	c *= mix(1.0, vignette(uv), 0.8);
	c += (random(floor(at / size) + fract(TIME * 7.0) * 311.0) - 0.5) * 0.055 * (1.0 - 0.6 * l);
#endif
#ifdef NOIR
	float l = smoothstep(0.04, 0.86, dot(c, vec3(0.45, 0.45, 0.1)));
	c = vec3(mix(l, smoothstep(0.0, 1.0, l), 0.8)) * vec3(1.0, 0.985, 0.95);
	c *= mix(1.0, vignette(uv), 1.5);
	c += (random(floor(at / size) + fract(TIME * 7.0) * 311.0) - 0.5) * 0.09;
#endif
#ifdef TOON
	c = saturated(c, 1.3);
	float most = max(max(c.r, c.g), max(c.b, 0.001));
	float steps = most * 4.0;
	float band = (floor(steps) + smoothstep(0.42, 0.58, fract(steps)) + 0.25) / 4.0;
	c = min(c / most * band, 1.0);
#endif
#ifdef COMIC
	c = saturated(c, 1.45);
	vec3 paper = vec3(0.98, 0.95, 0.88);
	vec3 ink = vec3(0.0);
	for (int i = 0; i < 3; i++) { // Cyan, magenta and yellow dots, each in its own direction.
		vec2 cell = turned(at, vec3(0.26, 1.31, 0.0)[i]) / (5.0 * size);
		vec2 middle = floor(cell) + 0.5;
		float much = 1.0 - smoothstep(0.0, 0.95, c[i]);
		float wide = sqrt(much) * 0.74;
		float soft = 0.12 / size;
		ink[i] = 1.0 - smoothstep(wide - soft, wide + soft, length(cell - middle));
		ink[i] = mix(ink[i], much, 0.35);
	}
	c = paper * (1.0 - ink * vec3(0.96, 0.9, 0.95));
#endif
#ifdef INK
	float l = smoothstep(0.02, 0.8, light_of(c));
	vec3 paper = vec3(0.955, 0.93, 0.87) * (0.97 + 0.03 * rough(at * 0.7));
	vec2 shaky = vec2(rough(at * 0.05), rough(at * 0.05 + 40.0)) * 3.0;
	float dark = 0.0;
	vec4 from = vec4(0.72, 0.5, 0.3, 0.14); // Each darker shade gets a next direction of lines.
	vec4 way = vec4(0.785, -0.785, 0.2, 1.4);
	for (int i = 0; i < 4; i++) {
		float much = clamp((from[i] - l) / 0.22, 0.0, 1.0);
		float line = abs(fract(turned(at + shaky, way[i]).x / (4.5 * size)) - 0.5) * 2.0;
		dark = max(dark, much * smoothstep(1.0 - much * 0.55 - 0.25, 1.0 - much * 0.55 + 0.15, line));
	}
	c = mix(paper * mix(vec3(1.0), saturated(c / max(l, 0.35), 0.8), 0.22), vec3(0.09, 0.1, 0.16), dark);
#endif
#ifdef PAINT
	// After Kuwahara: of the four squares around a place the calmest one gives the color. Strokes stay inside of edges.
	vec2 e = pixel * unit(pixel) * 2.3 * size;
	e *= 0.7 + 0.6 * rough(at * 0.03);
	float least = 1e9;
	vec3 best = c;
	for (int k = 0; k < 4; k++) {
		vec2 way = vec2((k & 1) == 0 ? -1.0 : 1.0, k < 2 ? -1.0 : 1.0);
		vec3 sum = vec3(0.0);
		vec3 square = vec3(0.0);
		for (int y = 0; y < 4; y++) {
			for (int x = 0; x < 4; x++) {
				vec3 s = seen(uv + vec2(float(x), float(y)) * way * e);
				sum += s;
				square += s * s;
			}
		}
		sum /= 16.0;
		vec3 spread = abs(square / 16.0 - sum * sum);
		float much = spread.r + spread.g + spread.b;
		if (much < least) {
			least = much;
			best = sum;
		}
	}
	float cloth = rough(at * vec2(0.9, 0.25)) + rough(at * vec2(0.25, 0.9));
	c = saturated(best, 1.3) * (0.93 + 0.07 * cloth) + vec3(0.012, 0.008, 0.0);
#endif
#ifdef PIXEL
	vec2 block = pixel * unit(pixel) * 4.0 * size;
	vec2 cell = floor(uv / block);
	vec2 middle = (cell + 0.5) * block;
	vec2 q = block * 0.25;
	c = (seen(middle + q) + seen(middle - q) + seen(middle + vec2(q.x, -q.y)) + seen(middle + vec2(-q.x, q.y))) * 0.25;
	c = saturated(c, 1.15);
	float dots = bayer(cell) - 0.5;
	if (colors > 0) {
		c = nearest(c + dots * 0.12);
	} else { // Steps in how bright it is, and finer ones in the color. The other way around grey becomes colorful.
		float l = max(light_of(c), 0.001);
		vec3 tint = floor(c / l * 9.0 + 0.5) / 9.0;
		c = tint * floor(l * 10.0 + 0.5 + dots * 0.55) / 10.0;
	}
#endif
#ifdef CRT
	vec2 d = uv - 0.5;
	vec2 bent = uv + d * dot(d.yx, d.yx) * 0.08 + d * 0.004;
	vec2 e = vec2(pixel.x * unit(pixel) * 1.2, 0.0);
	c = vec3(seen(bent - e).r, seen(bent).g, seen(bent + e).b);
	c += (seen(bent + e * 4.0) + seen(bent - e * 4.0)) * 0.09; // Bright things glow sideways.
	float row = bent.y * 720.0 / (3.0 * size);
	c *= 0.72 + 0.42 * pow(sin(row * PI), 2.0);
	vec3 mask = vec3(0.86);
	mask[int(mod(at.x / size, 3.0))] = 1.14;
	c *= mask * 1.12;
	vec2 out_ = abs(bent - 0.5) - 0.5;
	c *= (1.0 - smoothstep(-0.004, 0.001, max(out_.x, out_.y))) * mix(1.0, vignette(uv), 0.9);
#endif
#ifndef PIXEL
	if (colors > 0) {
		c = nearest(c);
	}
#endif
	return with_lines(c, uv, pixel);
}

void fragment() {
	vec3 c = mix(seen(SCREEN_UV), look(SCREEN_UV, SCREEN_PIXEL_SIZE), strength);
	COLOR = vec4(linear ? mix(c / 12.92, pow((max(c, 0.0) + 0.055) / 1.055, vec3(2.4)), step(0.04045, c)) : c, 1.0);
}
