/**************************************************************************/
/*  bc_shadow_ground.h                                                    */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/math/aabb.h"
#include "core/math/plane.h"
#include "core/math/transform_3d.h"

// Less work for the sun shadow, with exactly the same image.
//
// Godot doesn't know where the ground is and lets every shadow go on forever. A tree close to the camera therefore takes
// part in all four shadow splits, although its shadow has long reached the ground before the farthest split begins.
// Godot also counts a split from the beginning of the previous one, while the shader only starts reading it at 90% of
// that limit (only for a sun without soft shadows; with soft shadows it does read from the beginning of the previous
// one).
//
// This looks per split at what is on screen, and how low that is. Only what can cast a shadow on it takes part. The
// split itself (place, size, sharpness) doesn't change.
//
// The same region goes to BcInstanceCulling, which looks at it per instance within a MultiMesh. A split is a square
// around the whole piece of view, so most of a forest in a far split stands next to the image. Switch "instance_shadow".
//
// Switch "shadow_ground". BOULDERCAT_SHADOW_LOG=1 writes down the counts.
class BcShadowGround {
public:
	static constexpr int RINGS = 4;
	static constexpr int MAX_PLANES = 32;

	// What can be read this time, per split. Searching everything on screen happens on several threads; each thread has its
	// own Lowest.
	struct Ring {
		bool counts = false;
		bool fog = false; // The fog reads in the air here too.
		real_t begin = 0; // Distance in front of the camera where the shader starts reading.
		real_t end = 0;
		real_t generous = 0;
		real_t sideways = 0; // The shader searches this far next to a point for a soft shadow.
		Vector3 corners[8];
	};

	struct Lowest {
		float y[RINGS] = { NOTHING, NOTHING, NOTHING, NOTHING };
		float everything = NOTHING; // Also of what lies beyond the farthest split.
		void clear() {
			everything = NOTHING;
			for (float &w : y) {
				w = NOTHING;
			}
		}
		void together(const Lowest &p_other) {
			everything = MIN(everything, p_other.everything);
			for (int i = 0; i < RINGS; i++) {
				y[i] = MIN(y[i], p_other.y[i]);
			}
		}
	};

	static constexpr float NOTHING = 1e30f;

	bool active = false;
	// Volumetric fog also reads the shadow in the air, where nothing is visible. Up to this distance in front of the camera
	// every split therefore just takes part. Unlike a surface, the fog only goes from one split to the next at the limit
	// itself.
	real_t fog_until = 0;
	Ring rings[RINGS];
	Plane region[RINGS][MAX_PLANES]; // Outcome of planes().
	int region_planes[RINGS] = {};
	Vector3 light; // Direction in which the light shines.
	Vector3 eye;
	Vector3 forward;

	static bool enabled();
	static bool per_instance();
	// Switch "shadow_clamp", can only be chosen at startup: repairs an error in Godot's soft shadows. A shadow of something
	// high that stands farther away partly disappeared close to the camera. Without this repair the shader reads arbitrary
	// places of the shadow map, and then leaving out an object there can change the image.
	static bool clamp();
	// Switch "shadow_short_blend" (default off), can only be chosen at startup: with soft shadows a split blends into the
	// next one over the last 20%, not over its whole length. For most pixels that's half the reads, fewer objects in the far
	// splits, and a slightly sharper shadow.
	static bool short_blend();
	// Switch "shadow_one_split", can only be chosen at startup: two splits blend over their whole length, so nearly every
	// pixel read two of them. With a temporal filter (DLSS, FSR 2, TAA) it reads one, chosen with the weight of the blend.
	// Over a few frames that's the same shadow for half the reads.
	static bool one_ring();
	void begin(const Vector3 &p_light, const Transform3D &p_camera);
	// p_generous: this many extra meters below the ground, for a split that also serves the next frame.
	void set_ring(int p_ring, const Transform3D &p_camera, real_t p_fov, real_t p_ratio, real_t p_begin, real_t p_last, real_t p_generous);

	// For everything on screen. p_limits: smallest x, y, z and then largest x, y, z.
	_ALWAYS_INLINE_ void see(const real_t *p_limits, Lowest &r_lowest) const {
		r_lowest.everything = MIN(r_lowest.everything, p_limits[1]);
		const Vector3 half((p_limits[3] - p_limits[0]) * 0.5f, (p_limits[4] - p_limits[1]) * 0.5f, (p_limits[5] - p_limits[2]) * 0.5f);
		const Vector3 middle(p_limits[0] + half.x, p_limits[1] + half.y, p_limits[2] + half.z);
		const real_t deep = forward.dot(middle - eye);
		const real_t radius = Math::abs(forward.x) * half.x + Math::abs(forward.y) * half.y + Math::abs(forward.z) * half.z;
		for (int i = 0; i < RINGS; i++) {
			if (deep + radius >= rings[i].begin && deep - radius <= rings[i].end && p_limits[1] < r_lowest.y[i]) {
				r_lowest.y[i] = p_limits[1];
			}
		}
	}

	// The planes within which something has to be to cast a shadow in this split on something on screen. p_highest: nothing
	// that casts a shadow is higher. Returns the count, or -1 if nothing is in this split.
	int planes(int p_ring, const Lowest &p_lowest, real_t p_highest, Plane *r_planes) const;

	static _ALWAYS_INLINE_ bool counts_for(const AABB &p_box_shape, const Plane *p_planes, int p_count) {
		const Vector3 half = p_box_shape.size * 0.5f;
		const Vector3 middle = p_box_shape.position + half;
		for (int i = 0; i < p_count; i++) {
			const Vector3 &n = p_planes[i].normal;
			if (n.dot(middle) - p_planes[i].d > Math::abs(n.x) * half.x + Math::abs(n.y) * half.y + Math::abs(n.z) * half.z) {
				return false;
			}
		}
		return true;
	}

	static bool measuring();
	void write(int p_ring, uint32_t p_before, uint32_t p_after, real_t p_lowest);
};
