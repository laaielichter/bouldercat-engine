#[compute]

#version 450

#VERSION_DEFINES

// The farthest depth per tile of the image, see forward_clustered/bc_hidden.h. Layer 0 has tiles of 2x2 pixels, each next
// layer is twice as coarse. Step 1 reads the depth itself and makes layers 0 to 3, step 2 makes layers 4 to 6 from layer 3.
// Near is 1 and far is 0, so the farthest depth is the smallest value. Outside the image it's 1 everywhere: that doesn't count.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D source;

layout(r32f, set = 1, binding = 0) uniform restrict writeonly image2D layer_a;
layout(r32f, set = 1, binding = 1) uniform restrict writeonly image2D layer_b;
layout(r32f, set = 1, binding = 2) uniform restrict writeonly image2D layer_c;
#ifdef STEP_IMAGE
layout(r32f, set = 1, binding = 3) uniform restrict writeonly image2D layer_d;
#endif

layout(push_constant, std430) uniform Params {
	ivec2 size; // Of the image, in pixels.
	ivec2 pad;
}
params;

shared float grid_a[8][8];
shared float grid_b[4][4];
shared float grid_c[2][2];

void main() {
	const ivec2 here = ivec2(gl_LocalInvocationID.xy);
	const ivec2 tile = ivec2(gl_GlobalInvocationID.xy);

	float farthest = 1.0;
	for (int i = 0; i < 4; i++) {
		const ivec2 point = tile * 2 + ivec2(i & 1, i >> 1);
#ifdef STEP_IMAGE
		if (any(greaterThanEqual(point, params.size))) {
			continue;
		}
#endif
		farthest = min(farthest, texelFetch(source, point, 0).x);
	}
	imageStore(layer_a, tile, vec4(farthest, 0.0, 0.0, 0.0));
	grid_a[here.x][here.y] = farthest;

	memoryBarrierShared();
	barrier();

	if (all(lessThan(here, ivec2(4)))) {
		const ivec2 p = here * 2;
		farthest = min(min(grid_a[p.x][p.y], grid_a[p.x + 1][p.y]), min(grid_a[p.x][p.y + 1], grid_a[p.x + 1][p.y + 1]));
		imageStore(layer_b, ((tile - here) >> 1) + here, vec4(farthest, 0.0, 0.0, 0.0));
		grid_b[here.x][here.y] = farthest;
	}

	memoryBarrierShared();
	barrier();

	if (all(lessThan(here, ivec2(2)))) {
		const ivec2 p = here * 2;
		farthest = min(min(grid_b[p.x][p.y], grid_b[p.x + 1][p.y]), min(grid_b[p.x][p.y + 1], grid_b[p.x + 1][p.y + 1]));
		imageStore(layer_c, ((tile - here) >> 2) + here, vec4(farthest, 0.0, 0.0, 0.0));
		grid_c[here.x][here.y] = farthest;
	}

#ifdef STEP_IMAGE
	memoryBarrierShared();
	barrier();

	if (all(equal(here, ivec2(0)))) {
		farthest = min(min(grid_c[0][0], grid_c[1][0]), min(grid_c[0][1], grid_c[1][1]));
		imageStore(layer_d, tile >> 3, vec4(farthest, 0.0, 0.0, 0.0));
	}
#endif
}
