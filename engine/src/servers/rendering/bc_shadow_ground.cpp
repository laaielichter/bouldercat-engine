/**************************************************************************/
/*  bc_shadow_ground.cpp                                                  */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_shadow_ground.h"

#include "core/config/bc_switch.h"
#include "core/math/projection.h"
#include "core/os/os.h"
#include "core/string/print_string.h"
#include "core/variant/variant.h"

// Below the lowest point on screen. Also covers waves and grass that move slightly outside their box.
static constexpr real_t BELOW_GROUND = 5.0;

bool BcShadowGround::enabled() {
	static BcSwitch setting("shadow_ground", true);
	setting.refresh();
	return setting.enabled();
}

bool BcShadowGround::per_instance() {
	static BcSwitch setting("instance_shadow", true);
	setting.refresh();
	return setting.enabled();
}

bool BcShadowGround::clamp() {
	static const bool state = BcSwitch("shadow_clamp", true).enabled();
	return state;
}

bool BcShadowGround::short_blend() {
	static const bool state = BcSwitch("shadow_short_blend", false).enabled();
	return state;
}

bool BcShadowGround::one_ring() {
	static const bool state = BcSwitch("shadow_one_split", true).enabled();
	return state;
}

void BcShadowGround::begin(const Vector3 &p_light, const Transform3D &p_camera) {
	active = true;
	light = p_light.normalized();
	eye = p_camera.origin;
	forward = -p_camera.basis.get_column(Vector3::AXIS_Z).normalized();
	for (Ring &ring : rings) {
		ring.counts = false;
		ring.fog = false;
		ring.begin = NOTHING;
		ring.end = -NOTHING;
	}
	for (int &count : region_planes) {
		count = 0;
	}
}

void BcShadowGround::set_ring(int p_ring, const Transform3D &p_camera, real_t p_fov, real_t p_ratio, real_t p_begin, real_t p_last, real_t p_generous) {
	Ring &ring = rings[p_ring];
	Projection look;
	look.set_perspective(p_fov, p_ratio, p_begin, p_last, true);
	if (!look.get_endpoints(p_camera, ring.corners)) {
		active = false; // Then the engine's own selection does it alone.
		return;
	}
	ring.begin = p_ring == 0 ? 0 : p_begin;
	ring.end = p_last;
	ring.generous = p_generous;
	ring.sideways = 0;
	ring.counts = true;
}

int BcShadowGround::planes(int p_ring, const Lowest &p_lowest, real_t p_highest, Plane *r_planes) const {
	const Ring &ring = rings[p_ring];
	real_t below;
	if (ring.fog) {
		// The fog is read between the camera and what is visible, and then blurred over three cells. That stays above this
		// height too: 64 cells over the height of the image.
		below = MIN(real_t(p_lowest.everything), eye.y) - BELOW_GROUND - ring.generous - ring.end * 0.15;
	} else if (p_lowest.y[p_ring] >= NOTHING) {
		return -1;
	} else {
		below = p_lowest.y[p_ring] - BELOW_GROUND - ring.generous;
	}
	// A point higher than everything that casts a shadow is always lit.
	const real_t slack = 0.5 + ring.end * 0.005;
	const real_t top = light.y < 0 ? p_highest + slack + ring.sideways : real_t(NOTHING);

	// The piece of view of this split, cut at those two heights. An intersection of two arbitrary corners always lies inside
	// it, so the order of the corners doesn't matter.
	constexpr int MAX_VERTICES = 8 + 2 * 16;
	Vector3 vertices[MAX_VERTICES];
	int count = 0;
	for (int i = 0; i < 8; i++) {
		if (ring.corners[i].y >= below && ring.corners[i].y <= top) {
			vertices[count++] = ring.corners[i];
		}
		for (int j = i + 1; j < 8; j++) {
			for (const real_t height : { below, top }) {
				const real_t a = ring.corners[i].y - height;
				const real_t b = ring.corners[j].y - height;
				if ((a >= 0) != (b >= 0)) {
					vertices[count++] = ring.corners[i].lerp(ring.corners[j], a / (a - b));
				}
			}
		}
	}
	if (count == 0) {
		return -1;
	}

	// Only the sides, seen from the sun. What stands behind this piece of view casts no shadow on it, but still counts
	// slightly: the shader reads the shadow map between four texels, and mixes the depth of something in front and something
	// behind.
	int n = 0;

	// Sideways: the outline of that piece of view, seen from the sun. Calculated from the camera, because world positions
	// are coarse far from the center.
	const Vector3 u = (Math::abs(light.y) < 0.99 ? light.cross(Vector3(0, 1, 0)) : light.cross(Vector3(1, 0, 0))).normalized();
	const Vector3 v = light.cross(u);
	Vector2 flat_points[MAX_VERTICES];
	for (int i = 0; i < count; i++) {
		const Vector3 p = vertices[i] - eye;
		flat_points[i] = Vector2(p.dot(u), p.dot(v));
	}
	SortArray<Vector2> sort;
	sort.sort(flat_points, count);
	Vector2 rand[2 * MAX_VERTICES + 2];
	int k = 0;
	for (int round = 0; round < 2; round++) {
		const int fixed = k + 1;
		for (int i = 0; i < count; i++) {
			const Vector2 &p = flat_points[round == 0 ? i : count - 1 - i];
			while (k > fixed && (rand[k - 1] - rand[k - 2]).cross(p - rand[k - 2]) <= 0) {
				k--;
			}
			rand[k++] = p;
		}
		k--; // The last point is the first of the next round.
	}

	const real_t space = slack + ring.sideways;
	for (int i = 0; i < k && n < MAX_PLANES; i++) {
		const Vector2 a = rand[i];
		const Vector2 round_up = rand[(i + 1) % k] - a;
		const real_t length = round_up.length();
		if (length < 0.01) {
			continue; // One plane less keeps a bit too much at most.
		}
		const Vector2 outside(round_up.y / length, -round_up.x / length);
		const Vector3 normal_case = u * outside.x + v * outside.y;
		r_planes[n++] = Plane(normal_case, normal_case.dot(eye) + outside.dot(a) + space);
	}
	return n;
}

bool BcShadowGround::measuring() {
	static const bool state = OS::get_singleton()->get_environment("BOULDERCAT_SHADOW_LOG") == "1";
	return state;
}

void BcShadowGround::write(int p_ring, uint32_t p_before, uint32_t p_after, real_t p_lowest) {
	static uint32_t turn[RINGS] = {};
	if (turn[p_ring]++ % 120 == 0) {
		print_line(vformat("BCSHADOW split %d: %d objects, without ground %d, lowest on screen %.1f m, camera %.1f m", p_ring, p_after, p_before, p_lowest, eye.y));
	}
}
