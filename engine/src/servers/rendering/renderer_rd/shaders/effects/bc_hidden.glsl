#[compute]

#version 450

#VERSION_DEFINES

// Which items are completely hidden behind what has been drawn already? See forward_clustered/bc_hidden.h.

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#define LAYERS 7

struct Item {
	float middle_x, middle_y, middle_z; // From the camera.
	float half_x, half_y, half_z;
	uint first; // Instance.
	uint count;
	uint shape;
	uint kind;
};

struct Shape {
	uint indices_color;
	uint indices_depth;
};

struct DrawCall {
	uint indices;
	uint count;
	uint first_index;
	int vertex_offset;
	uint first;
};

layout(set = 0, binding = 0, std430) restrict readonly buffer Items {
	Item items[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer Shapes {
	Shape shapes[];
};
layout(set = 0, binding = 2, std430) restrict writeonly buffer ColorDraws {
	DrawCall color_draws[];
};
layout(set = 0, binding = 3, std430) restrict writeonly buffer DepthDraws {
	DrawCall depth_draws[];
};
layout(set = 0, binding = 4, std430) restrict buffer LateDepthDraws {
	DrawCall late_depth_draws[];
};
layout(set = 0, binding = 5, std430) restrict buffer Tally {
	uint tally[];
};

layout(set = 1, binding = 0) uniform sampler2D pyramid;

#define MODE_FIRST_ROUND 1u // Against the depth of the previous frame: what can be drawn right away?
#define MODE_TWO_ROUNDS 2u
#define MODE_COUNT 4u
#define MODE_ALL 8u // There is no previous frame: leave nothing out.

// BcHidden::BAND_LIMITS has the same limits.
#define BANDS 8u
const float BAND_LIMITS[7] = float[](25.0, 50.0, 100.0, 200.0, 400.0, 800.0, 1600.0);

layout(push_constant, std430) uniform Params {
	mat4 to_image;
	ivec2 corner; // Of this part of the texture, in pixels.
	ivec2 size;
	uint first;
	uint count;
	uint mode;
	int tile; // A tile of layer 0 is 1 << tile pixels.
}
params;

bool hidden(Item p_object) {
	const vec4 middle = params.to_image * vec4(p_object.middle_x, p_object.middle_y, p_object.middle_z, 1.0);
	const vec4 dx = params.to_image[0] * p_object.half_x;
	const vec4 dy = params.to_image[1] * p_object.half_y;
	const vec4 dz = params.to_image[2] * p_object.half_z;

	vec2 begin = vec2(1e30);
	vec2 end = vec2(-1e30);
	float closest = 0.0;
	for (int i = 0; i < 8; i++) {
		const vec4 p = middle + ((i & 1) != 0 ? dx : -dx) + ((i & 2) != 0 ? dy : -dy) + ((i & 4) != 0 ? dz : -dz);
		if (!(p.w > 0.0) || !(p.z < p.w)) {
			return false; // Reaches up to or behind the camera.
		}
		const vec3 q = p.xyz / p.w;
		begin = min(begin, q.xy);
		end = max(end, q.xy);
		closest = max(closest, q.z);
	}

	const vec2 size = vec2(params.size);
	const vec2 point_begin = (begin * 0.5 + 0.5) * size - 1.0;
	const vec2 point_end = (end * 0.5 + 0.5) * size + 1.0;
	if (!(point_begin.x < size.x && point_begin.y < size.y && point_end.x > 0.0 && point_end.y > 0.0)) {
		return false; // Off screen: this test says nothing about that.
	}
	const ivec2 a = params.corner + ivec2(clamp(point_begin, vec2(0.0), size - 1.0));
	const ivec2 b = params.corner + ivec2(clamp(point_end, vec2(0.0), size - 1.0));

	int layer = 0;
	while (layer < LAYERS - 1 && any(greaterThan((b >> (layer + params.tile)) - (a >> (layer + params.tile)), ivec2(7)))) {
		layer++;
	}
	const ivec2 ta = a >> (layer + params.tile);
	const ivec2 tb = b >> (layer + params.tile);
	const float limit = closest * 1.000004;
	for (int y = ta.y; y <= tb.y; y++) {
		for (int x = ta.x; x <= tb.x; x++) {
			if (!(texelFetch(pyramid, ivec2(x, y), layer).x > limit)) {
				return false;
			}
		}
	}
	return true;
}

void main() {
	if (gl_GlobalInvocationID.x >= params.count) {
		return;
	}
	const uint i = params.first + gl_GlobalInvocationID.x;
	const Item v = items[i];
	const Shape shape = shapes[v.shape];
	const bool gone = (params.mode & MODE_ALL) == 0u && hidden(v);

	if ((params.mode & MODE_FIRST_ROUND) != 0u) {
		depth_draws[i] = DrawCall(shape.indices_depth, gone ? 0u : v.count, 0u, 0, v.first);
		late_depth_draws[i].count = gone ? 0u : 1u; // Remembered for the second round.
		return;
	}

	color_draws[i] = DrawCall(shape.indices_color, gone ? 0u : v.count, 0u, 0, v.first);
	bool depth_hidden = gone;
	if ((params.mode & MODE_TWO_ROUNDS) != 0u) {
		const bool drawn = late_depth_draws[i].count != 0u;
		late_depth_draws[i] = DrawCall(shape.indices_depth, (gone || drawn) ? 0u : v.count, 0u, 0, v.first);
		depth_hidden = gone && !drawn;
	}

	if ((params.mode & MODE_COUNT) != 0u) {
		const uint place = v.kind * 6u;
		atomicAdd(tally[place], v.count);
		atomicAdd(tally[place + 1u], shape.indices_color / 3u * v.count);
		atomicAdd(tally[place + 4u], shape.indices_depth / 3u * v.count);
		if (gone) {
			atomicAdd(tally[place + 2u], v.count);
			atomicAdd(tally[place + 3u], shape.indices_color / 3u * v.count);
		}
		if (depth_hidden) {
			atomicAdd(tally[place + 5u], shape.indices_depth / 3u * v.count);
		}
		if (v.kind == 0u) { // Parts of groups: also by distance.
			const float distance = length(vec3(v.middle_x, v.middle_y, v.middle_z));
			uint band = 0u;
			while (band < BANDS - 1u && distance >= BAND_LIMITS[band]) {
				band++;
			}
			atomicAdd(tally[12u + band * 2u], shape.indices_color / 3u * v.count);
			if (gone) {
				atomicAdd(tally[13u + band * 2u], shape.indices_color / 3u * v.count);
			}
		}
	}
}
