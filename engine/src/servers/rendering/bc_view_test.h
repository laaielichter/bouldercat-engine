/**************************************************************************/
/*  bc_view_test.h                                                        */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/math/plane.h"

#if defined(__x86_64__) && defined(__GNUC__) && !defined(REAL_T_IS_DOUBLE)
#define BC_VIEW_TEST_AVX2
#endif

// Looks at once whether a box is inside several groups of planes: those of the camera and those of every sun split.
//
// Calculates for each plane exactly what InstanceBounds::in_frustum() does, in the same order, so the answer is always the
// same. It only takes 8 planes at a time and never jumps. The engine is built for every PC, so whether the processor can
// do that (AVX2) is asked at the start. Without it, plane by plane with an early stop is faster, and pays() says no.
class BcViewTest {
	static constexpr uint32_t MAX_PLANES = 64;
	static constexpr uint32_t MAX_GROUPS = 8;

	float normal_x[MAX_PLANES];
	float normal_y[MAX_PLANES];
	float normal_z[MAX_PLANES];
	float distance[MAX_PLANES];
	int32_t side_x[MAX_PLANES];
	int32_t side_y[MAX_PLANES];
	int32_t side_z[MAX_PLANES];
	uint64_t groups[MAX_GROUPS] = {};
	uint32_t plane_count = 0;
	uint32_t group_count = 0;

public:
	static constexpr uint32_t BATCH = 64;

	static bool pays();

	void clear() {
		plane_count = 0;
		group_count = 0;
	}

	// Returns false when it doesn't fit. Don't use the test then.
	template <typename F>
	bool add(const F &p_frustum) {
		if (group_count == MAX_GROUPS || p_frustum.plane_count == 0 || plane_count + p_frustum.plane_count > MAX_PLANES) {
			return false;
		}
		uint64_t bits = 0;
		for (uint32_t i = 0; i < p_frustum.plane_count; i++) {
			const Plane &plane = p_frustum.planes_ptr[i];
			normal_x[plane_count] = plane.normal.x;
			normal_y[plane_count] = plane.normal.y;
			normal_z[plane_count] = plane.normal.z;
			distance[plane_count] = plane.d;
			side_x[plane_count] = p_frustum.plane_signs_ptr[i].signs[0];
			side_y[plane_count] = p_frustum.plane_signs_ptr[i].signs[1];
			side_z[plane_count] = p_frustum.plane_signs_ptr[i].signs[2];
			bits |= uint64_t(1) << plane_count;
			plane_count++;
		}
		groups[group_count++] = bits;
		return true;
	}

	// Call after the last add(). Fills up with planes that everything is inside of.
	void finish() {
		for (uint32_t i = plane_count; i % 8 != 0; i++) {
			normal_x[i] = normal_y[i] = normal_z[i] = 0.0f;
			distance[i] = 1.0f;
			side_x[i] = side_y[i] = side_z[i] = 0;
		}
	}

	// p_bounds: p_count boxes one after the other, 6 numbers each. r_inside: a bit per group for each box, in the order of
	// add(). 1 is inside. Only when pays().
	void look(const real_t *p_bounds, uint32_t p_count, uint8_t *r_inside) const;
};
