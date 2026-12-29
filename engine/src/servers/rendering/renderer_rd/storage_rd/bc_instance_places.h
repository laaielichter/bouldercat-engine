/**************************************************************************/
/*  bc_instance_places.h                                                  */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/math/aabb.h"
#include "core/templates/local_vector.h"

// Where the instances of a MultiMesh are, as a small copy for the processor: per instance the origin, the scale and the
// height scale. It's only made for groups for which BcInstanceCulling asks for it. See MeshStorage::bc_multimesh_places().
struct BcInstancePlaces {
	enum State : uint8_t {
		CLEAR,
		REQUESTED, // On its way from the GPU.
		READY,
		UNUSABLE, // Contains something that isn't a normal position. Such a group is always drawn as a whole.
	};

	State state = CLEAR;
	bool desired = false; // Keep the copy up to date from now on.
	bool wants_transforms = false; // Also keep the whole transform of every instance.
	bool stale = false; // One or more instances were changed separately.
	bool upright = true; // The height axis of all instances points straight up.
	uint32_t version = 0;
	uint32_t count = 0;
	uint32_t first_zero = UINT32_MAX; // First instance with scale zero, which is a way to hide it.

	// Of the instances with a scale larger than zero.
	Vector3 foot_min;
	Vector3 foot_max;
	float scale_min = 0.0f;
	float scale_max = 0.0f;
	float height_min = 0.0f;
	float height_max = 0.0f;

	LocalVector<float> numbers;
	enum { PER_TRANSFORM = 9 };
	LocalVector<float> transforms; // Per instance three rows of three numbers, without the origin. Only with wants_transforms.

	const float *x() const { return numbers.ptr(); }
	const float *y() const { return numbers.ptr() + count; }
	const float *z() const { return numbers.ptr() + count * 2; }
	const float *scale() const { return numbers.ptr() + count * 3; }
	const float *height() const { return numbers.ptr() + count * 4; }

	void clear();
	void fill(const float *p_data, uint32_t p_count, uint32_t p_step);
};
