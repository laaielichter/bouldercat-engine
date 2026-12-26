#[compute]

#version 450

#VERSION_DEFINES

// How opaque is the HUD at each place? Final image = HUD + (1 - coverage) * image without HUD.
//
// The 2D layer draws straight onto the image, so the coverage isn't available and is calculated back from the
// difference:
// - The lower bound follows from the place itself: how opaque does black or white have to be to make this difference.
// For a black vignette and white text that is the right value at once.
// - How much of the pattern of the image still comes through follows from the neighbors. A closed panel lets nothing
// through.
// A fixed mask (HUD or no HUD) would see layers that fill the screen, such as a vignette, completely as HUD, and those
// places wouldn't get smooth generated frames.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D without_hud;
layout(set = 0, binding = 1) uniform sampler2D with_hud;
layout(r16f, set = 0, binding = 2) uniform restrict writeonly image2D mask;

layout(push_constant, std430) uniform Params {
	vec2 size;
	float threshold;
	float pad;
}
params;

void main() {
	ivec2 place = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(vec2(place), params.size))) {
		return;
	}
	vec3 without = texelFetch(without_hud, place, 0).rgb;
	vec3 combined = texelFetch(with_hud, place, 0).rgb;
	vec3 d = abs(without - combined);
	if (max(d.r, max(d.g, d.b)) <= params.threshold) {
		imageStore(mask, place, vec4(0.0f));
		return;
	}

	vec3 lower_bound = mix((combined - without) / max(vec3(1.0f) - without, vec3(0.004f)), (without - combined) / max(without, vec3(0.004f)), lessThan(combined, without));
	float coverage = max(lower_bound.r, max(lower_bound.g, lower_bound.b));

	ivec2 last = ivec2(params.size) - 1;
	vec3 sum_z = vec3(0.0f);
	vec3 sum_m = vec3(0.0f);
	vec3 sum_zz = vec3(0.0f);
	vec3 sum_zm = vec3(0.0f);
	vec3 sum_mm = vec3(0.0f);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 q = clamp(place + ivec2(x, y) * 2, ivec2(0), last);
			vec3 z = texelFetch(without_hud, q, 0).rgb;
			vec3 m = texelFetch(with_hud, q, 0).rgb;
			sum_z += z;
			sum_m += m;
			sum_zz += z * z;
			sum_zm += z * m;
			sum_mm += m * m;
		}
	}
	const vec3 one = vec3(1.0f);
	float var_z = dot(sum_zz - sum_z * sum_z / 9.0f, one);
	float cov = dot(sum_zm - sum_z * sum_m / 9.0f, one);
	float var_m = dot(sum_mm - sum_m * sum_m / 9.0f, one);
	// Only if the image has enough pattern here (rounding to 8 bits gives about 0.00004).
	if (var_z > 0.0004f) {
		float door = clamp(cov / var_z, 0.0f, 1.0f);
		// If "everything equally covered" doesn't match the neighbors, this is the edge of a symbol or line.
		float rest = max(var_m - cov * cov / var_z, 0.0f);
		coverage = max(coverage, rest > 0.02f + 0.2f * var_z ? 1.0f : 1.0f - door);
	} else if (var_m > 0.01f) {
		coverage = 1.0f; // Flat image with a symbol on it.
	}
	imageStore(mask, place, vec4(clamp(coverage, 0.0f, 1.0f)));
}
