#[compute]

#version 450

#VERSION_DEFINES

// Smallest and largest depth per tile of the sun shadow, see effects/bc_shadow_tiles.h. Step 1 reads the shadow map
// itself (8x8 texels per tile) and makes layers 0 to 3, step 2 makes layers 4 to 6 from layer 3.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D source;

#ifdef BITS_16
#define SHAPE rg16
#else
#define SHAPE rg32f
#endif

layout(SHAPE, set = 1, binding = 0) uniform restrict writeonly image2D layer_a;
layout(SHAPE, set = 1, binding = 1) uniform restrict writeonly image2D layer_b;
layout(SHAPE, set = 1, binding = 2) uniform restrict writeonly image2D layer_c;
#ifdef STEP_TEXTURE
layout(SHAPE, set = 1, binding = 3) uniform restrict writeonly image2D layer_d;
#endif

layout(push_constant, std430) uniform Params {
	ivec2 from_value; // In tiles of the first layer that is made here.
	ivec2 pad;
}
params;

shared vec2 grid_a[8][8];
shared vec2 grid_b[4][4];
shared vec2 grid_c[2][2];

vec2 together(vec2 p_a, vec2 p_b) {
	return vec2(min(p_a.x, p_b.x), max(p_a.y, p_b.y));
}

void main() {
	const ivec2 here = ivec2(gl_LocalInvocationID.xy);
	const ivec2 tile = params.from_value + ivec2(gl_GlobalInvocationID.xy);

	vec2 limit = vec2(1.0, 0.0);
#ifdef STEP_TEXTURE
	const vec2 texel = 1.0 / vec2(textureSize(source, 0));
	for (int y = 0; y < 8; y += 2) {
		for (int x = 0; x < 8; x += 2) {
			// In the middle between four points: textureGather returns all four.
			const vec4 d = textureGather(source, vec2(tile * 8 + ivec2(x, y) + 1) * texel);
			limit = together(limit, vec2(min(min(d.x, d.y), min(d.z, d.w)), max(max(d.x, d.y), max(d.z, d.w))));
		}
	}
#else
	for (int i = 0; i < 4; i++) {
		limit = together(limit, texelFetch(source, tile * 2 + ivec2(i & 1, i >> 1), 0).xy);
	}
#endif
	imageStore(layer_a, tile, vec4(limit, 0.0, 0.0));
	grid_a[here.x][here.y] = limit;

	memoryBarrierShared();
	barrier();

	if (all(lessThan(here, ivec2(4)))) {
		const ivec2 p = here * 2;
		limit = together(together(grid_a[p.x][p.y], grid_a[p.x + 1][p.y]), together(grid_a[p.x][p.y + 1], grid_a[p.x + 1][p.y + 1]));
		imageStore(layer_b, ((tile - here) >> 1) + here, vec4(limit, 0.0, 0.0));
		grid_b[here.x][here.y] = limit;
	}

	memoryBarrierShared();
	barrier();

	if (all(lessThan(here, ivec2(2)))) {
		const ivec2 p = here * 2;
		limit = together(together(grid_b[p.x][p.y], grid_b[p.x + 1][p.y]), together(grid_b[p.x][p.y + 1], grid_b[p.x + 1][p.y + 1]));
		imageStore(layer_c, ((tile - here) >> 2) + here, vec4(limit, 0.0, 0.0));
		grid_c[here.x][here.y] = limit;
	}

#ifdef STEP_TEXTURE
	memoryBarrierShared();
	barrier();

	if (all(equal(here, ivec2(0)))) {
		limit = together(together(grid_c[0][0], grid_c[1][0]), together(grid_c[0][1], grid_c[1][1]));
		imageStore(layer_d, tile >> 3, vec4(limit, 0.0, 0.0));
	}
#endif
}
