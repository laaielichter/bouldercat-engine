#[compute]

#version 450

#VERSION_DEFINES

#include "motion_vector_inc.glsl"

// Rotor blades, propellers and wheels turn dozens of degrees per frame. Frame Generation can't follow such a jump and
// smears them. So they go to Frame Generation separately from the rest, like the HUD:
// - STEP_MASK finds their pixels;
// - STEP_SPACE provides depth and motion without the blades;
// - STEP_COLOR fills the place of a blade in the image without HUD with what was visible there one frame earlier;
// - STEP_HUD puts that place in the HUD mask.
// The real image doesn't change.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(push_constant, std430) uniform Params {
	vec2 size; // of what is being written
	uint count;
	float scale; // from written pixel to pixel of the mask
}
params;

#ifdef STEP_MASK

#define MAX 12

layout(set = 0, binding = 0) uniform sampler2D depth;
layout(set = 0, binding = 1) uniform sampler2D velocity;
layout(set = 0, binding = 2, std140) uniform Spinners {
	highp mat4 to_previous[MAX]; // from this frame to the place of the same point of the blade one frame earlier
	highp vec4 depth[MAX]; // farthest and nearest depth of the part
}
spinners;
layout(r8, set = 0, binding = 3) uniform restrict writeonly image2D mask;

void main() {
	ivec2 place = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(vec2(place), params.size))) {
		return;
	}
	float touch = 0.0f;
	vec2 v = texelFetch(velocity, place, 0).xy;
	if (!all(lessThanEqual(v, vec2(-1.0f)))) {
		vec2 uv = (vec2(place) + 0.5f) / params.size;
		float d = texelFetch(depth, place, 0).x;
		for (uint i = 0; i < params.count; i++) {
			if (d < spinners.depth[i].x || d > spinners.depth[i].y) {
				continue;
			}
			vec2 expected = derive_motion_vector(uv, d, spinners.to_previous[i]);
			float travel = length(expected * params.size);
			// Close to the axis a blade hardly moves. That part is fine without help.
			if (travel > 6.0f && length((v - expected) * params.size) < 2.5f + 0.02f * travel) {
				touch = 1.0f;
				break;
			}
		}
	}
	imageStore(mask, place, vec4(touch));
}

#else

layout(set = 0, binding = 0) uniform sampler2D mask;

// Also an edge of two pixels: because of antialiasing it's half blade.
bool at_leaf(ivec2 p_place) {
	vec2 mask_size = vec2(textureSize(mask, 0));
	vec2 middle = (floor((vec2(p_place) + 0.5f) * params.scale) + 0.5f) / mask_size;
	vec2 texel = 1.0f / mask_size;
	float sum = 0.0f;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			// Four points at once, at the corner between them. Together 6 by 6 points.
			sum += dot(textureGather(mask, middle + (vec2(x, y) * 2.0f - 0.5f) * texel), vec4(1.0f));
		}
	}
	return sum > 0.0f;
}

#endif

#ifdef STEP_SPACE

layout(set = 0, binding = 1) uniform sampler2D depth;
layout(set = 0, binding = 2) uniform sampler2D motion;
// Under a blade remains what was there one frame earlier: the ground or sky behind it.
layout(r32f, set = 0, binding = 3) uniform restrict writeonly image2D depth_without;
layout(rg16f, set = 0, binding = 4) uniform restrict writeonly image2D motion_without;

void main() {
	ivec2 place = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(vec2(place), params.size)) || (params.count > 0 && at_leaf(place))) {
		return;
	}
	imageStore(depth_without, place, vec4(texelFetch(depth, place, 0).x));
	imageStore(motion_without, place, vec4(texelFetch(motion, place, 0).xy, 0.0f, 0.0f));
}

#endif

#ifdef STEP_COLOR

layout(set = 0, binding = 1) uniform sampler2D motion_without;
layout(set = 0, binding = 2) uniform sampler2D previous_image;
#ifdef COLOR_16
layout(rgba16f, set = 0, binding = 3) uniform restrict writeonly image2D frame;
#else
layout(rgba8, set = 0, binding = 3) uniform restrict writeonly image2D frame;
#endif

void main() {
	ivec2 place = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(vec2(place), params.size)) || !at_leaf(place)) {
		return;
	}
	vec2 uv = (vec2(place) + 0.5f) / params.size;
	vec2 v = textureLod(motion_without, uv, 0.0f).xy;
	vec2 then = uv + v;
	if (any(lessThan(then, vec2(0.0f))) || any(greaterThan(then, vec2(1.0f)))) {
		then = uv;
	}
	imageStore(frame, place, textureLod(previous_image, then, 0.0f));
}

#endif

#ifdef STEP_HUD

layout(r16f, set = 0, binding = 1) uniform restrict writeonly image2D hud_mask;

void main() {
	ivec2 place = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(vec2(place), params.size)) || !at_leaf(place)) {
		return;
	}
	imageStore(hud_mask, place, vec4(1.0f));
}

#endif
