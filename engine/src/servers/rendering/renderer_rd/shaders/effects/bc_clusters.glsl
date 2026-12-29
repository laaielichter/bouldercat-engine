#[compute]

#version 450

#VERSION_DEFINES

// Which clusters of triangles of a mesh can be seen? See forward_clustered/bc_hidden.h and storage_rd/bc_clusters.h.
//
// STEP_TEST:   per piece of at most 64 clusters: a bit per cluster. For a solid mesh there are coarser versions among them, and
//              this step chooses exactly one for each part of the mesh.
// STEP_SUM:    how many draws come before each block of 64 pieces? Neighbors that can both be seen become one draw.
// STEP_WRITE:  the draws themselves, without gaps and always in the same order.

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#define LAYERS 7
#define FIRST_TALLY 28u // After those of bc_hidden.glsl.

struct Model {
	vec4 row[3]; // From the mesh to meters from the camera.
	float slack; // So many meters the shader may move a vertex.
	float scale; // The largest, or 0 if the whole mesh always stays fine.
	float error_scale;
	float empty;
};

struct Piece {
	uint model;
	uint instance;
	uint first_box;
	uint count;
	uint run_first; // All pieces of the same draw.
	uint run_end;
	uint draw; // Where the draws of that begin.
	uint counter; // And where their number goes.
};

struct Box {
	float middle_x, middle_y, middle_z;
	uint first;
	float half_x, half_y, half_z;
	uint points;
};

// See BcClusterLod::Cluster. All clusters of a step have exactly the same numbers here, and those of the step before it have
// them as parent.
struct Sphere {
	float middle_x, middle_y, middle_z;
	float radius;
	float error;
};

struct Spheres {
	Sphere own;
	Sphere parent;
};

struct Sight {
	uvec2 a; // First round: depth. After that: color.
	uvec2 b; // Depth, second round.
	uvec2 before; // What the first round has drawn already.
	uint draws_a;
	uint draws_b;
};

struct DrawCall {
	uint indices;
	uint count;
	uint first_index;
	int vertex_offset;
	uint first;
};

// Each step only names what it uses, see clusters_use in bc_hidden.cpp.
#if defined(STEP_TEST)
layout(set = 0, binding = 0, std430) restrict readonly buffer Models {
	Model models[];
};
#endif
#if defined(STEP_TEST) || defined(STEP_WRITE)
layout(set = 0, binding = 1, std430) restrict readonly buffer Pieces {
	Piece pieces[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer Boxes {
	Box boxes[];
};
#endif
layout(set = 0, binding = 3, std430) restrict buffer Sights {
	Sight sights[];
};
#if defined(STEP_SUM) || defined(STEP_WRITE)
layout(set = 0, binding = 4, std430) restrict buffer Sum {
	uvec2 sum[]; // Per 64 pieces: how many draws come before them, for a and b.
};
#endif
#if defined(STEP_WRITE)
layout(set = 0, binding = 5, std430) restrict writeonly buffer DrawsA {
	DrawCall draws_a[];
};
layout(set = 0, binding = 6, std430) restrict writeonly buffer DrawsB {
	DrawCall draws_b[];
};
layout(set = 0, binding = 7, std430) restrict writeonly buffer CountsA {
	uint counts_a[];
};
layout(set = 0, binding = 8, std430) restrict writeonly buffer CountsB {
	uint counts_b[];
};
#endif
#if defined(STEP_TEST)
layout(set = 0, binding = 9, std430) restrict buffer Tally {
	uint tally[];
};
layout(set = 0, binding = 10, std430) restrict readonly buffer AllSpheres {
	Spheres spheres[];
};

layout(set = 1, binding = 0) uniform sampler2D pyramid;
#endif

#define MODE_FIRST_ROUND 1u
#define MODE_TWO_ROUNDS 2u
#define MODE_COUNT 4u
#define MODE_ALL 8u // Leave nothing out.

layout(push_constant, std430) uniform Params {
	mat4 to_image;
	ivec2 size;
	uint count; // Pieces.
	uint mode;
	float detail_limit; // So many meters of deviation per meter of distance can't be seen.
	uint empty_a, empty_b, empty_c;
}
params;

uvec2 starts_of(uvec2 p_bits) {
	return p_bits & ~uvec2(p_bits.x << 1, (p_bits.y << 1) | (p_bits.x >> 31));
}

#ifdef STEP_TEST

shared uint seen_low;
shared uint seen_high;
shared uint clusters_all;
shared uint triangles_all;
shared uint triangles_seen;

// Like hidden() in bc_hidden.glsl, but for a box that is turned. Off screen counts as not visible here too.
bool visible(Model p_model, Box p_box) {
	const vec4 place = vec4(p_box.middle_x, p_box.middle_y, p_box.middle_z, 1.0);
	vec3 half_box = vec3(p_box.half_x, p_box.half_y, p_box.half_z);
	const float slack = 0.02 + p_model.slack; // Far from the center of the world the vertices themselves are rounded to millimeters.
	const vec4 middle = params.to_image * vec4(dot(p_model.row[0], place), dot(p_model.row[1], place), dot(p_model.row[2], place), 1.0);
	const mat3 axes = transpose(mat3(p_model.row[0].xyz, p_model.row[1].xyz, p_model.row[2].xyz));
	// So many meters, expressed along the axes of the mesh. When it's slanted and scaled unevenly those are not perpendicular.
	const vec3 areas = vec3(length(cross(axes[1], axes[2])), length(cross(axes[2], axes[0])), length(cross(axes[0], axes[1])));
	half_box += slack * areas / max(abs(determinant(axes)), 1e-9);
	const vec4 dx = params.to_image * vec4(axes[0] * half_box.x, 0.0);
	const vec4 dy = params.to_image * vec4(axes[1] * half_box.y, 0.0);
	const vec4 dz = params.to_image * vec4(axes[2] * half_box.z, 0.0);

	vec2 begin = vec2(1e30);
	vec2 end = vec2(-1e30);
	float closest = 0.0;
	uint behind = 0u;
	uint touching = 0u;
	for (int i = 0; i < 8; i++) {
		const vec4 p = middle + ((i & 1) != 0 ? dx : -dx) + ((i & 2) != 0 ? dy : -dy) + ((i & 4) != 0 ? dz : -dz);
		if (!(p.w > 0.0)) {
			behind++;
			continue;
		}
		if (!(p.z < p.w)) {
			touching++;
			continue;
		}
		const vec3 q = p.xyz / p.w;
		begin = min(begin, q.xy);
		end = max(end, q.xy);
		closest = max(closest, q.z);
	}
	if (behind == 8u) {
		return false;
	}
	if (behind + touching > 0u) {
		return true; // Reaches up to or behind the camera.
	}

	const vec2 size = vec2(params.size);
	const vec2 point_begin = (begin * 0.5 + 0.5) * size - 1.0;
	const vec2 point_end = (end * 0.5 + 0.5) * size + 1.0;
	if (!(point_begin.x < size.x && point_begin.y < size.y && point_end.x > 0.0 && point_end.y > 0.0)) {
		return false;
	}
	const ivec2 a = ivec2(clamp(point_begin, vec2(0.0), size - 1.0)) >> 1; // A tile of layer 0 is two pixels.
	const ivec2 b = ivec2(clamp(point_end, vec2(0.0), size - 1.0)) >> 1;

	int layer = 0;
	while (layer < LAYERS - 1 && any(greaterThan((b >> layer) - (a >> layer), ivec2(7)))) {
		layer++;
	}
	const ivec2 ta = a >> layer;
	const ivec2 tb = b >> layer;
	const float limit = closest * 1.000004;
	for (int y = ta.y; y <= tb.y; y++) {
		for (int x = ta.x; x <= tb.x; x++) {
			if (!(texelFetch(pyramid, ivec2(x, y), layer).x > limit)) {
				return true;
			}
		}
	}
	return false;
}

// Can you see from here that this is not the real mesh? Exactly the same sum for own and parent: what one finds too coarse the
// other has to find too coarse, or there is a hole or something is drawn twice. The distance is that to the sphere, so equal
// from all sides.
bool too_coarse(Model p_model, Sphere p_sphere) {
	const vec4 place = vec4(p_sphere.middle_x, p_sphere.middle_y, p_sphere.middle_z, 1.0);
	precise float x = dot(p_model.row[0], place);
	precise float y = dot(p_model.row[1], place);
	precise float z = dot(p_model.row[2], place);
	precise float distance = max(sqrt(x * x + y * y + z * z) - p_sphere.radius * p_model.scale, 0.0);
	precise float error = p_sphere.error * p_model.error_scale;
	return error > params.detail_limit * distance;
}

void main() {
	const uint s = gl_WorkGroupID.x;
	const uint i = gl_LocalInvocationIndex;
	if (i == 0u) {
		seen_low = 0u;
		seen_high = 0u;
		clusters_all = 0u;
		triangles_all = 0u;
		triangles_seen = 0u;
	}
	barrier();

	const Piece piece = pieces[s];
	if (i < piece.count) {
		const Box box = boxes[piece.first_box + i];
		const Model model = models[piece.model];
		bool chosen = true;
		if (model.scale > 0.0) {
			const Spheres both = spheres[piece.first_box + i];
			chosen = !too_coarse(model, both.own) && too_coarse(model, both.parent);
		}
		const bool seen = chosen && ((params.mode & MODE_ALL) != 0u || visible(model, box));
		if (seen) {
			if (i < 32u) {
				atomicOr(seen_low, 1u << i);
			} else {
				atomicOr(seen_high, 1u << (i - 32u));
			}
		}
		if ((params.mode & MODE_COUNT) != 0u && chosen) {
			atomicAdd(clusters_all, 1u);
			atomicAdd(triangles_all, box.points / 3u);
			atomicAdd(triangles_seen, seen ? box.points / 3u : 0u);
		}
	}
	barrier();

	if (i == 0u) {
		const uvec2 seen = uvec2(seen_low, seen_high);
		uvec2 b = uvec2(0u);
		if ((params.mode & MODE_FIRST_ROUND) != 0u) {
			sights[s].before = seen;
		} else if ((params.mode & MODE_TWO_ROUNDS) != 0u) {
			b = seen & ~sights[s].before;
		}
		sights[s].a = seen;
		sights[s].b = b;
		const uvec2 starts_a = starts_of(seen);
		const uvec2 starts_b = starts_of(b);
		const uint draws = uint(bitCount(starts_a.x) + bitCount(starts_a.y));
		sights[s].draws_a = draws;
		sights[s].draws_b = uint(bitCount(starts_b.x) + bitCount(starts_b.y));
		if ((params.mode & MODE_COUNT) != 0u) {
			atomicAdd(tally[FIRST_TALLY + 0u], clusters_all);
			atomicAdd(tally[FIRST_TALLY + 1u], uint(bitCount(seen.x) + bitCount(seen.y)));
			atomicAdd(tally[FIRST_TALLY + 2u], draws);
			atomicAdd(tally[FIRST_TALLY + 3u], triangles_all);
			atomicAdd(tally[FIRST_TALLY + 4u], triangles_seen);
			if (models[piece.model].scale > 0.0) {
				atomicAdd(tally[FIRST_TALLY + 5u], triangles_all);
			}
		}
	}
}

#endif

#ifdef STEP_SUM

shared uvec2 per_block[64];

void main() {
	const uint block = gl_LocalInvocationIndex;
	uvec2 here = uvec2(0u);
	for (uint s = block * 64u; s < min(params.count, block * 64u + 64u); s++) {
		here += uvec2(sights[s].draws_a, sights[s].draws_b);
	}
	per_block[block] = here;
	barrier();
	if (block == 0u) {
		uvec2 so_far = uvec2(0u);
		for (uint b = 0u; b < 64u; b++) {
			sum[b] = so_far;
			so_far += per_block[b];
		}
		sum[64] = so_far;
	}
}

#endif

#ifdef STEP_WRITE

shared uvec2 place; // Where the draws of this piece begin, for a and b.

// How many draws come before this piece, of everything together.
uvec2 draws_before(uint p_piece) {
	uvec2 result = sum[p_piece / 64u];
	for (uint s = p_piece & ~63u; s < p_piece; s++) {
		result += uvec2(sights[s].draws_a, sights[s].draws_b);
	}
	return result;
}

uint bits_below(uvec2 p_bits, uint p_i) {
	return p_i < 32u ? uint(bitCount(p_bits.x & ((1u << p_i) - 1u))) : uint(bitCount(p_bits.x) + bitCount(p_bits.y & ((1u << (p_i - 32u)) - 1u)));
}

bool bit_at(uvec2 p_bits, uint p_i) {
	return ((p_i < 32u ? p_bits.x >> p_i : p_bits.y >> (p_i - 32u)) & 1u) != 0u;
}

// The last cluster of the row that starts at p_i.
uint end_of(uvec2 p_bits, uint p_i) {
	while (p_i < 63u && bit_at(p_bits, p_i + 1u)) {
		p_i++;
	}
	return p_i;
}

void main() {
	const uint s = gl_WorkGroupID.x;
	const uint i = gl_LocalInvocationIndex;
	const Piece piece = pieces[s];
	if (i == 0u) {
		const uvec2 start = draws_before(piece.run_first);
		place = draws_before(s) - start + piece.draw;
		if (s == piece.run_first) {
			const uvec2 total = draws_before(piece.run_end) - start;
			counts_a[piece.counter] = total.x;
			if ((params.mode & MODE_TWO_ROUNDS) != 0u) {
				counts_b[piece.counter] = total.y;
			}
		}
	}
	barrier();
	if (i >= piece.count) {
		return;
	}

	const uint first_index = boxes[piece.first_box + i].first;
	const uvec2 a = sights[s].a;
	const uvec2 starts_a = starts_of(a);
	if (bit_at(starts_a, i)) {
		const Box last = boxes[piece.first_box + end_of(a, i)];
		draws_a[place.x + bits_below(starts_a, i)] = DrawCall(last.first + last.points - first_index, 1u, first_index, 0, piece.instance);
	}
	if ((params.mode & MODE_TWO_ROUNDS) != 0u) {
		const uvec2 b = sights[s].b;
		const uvec2 starts_b = starts_of(b);
		if (bit_at(starts_b, i)) {
			const Box last = boxes[piece.first_box + end_of(b, i)];
			draws_b[place.y + bits_below(starts_b, i)] = DrawCall(last.first + last.points - first_index, 1u, first_index, 0, piece.instance);
		}
	}
}

#endif
