#[compute]

#version 450

#VERSION_DEFINES

#include "motion_vector_inc.glsl"

// Motion per pixel, complete. The engine only writes what moves by itself to the velocity buffer (the rest is -1),
// Streamline also wants the motion caused by the camera.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D depth;
layout(set = 0, binding = 1) uniform sampler2D velocity;
layout(rg16f, set = 0, binding = 2) uniform restrict writeonly image2D motion;

layout(push_constant, std430) uniform Params {
	highp mat4 to_previous;
	vec2 size;
	uint pad[2];
}
params;

void main() {
	ivec2 place = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(vec2(place), params.size))) {
		return;
	}
	vec2 v = texelFetch(velocity, place, 0).xy;
	if (all(lessThanEqual(v, vec2(-1.0f)))) {
		vec2 uv = (vec2(place) + 0.5f) / params.size;
		v = derive_motion_vector(uv, texelFetch(depth, place, 0).x, params.to_previous);
	}
	imageStore(motion, place, vec4(v, 0.0f, 0.0f));
}
