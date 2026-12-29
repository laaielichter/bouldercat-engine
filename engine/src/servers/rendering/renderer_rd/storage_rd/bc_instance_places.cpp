/**************************************************************************/
/*  bc_instance_places.cpp                                                */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_instance_places.h"

void BcInstancePlaces::clear() {
	state = CLEAR;
	stale = false;
	count = 0;
	version++;
	numbers.reset();
	transforms.reset();
}

void BcInstancePlaces::fill(const float *p_data, uint32_t p_count, uint32_t p_step) {
	count = p_count;
	stale = false;
	state = READY;
	upright = true;
	first_zero = UINT32_MAX;
	numbers.resize(p_count * 5);
	transforms.resize(wants_transforms ? p_count * PER_TRANSFORM : 0);

	float *w_x = numbers.ptr();
	float *w_y = w_x + p_count;
	float *w_z = w_y + p_count;
	float *w_scale = w_z + p_count;
	float *w_height = w_scale + p_count;

	bool first = true;
	for (uint32_t i = 0; i < p_count; i++) {
		// Three rows of four numbers.
		const float *r = p_data + size_t(i) * p_step;
		const float axis_x = r[0] * r[0] + r[4] * r[4] + r[8] * r[8];
		const float axis_y = r[1] * r[1] + r[5] * r[5] + r[9] * r[9];
		const float axis_z = r[2] * r[2] + r[6] * r[6] + r[10] * r[10];
		// The three axes don't have to be perpendicular. The length of all of them together is never too small.
		const float largest = MAX(axis_x, MAX(axis_y, axis_z));
		const float slanted = Math::abs(r[0] * r[1] + r[4] * r[5] + r[8] * r[9]) + Math::abs(r[0] * r[2] + r[4] * r[6] + r[8] * r[10]) + Math::abs(r[1] * r[2] + r[5] * r[6] + r[9] * r[10]);
		const float scale = slanted > largest * 0.001f ? Math::sqrt(axis_x + axis_y + axis_z) : Math::sqrt(largest) * 1.002f;
		const float height = Math::sqrt(axis_y);

		if (!Math::is_finite(scale) || !Math::is_finite(r[3]) || !Math::is_finite(r[7]) || !Math::is_finite(r[11]) || scale > 1.0e6f) {
			numbers.reset();
			transforms.reset();
			count = 0;
			state = UNUSABLE;
			return;
		}

		if (wants_transforms) {
			for (int j = 0; j < PER_TRANSFORM; j++) {
				transforms[i * PER_TRANSFORM + j] = r[j / 3 * 4 + j % 3];
			}
		}
		w_x[i] = r[3];
		w_y[i] = r[7];
		w_z[i] = r[11];
		w_scale[i] = scale;
		w_height[i] = height;

		if (scale == 0.0f) {
			first_zero = MIN(first_zero, i);
			continue;
		}
		if (r[5] <= 0.0f || Math::abs(r[1]) + Math::abs(r[9]) > r[5] * 0.01f) {
			upright = false;
		}
		const Vector3 foot(r[3], r[7], r[11]);
		if (first) {
			first = false;
			foot_min = foot;
			foot_max = foot;
			scale_min = scale;
			scale_max = scale;
			height_min = height;
			height_max = height;
		} else {
			foot_min = foot_min.min(foot);
			foot_max = foot_max.max(foot);
			scale_min = MIN(scale_min, scale);
			scale_max = MAX(scale_max, scale);
			height_min = MIN(height_min, height);
			height_max = MAX(height_max, height);
		}
	}

	if (first) {
		// Everything is hidden.
		foot_min = Vector3();
		foot_max = Vector3();
		scale_min = 0.0f;
		scale_max = 0.0f;
		height_min = 0.0f;
		height_max = 0.0f;
	}
}
