#[compute]

#version 460

#VERSION_DEFINES

// Ray tracing for ambient light and reflections, see bc_rays.h.

#ifdef STEP_TRACE
#extension GL_EXT_ray_query : require
#extension GL_EXT_buffer_reference : require
#extension GL_EXT_buffer_reference_uvec2 : require
#endif

#ifdef STEP_TILE
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D source;
layout(rgba8, set = 0, binding = 1) uniform restrict writeonly image2DArray tiles;

layout(push_constant, std430) uniform Params {
	int tile;
	int size;
	int pad0;
	int pad1;
}
params;

void main() {
	vec2 uv = (vec2(gl_GlobalInvocationID.xy) + 0.5) / float(params.size);
	vec2 measure = vec2(textureSize(source, 0));
	vec4 color = textureLod(source, uv, max(0.0, log2(max(measure.x, measure.y) / float(params.size))));
	// Kept as a square root: eight bits are too few for dark colors otherwise.
	imageStore(tiles, ivec3(gl_GlobalInvocationID.xy, params.tile), vec4(sqrt(clamp(color.rgb, vec3(0.0), vec3(1.0))), color.a));
}

#else

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#define MAX_LAMPS 16
#define MAX_ROUGHNESS 0.7 // The scene shader fades reflections out here too.

struct Lamp {
	vec4 place; // From the camera. w: range.
	vec4 color; // w: attenuation.
	vec4 direction; // w: cosine of the angle of a spot, or -2.
	vec4 more; // x: 1 / spot attenuation.
};

layout(set = 0, binding = 0, std140) uniform Frame {
	mat4 to_view; // From the screen.
	mat4 to_world; // From the view. The world has the camera at its origin everywhere in this file.
	mat4 to_screen; // From the world.
	mat4 to_last_screen; // From the world of this frame.
	mat4 to_last_view;
	mat4 to_sky;
	vec4 sun_direction; // Towards the sun. w: tangent of half its size.
	vec4 sun_color; // w: 1 if it has shadows.
	vec4 ambient; // Color, and how much the picture of the sky counts.
	ivec2 size;
	uint number;
	uint lamps;
	float reach; // Of a ray for light or a reflection.
	float ao_radius;
	float sky_border;
	float sky_lod;
	uint has_last_frame;
	uint has_motion;
	float pixel; // Its size at one meter.
	uint pad1;
	Lamp lamp[MAX_LAMPS];
}
frame;

layout(set = 0, binding = 1) uniform sampler2D depth_buffer;
layout(set = 0, binding = 2) uniform sampler2D normal_buffer;

layout(push_constant, std430) uniform Params {
	int kind;
	int stride;
	float strength;
	float power;
}
params;

#define KIND_AO 0 // rgb is empty, a: how much is covered nearby.
#define KIND_LIGHT 1 // rgb: light that arrives, a: how much of the sky is covered.
#define KIND_REFLECTION 2 // rgb: light times a, a: does the reflection show something?

vec3 view_place(ivec2 p_pixel, float p_depth) {
	vec2 uv = (vec2(p_pixel) + 0.5) / vec2(frame.size);
	vec4 place = frame.to_view * vec4(uv * 2.0 - 1.0, p_depth, 1.0);
	return place.xyz / place.w;
}

float roughness_of(float p_stored) {
	return (p_stored > 0.5 ? 1.0 - p_stored : p_stored) / (127.0 / 255.0);
}

float brightness(vec3 p_color) {
	return dot(p_color, vec3(0.2126, 0.7152, 0.0722));
}

#ifdef STEP_TRACE

#include "../oct_inc.glsl"

layout(set = 1, binding = 0) uniform accelerationStructureEXT world;

struct Thing {
	vec4 color; // a: roughness
	vec4 glow; // a: metallic
	vec4 uv; // Scale and offset.
	uvec2 vertices;
	uvec2 indices;
	uvec2 attributes;
	uint flags;
	int tile; // -1: no picture.
	uint vertex_stride; // In bytes, as is everything below.
	uint attribute_stride;
	uint uv_offset;
	uint normals; // Where they start.
	uint normal_stride;
	float hole; // Alpha below this is a hole.
	uint pad0;
	uint pad1;
};

#define THING_INDEX_16 1u
#define THING_INDEX_32 2u
#define THING_PACKED 4u // Positions of 16 bits; the normal then comes from the triangle.
#define THING_UV 8u
#define THING_NORMAL 16u
#define THING_CUT_OUT 64u
#define THING_BENDS 32u // The vertices move, so nothing but the hit itself is known.

layout(set = 1, binding = 1, std430) restrict readonly buffer Things {
	Thing things[];
};
layout(set = 1, binding = 2) uniform sampler2DArray tiles;
layout(set = 1, binding = 3) uniform sampler2D last_frame;
#ifdef SKY_ARRAY
layout(set = 1, binding = 4) uniform sampler2DArray sky;
#else
layout(set = 1, binding = 4) uniform sampler2D sky;
#endif
layout(rgba16f, set = 1, binding = 5) uniform restrict writeonly image2D traced;
layout(r16f, set = 1, binding = 6) uniform restrict writeonly image2D distance_out; // Only of reflections, for DLSS.

layout(buffer_reference, std430, buffer_reference_align = 4) readonly buffer Words {
	uint word;
};

uint read_word(uvec2 p_buffer, uint p_offset) {
	uint carry;
	uint low = uaddCarry(p_buffer.x, p_offset, carry);
	return Words(uvec2(low, p_buffer.y + carry)).word;
}

uint seed;

float random() {
	seed = seed * 747796405u + 2891336453u;
	uint word = ((seed >> ((seed >> 28u) + 4u)) ^ seed) * 277803737u;
	return float((word >> 22u) ^ word) * (1.0 / 4294967296.0);
}

void frame_around(vec3 n, out vec3 t, out vec3 b) {
	float s = n.z >= 0.0 ? 1.0 : -1.0;
	float a = -1.0 / (s + n.z);
	float c = n.x * n.y * a;
	t = vec3(1.0 + s * n.x * n.x * a, s * c, -s * n.x);
	b = vec3(c, s + n.y * n.y * a, -n.y);
}

uvec3 corners_of(Thing thing, uint p_triangle) {
	uint first = p_triangle * 3u;
	uvec3 corners = uvec3(first, first + 1u, first + 2u);
	if ((thing.flags & THING_INDEX_32) != 0u) {
		for (int i = 0; i < 3; i++) {
			corners[i] = read_word(thing.indices, corners[i] * 4u);
		}
	} else if ((thing.flags & THING_INDEX_16) != 0u) {
		for (int i = 0; i < 3; i++) {
			uint at = corners[i] * 2u;
			corners[i] = (read_word(thing.indices, at & ~3u) >> ((at & 2u) * 8u)) & 0xFFFFu;
		}
	}
	return corners;
}

vec4 picture_at(Thing thing, uvec3 p_corners, vec3 p_shares) {
	vec2 uv = vec2(0.0);
	for (int i = 0; i < 3; i++) {
		uint at = thing.uv_offset + p_corners[i] * thing.attribute_stride;
		if ((thing.flags & THING_PACKED) != 0u) {
			uv += unpackUnorm2x16(read_word(thing.attributes, at)) * p_shares[i];
		} else {
			uv += uintBitsToFloat(uvec2(read_word(thing.attributes, at), read_word(thing.attributes, at + 4u))) * p_shares[i];
		}
	}
	return textureLod(tiles, vec3(uv * thing.uv.xy + thing.uv.zw, float(thing.tile)), 0.0);
}

// Follows a ray to the end. It stops by itself at everything but pictures with holes; there the picture decides.
#define FOLLOW(ray) \
	while (rayQueryProceedEXT(ray)) { \
		if (rayQueryGetIntersectionTypeEXT(ray, false) == gl_RayQueryCandidateIntersectionTriangleEXT) { \
			Thing cut = things[rayQueryGetIntersectionInstanceCustomIndexEXT(ray, false)]; \
			vec2 at = rayQueryGetIntersectionBarycentricsEXT(ray, false); \
			if (picture_at(cut, corners_of(cut, uint(rayQueryGetIntersectionPrimitiveIndexEXT(ray, false))), vec3(1.0 - at.x - at.y, at)).a >= cut.hole) { \
				rayQueryConfirmIntersectionEXT(ray); \
			} \
		} \
	}

// Is the way free?
bool is_free(vec3 p_from, vec3 p_direction, float p_length) {
	rayQueryEXT ray;
	rayQueryInitializeEXT(ray, world, gl_RayFlagsTerminateOnFirstHitEXT, 0xFF, p_from, 0.0, p_direction, p_length);
	FOLLOW(ray)
	return rayQueryGetIntersectionTypeEXT(ray, true) == gl_RayQueryCommittedIntersectionNoneEXT;
}

vec3 sky_light(vec3 p_direction) {
	if (frame.ambient.a <= 0.0) {
		return frame.ambient.rgb;
	}
	vec2 uv = vec3_to_oct_with_border(mat3(frame.to_sky) * p_direction, vec2(frame.sky_border, 1.0 - frame.sky_border * 2.0));
#ifdef SKY_ARRAY
	vec3 color = textureLod(sky, vec3(uv, frame.sky_lod), 0.0).rgb;
#else
	vec3 color = textureLod(sky, uv, frame.sky_lod).rgb;
#endif
	return frame.ambient.rgb + color * frame.ambient.a;
}

struct Hit {
	bool found;
	float far;
	vec3 light;
};

Hit look(vec3 p_from, vec3 p_direction, float p_length) {
	Hit hit;
	hit.found = false;
	hit.far = p_length;
	hit.light = vec3(0.0);

	rayQueryEXT ray;
	rayQueryInitializeEXT(ray, world, gl_RayFlagsNoneEXT, 0xFF, p_from, 0.0, p_direction, p_length);
	FOLLOW(ray)
	if (rayQueryGetIntersectionTypeEXT(ray, true) == gl_RayQueryCommittedIntersectionNoneEXT) {
		return hit;
	}
	hit.found = true;
	hit.far = rayQueryGetIntersectionTEXT(ray, true);
	vec3 place = p_from + p_direction * hit.far;

	// Is that point in the picture? Then its color is known, with every lamp and shadow, and the light it got itself.
	vec4 screen = frame.to_screen * vec4(place, 1.0);
	if (frame.has_last_frame != 0u && screen.w > 0.0) {
		vec2 uv = screen.xy / screen.w * 0.5 + 0.5;
		if (all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
			ivec2 pixel = ivec2(uv * vec2(frame.size));
			vec3 there = view_place(pixel, texelFetch(depth_buffer, pixel, 0).x);
			vec3 normal = mat3(frame.to_world) * normalize(texelFetch(normal_buffer, pixel, 0).xyz * 2.0 - 1.0);
			vec3 wanted = transpose(mat3(frame.to_world)) * place;
			if (abs(there.z - wanted.z) < 0.02 - wanted.z * 0.01 && dot(normal, p_direction) < 0.0) {
				vec4 last = frame.to_last_screen * vec4(place, 1.0);
				vec2 last_uv = last.xy / last.w * 0.5 + 0.5;
				if (last.w > 0.0 && all(greaterThan(last_uv, vec2(0.0))) && all(lessThan(last_uv, vec2(1.0)))) {
					hit.light = min(textureLod(last_frame, last_uv, 0.0).rgb, vec3(64.0));
					return hit;
				}
			}
		}
	}

	// Otherwise it is lit here.
	Thing thing = things[rayQueryGetIntersectionInstanceCustomIndexEXT(ray, true)];
	vec3 color = thing.color.rgb;
	vec3 normal = -p_direction;
	if ((thing.flags & THING_BENDS) == 0u) {
		uvec3 corners = corners_of(thing, uint(rayQueryGetIntersectionPrimitiveIndexEXT(ray, true)));
		vec2 share = rayQueryGetIntersectionBarycentricsEXT(ray, true);
		vec3 shares = vec3(1.0 - share.x - share.y, share);

		if ((thing.flags & THING_NORMAL) != 0u) {
			normal = vec3(0.0);
			for (int i = 0; i < 3; i++) {
				vec2 packed = unpackUnorm2x16(read_word(thing.vertices, thing.normals + corners[i] * thing.normal_stride));
				normal += oct_to_vec3(packed * 2.0 - 1.0) * shares[i];
			}
			normal = normal * mat3(rayQueryGetIntersectionWorldToObjectEXT(ray, true));
		} else {
			vec3 p[3];
			for (int i = 0; i < 3; i++) {
				uint at = corners[i] * thing.vertex_stride;
				if ((thing.flags & THING_PACKED) != 0u) {
					p[i] = vec3(unpackUnorm2x16(read_word(thing.vertices, at)), unpackUnorm2x16(read_word(thing.vertices, at + 4u)).x);
				} else {
					p[i] = uintBitsToFloat(uvec3(read_word(thing.vertices, at), read_word(thing.vertices, at + 4u), read_word(thing.vertices, at + 8u)));
				}
			}
			mat4x3 xform = rayQueryGetIntersectionObjectToWorldEXT(ray, true);
			normal = cross(mat3(xform) * (p[1] - p[0]), mat3(xform) * (p[2] - p[0]));
		}
		normal = dot(normal, normal) > 0.0 ? normalize(normal) : -p_direction;
		if (dot(normal, p_direction) > 0.0) {
			normal = -normal;
		}

		if (thing.tile >= 0 && (thing.flags & THING_UV) != 0u) {
			vec3 root = picture_at(thing, corners, shares).rgb;
			color *= root * root;
		}
	}

	// A bit away from the surface, more so far from the camera, where numbers are less exact.
	vec3 start = place + normal * (0.002 + 0.0005 * length(place));
	vec3 light = sky_light(normal) * (frame.has_last_frame != 0u ? 0.5 : 1.0); // Half: something is usually in the way.

	float slope = dot(normal, frame.sun_direction.xyz);
	if (slope > 0.0 && brightness(frame.sun_color.rgb) > 0.0) {
		if (frame.sun_color.w < 0.5 || is_free(start, frame.sun_direction.xyz, 10000.0)) {
			light += frame.sun_color.rgb * slope;
		}
	}

	// Of the lamps one is chosen, the brighter the sooner, and only that one gets a ray.
	float total = 0.0;
	int chosen = -1;
	vec3 chosen_light = vec3(0.0);
	float chosen_weight = 1.0;
	for (int i = 0; i < int(frame.lamps); i++) {
		vec3 towards = frame.lamp[i].place.xyz - place;
		float far = length(towards);
		if (far >= frame.lamp[i].place.w) {
			continue;
		}
		towards /= max(far, 0.0001);
		float share = far / frame.lamp[i].place.w;
		share *= share;
		share = max(1.0 - share * share, 0.0);
		float power = share * share * pow(max(far, 0.0001), -frame.lamp[i].color.w) * max(dot(normal, towards), 0.0);
		if (frame.lamp[i].direction.w > -1.5) {
			float limit = frame.lamp[i].direction.w;
			float inside = max(dot(-towards, frame.lamp[i].direction.xyz), limit);
			power *= 1.0 - pow(max(0.0001, (1.0 - inside) / (1.0 - limit)), frame.lamp[i].more.x);
		}
		vec3 arrives = frame.lamp[i].color.rgb * power;
		float weight = brightness(arrives);
		if (weight <= 0.0) {
			continue;
		}
		total += weight;
		if (random() * total < weight) {
			chosen = i;
			chosen_light = arrives;
			chosen_weight = weight;
		}
	}
	if (chosen >= 0) {
		vec3 towards = frame.lamp[chosen].place.xyz - start;
		float far = length(towards);
		if (is_free(start, towards / far, far * 0.98)) {
			light += chosen_light * total / chosen_weight;
		}
	}

	hit.light = min(color * light + thing.glow.rgb, vec3(64.0));
	return hit;
}

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, frame.size))) {
		return;
	}
	float depth = texelFetch(depth_buffer, pixel, 0).x;
	if (depth <= 0.0) {
		imageStore(traced, pixel, vec4(0.0));
		if (params.kind == KIND_REFLECTION) {
			imageStore(distance_out, pixel, vec4(0.0));
		}
		return;
	}
	seed = uint(pixel.x) * 1973u + uint(pixel.y) * 9277u + frame.number * 26699u + uint(params.kind) * 7919u;
	random();

	vec4 stored = texelFetch(normal_buffer, pixel, 0);
	vec3 seen = view_place(pixel, depth);
	vec3 place = mat3(frame.to_world) * seen;
	vec3 normal = normalize(mat3(frame.to_world) * (stored.xyz * 2.0 - 1.0));
	float far = length(place);
	// The picture may show a simpler version of a mesh than the rays see. The two differ by about a pixel, so start above that.
	vec3 start = place + normal * (0.002 + (0.001 + 1.5 * frame.pixel) * far) - place / far * (0.0005 * far);

	vec3 t, b;
	vec4 result = vec4(0.0);
	float turn = random() * 6.2831853;
	float share = random();

	if (params.kind == KIND_REFLECTION) {
		float distance_found = frame.reach;
		float roughness = roughness_of(stored.w);
		if (roughness < MAX_ROUGHNESS) {
			vec3 middle = normal;
			if (roughness > 0.03) {
				float a = roughness * roughness;
				float up = sqrt((1.0 - share) / (1.0 + (a * a - 1.0) * share));
				float side = sqrt(max(0.0, 1.0 - up * up));
				frame_around(normal, t, b);
				middle = t * (cos(turn) * side) + b * (sin(turn) * side) + normal * up;
			}
			vec3 direction = reflect(place / far, middle);
			if (dot(direction, normal) <= 0.0) {
				direction = reflect(place / far, normal);
			}
			if (dot(direction, normal) > 0.0) {
				Hit hit = look(start, direction, frame.reach);
				result = vec4(hit.light, hit.found ? 1.0 : 0.0);
				distance_found = hit.far;
			}
		}
		imageStore(distance_out, pixel, vec4(distance_found));
	} else {
		float side = sqrt(share);
		frame_around(normal, t, b);
		vec3 direction = normalize(t * (cos(turn) * side) + b * (sin(turn) * side) + normal * sqrt(1.0 - share));
		if (params.kind == KIND_AO) {
			rayQueryEXT ray;
			rayQueryInitializeEXT(ray, world, gl_RayFlagsNoneEXT, 0xFF, start, 0.0, direction, frame.ao_radius);
			FOLLOW(ray)
			if (rayQueryGetIntersectionTypeEXT(ray, true) != gl_RayQueryCommittedIntersectionNoneEXT) {
				result.a = 1.0 - rayQueryGetIntersectionTEXT(ray, true) / frame.ao_radius;
			}
		} else {
			Hit hit = look(start, direction, frame.reach);
			result = vec4(hit.light, hit.found ? 1.0 : 0.0);
		}
	}
	imageStore(traced, pixel, result);
}

#endif // STEP_TRACE

#ifdef STEP_BLEND

// Adds this frame to the ones before it, wherever the same spot could be seen then.

layout(set = 1, binding = 0) uniform sampler2D traced;
layout(set = 1, binding = 1) uniform sampler2D before; // The sum up to now.
layout(set = 1, binding = 2) uniform sampler2D before_count;
layout(set = 1, binding = 3) uniform sampler2D before_shape; // Normal in the world, and distance.
layout(set = 1, binding = 4) uniform sampler2D motion;
layout(rgba16f, set = 1, binding = 5) uniform restrict writeonly image2D sum;
layout(r8, set = 1, binding = 6) uniform restrict writeonly image2D count;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, frame.size))) {
		return;
	}
	vec4 now = texelFetch(traced, pixel, 0);
	float depth = texelFetch(depth_buffer, pixel, 0).x;
	if (depth <= 0.0) {
		imageStore(sum, pixel, vec4(0.0));
		imageStore(count, pixel, vec4(0.0));
		return;
	}
	vec4 stored = texelFetch(normal_buffer, pixel, 0);
	vec3 place = mat3(frame.to_world) * view_place(pixel, depth);
	vec3 normal = normalize(mat3(frame.to_world) * (stored.xyz * 2.0 - 1.0));

	vec4 then = frame.to_last_screen * vec4(place, 1.0);
	vec2 uv = then.xy / then.w * 0.5 + 0.5;
	float then_far = -(frame.to_last_view * vec4(place, 1.0)).z;
	float slack = 0.03;
	if (frame.has_motion != 0u) {
		vec2 moved = texelFetch(motion, pixel, 0).xy;
		if (all(greaterThan(moved, vec2(-0.99)))) { // Nothing was written there otherwise.
			vec2 other = (vec2(pixel) + 0.5) / vec2(frame.size) + moved;
			if (length((other - uv) * vec2(frame.size)) > 1.0) {
				uv = other; // It moves by itself.
				slack = 0.1;
			}
		}
	}

	vec4 old = vec4(0.0);
	float old_count = 0.0;
	float weight = 0.0;
	if (then.w > 0.0 && all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
		vec2 at = uv * vec2(frame.size) - 0.5;
		ivec2 first = ivec2(floor(at));
		vec2 part = at - vec2(first);
		for (int i = 0; i < 4; i++) {
			ivec2 step_ = ivec2(i & 1, i >> 1);
			ivec2 from_pixel = clamp(first + step_, ivec2(0), frame.size - 1);
			vec4 shape = texelFetch(before_shape, from_pixel, 0);
			if (shape.w <= 0.0 || abs(shape.w - then_far) > slack * then_far || dot(shape.xyz, normal) < 0.85) {
				continue;
			}
			vec2 w = mix(1.0 - part, part, vec2(step_));
			float share = w.x * w.y;
			old += texelFetch(before, from_pixel, 0) * share;
			old_count += texelFetch(before_count, from_pixel, 0).x * 255.0 * share;
			weight += share;
		}
	}
	if (weight > 0.01) {
		old /= weight;
		old_count /= weight;
	} else {
		old = now;
		old_count = 0.0;
	}

	// What is far from everything around it now, is from another time.
	vec4 average = vec4(0.0);
	vec4 squares = vec4(0.0);
	float samples = 0.0;
	int around = params.kind == KIND_REFLECTION ? 1 : 3;
	for (int y = -around; y <= around; y++) {
		for (int x = -around; x <= around; x++) {
			ivec2 from_pixel = clamp(pixel + ivec2(x, y), ivec2(0), frame.size - 1);
			vec4 c = texelFetch(traced, from_pixel, 0);
			average += c;
			squares += c * c;
			samples += 1.0;
		}
	}
	average /= samples;
	vec4 spread = sqrt(max(squares / samples - average * average, vec4(0.0)));

	float most = 48.0;
	if (params.kind == KIND_REFLECTION) {
		// The smoother, the more a reflection moves along with the camera instead of with the surface.
		float roughness = roughness_of(stored.w);
		most = mix(1.0, 32.0, smoothstep(0.02, 0.4, roughness));
		old = clamp(old, average - spread * 1.5, average + spread * 1.5);
	} else {
		old = clamp(old, average - spread * 1.0 - 0.02, average + spread * 1.0 + 0.02);
	}
	float number = min(old_count + 1.0, most);
	imageStore(sum, pixel, mix(old, now, 1.0 / number));
	imageStore(count, pixel, vec4(number / 255.0));
}

#endif // STEP_BLEND

#ifdef STEP_SMOOTH

// Spreads out over the same surface, each time with more room between the samples.

layout(set = 1, binding = 0) uniform sampler2D source;
layout(set = 1, binding = 1) uniform sampler2D count;
layout(rgba16f, set = 1, binding = 2) uniform restrict writeonly image2D result;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, frame.size))) {
		return;
	}
	vec4 middle = texelFetch(source, pixel, 0);
	float depth = texelFetch(depth_buffer, pixel, 0).x;
	if (depth <= 0.0) {
		imageStore(result, pixel, middle);
		return;
	}
	vec4 stored = texelFetch(normal_buffer, pixel, 0);
	vec3 normal = normalize(stored.xyz * 2.0 - 1.0);
	vec3 place = view_place(pixel, depth);
	float roughness = roughness_of(stored.w);
	if (params.kind == KIND_REFLECTION && (roughness < 0.03 || roughness >= MAX_ROUGHNESS || float(params.stride) > roughness * 24.0)) {
		imageStore(result, pixel, middle);
		return;
	}
	float flatness = 1.0 / (0.002 * -place.z * float(params.stride) + 0.001);
	float few = texelFetch(count, pixel, 0).x * 255.0;
	// Something that is known well already, doesn't have to be taken from far away.
	float own = params.stride > 2 ? mix(1.0, 3.0, clamp(few / 48.0, 0.0, 1.0)) : 1.0;

	vec4 total = middle * own;
	float weight = own;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			if (x == 0 && y == 0) {
				continue;
			}
			ivec2 other = pixel + ivec2(x, y) * params.stride;
			if (any(lessThan(other, ivec2(0))) || any(greaterThanEqual(other, frame.size))) {
				continue;
			}
			float other_depth = texelFetch(depth_buffer, other, 0).x;
			if (other_depth <= 0.0) {
				continue;
			}
			vec4 other_stored = texelFetch(normal_buffer, other, 0);
			float w = pow(max(dot(normal, normalize(other_stored.xyz * 2.0 - 1.0)), 0.0), 48.0);
			w *= exp(-abs(dot(view_place(other, other_depth) - place, normal)) * flatness);
			w *= (x == 0 || y == 0) ? 0.6 : 0.36;
			if (params.kind == KIND_REFLECTION) {
				w *= exp(-abs(roughness_of(other_stored.w) - roughness) * 20.0);
			}
			total += texelFetch(source, other, 0) * w;
			weight += w;
		}
	}
	imageStore(result, pixel, total / weight);
}

#endif // STEP_SMOOTH

#ifdef STEP_FINISH

// In the form in which the scene shader expects it, and what the next frame has to know about this one.

layout(set = 1, binding = 0) uniform sampler2D source;
#ifdef FINISH_AO
layout(r8, set = 1, binding = 1) uniform restrict writeonly image2D result;
#else
layout(rgba16f, set = 1, binding = 1) uniform restrict writeonly image2D result;
#endif

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, frame.size))) {
		return;
	}
	vec4 color = max(texelFetch(source, pixel, 0), vec4(0.0));
#ifdef FINISH_AO
	imageStore(result, pixel, vec4(pow(clamp(1.0 - color.a * params.strength, 0.0, 1.0), params.power)));
#else
	imageStore(result, pixel, vec4(color.rgb * params.strength, min(color.a, 1.0)));
#endif
}

#endif // STEP_FINISH

#ifdef STEP_REMEMBER

layout(rgba16f, set = 1, binding = 0) uniform restrict writeonly image2D shape;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, frame.size))) {
		return;
	}
	float depth = texelFetch(depth_buffer, pixel, 0).x;
	vec4 result = vec4(0.0);
	if (depth > 0.0) {
		result.xyz = normalize(mat3(frame.to_world) * (texelFetch(normal_buffer, pixel, 0).xyz * 2.0 - 1.0));
		result.w = -view_place(pixel, depth).z;
	}
	imageStore(shape, pixel, result);
}

#endif // STEP_REMEMBER

#ifdef STEP_GUIDE

// For DLSS Ray Reconstruction: the normal in the world, and how rough the surface is.

layout(rgba16f, set = 1, binding = 0) uniform restrict writeonly image2D guide;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, frame.size))) {
		return;
	}
	vec4 result = vec4(0.0, 0.0, 1.0, 1.0);
	if (texelFetch(depth_buffer, pixel, 0).x > 0.0) {
		vec4 stored = texelFetch(normal_buffer, pixel, 0);
		result = vec4(normalize(mat3(frame.to_world) * (stored.xyz * 2.0 - 1.0)), clamp(roughness_of(stored.w), 0.0, 1.0));
	}
	imageStore(guide, pixel, result);
}

#endif // STEP_GUIDE

#endif // STEP_TILE
