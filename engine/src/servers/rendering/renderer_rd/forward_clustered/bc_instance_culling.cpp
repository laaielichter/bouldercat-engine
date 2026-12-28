/**************************************************************************/
/*  bc_instance_culling.cpp                                               */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_instance_culling.h"

#include "core/config/bc_switch.h"
#include "core/math/projection.h"
#include "core/os/mutex.h"
#include "core/os/os.h"
#include "core/templates/hash_set.h"
#include "servers/rendering/rendering_server_globals.h"

#include <cstring>

static BcSwitch range_switch("instance_range", true);
static BcSwitch frustum_switch("instance_frustum", true);

// Only with Vulkan does INSTANCE_ID in the shader count from the first instance of the draw call that belongs to the group.
static bool _supported() {
	static const bool supported = OS::get_singleton()->get_current_rendering_driver_name() == "vulkan";
	return supported;
}

static struct {
	uint64_t triangles_before[2] = {};
	uint64_t triangles_after[2] = {};
	uint64_t pieces[2] = {};
	uint64_t usec = 0;
	bool measuring = false;
} tally_instances;

static Mutex problems_mutex;
static HashSet<String> problems;
static bool problems_changed = false;

void BcInstanceCulling::report_problem(const String &p_path, const String &p_problem) {
	MutexLock lock(problems_mutex);
	problems.insert((p_path.is_empty() ? String("(no path)") : p_path) + " (" + p_problem + ")");
	problems_changed = true;
}

bool BcInstanceCulling::enabled(const Rule &p_rule) {
	switch (p_rule.kind) {
		case Rule::NONE:
			return false;
		case Rule::STATIC:
			return frustum_switch.enabled() && _supported();
		case Rule::DECLARED:
			return range_switch.enabled() && _supported();
	}
	return false;
}

void BcInstanceCulling::refresh() {
	range_switch.refresh();
	frustum_switch.refresh();
}

String BcInstanceCulling::summary(uint32_t p_frames) {
	const uint32_t frames = MAX(p_frames, 1u);
	const double part = 1.0 / (frames * 1000000.0);
	String text = vformat("groups on screen: %.2f of %.2f million triangles in %d pieces, in the sun shadow: %.2f of %.2f million in %d pieces, %.3f ms on the processor",
			tally_instances.triangles_after[0] * part, tally_instances.triangles_before[0] * part, tally_instances.pieces[0] / frames,
			tally_instances.triangles_after[1] * part, tally_instances.triangles_before[1] * part, tally_instances.pieces[1] / frames,
			tally_instances.usec / 1000.0 / frames);
	tally_instances = {};
	tally_instances.measuring = true;
	MutexLock lock(problems_mutex);
	if (problems_changed) {
		problems_changed = false;
		text += "; drawn whole because of a declaration that can't be used:";
		for (const String &problem : problems) {
			text += " " + problem;
		}
	}
	return text;
}

////////////////////////////////////////////////////////////////////////////
// What the shader declares

static const char *const RANGE_BEGIN = "bc_range_begin";
static const char *const RANGE_END = "bc_range_end";
static const char *const VERTEX_MARGIN = "bc_vertex_margin";

void BcInstanceCulling::Rule::read(const String &p_code, const HashMap<StringName, ShaderLanguage::ShaderNode::Uniform> &p_uniforms, bool p_moves_vertices) {
	*this = Rule();

	bool declared = false;
	for (const char *name : { RANGE_BEGIN, RANGE_END, VERTEX_MARGIN }) {
		const ShaderLanguage::ShaderNode::Uniform *u = p_uniforms.getptr(name);
		if (u == nullptr) {
			continue;
		}
		if (u->scope != ShaderLanguage::ShaderNode::Uniform::SCOPE_LOCAL || u->type != ShaderLanguage::TYPE_FLOAT || u->array_size != 0) {
			problem = String(name) + " must be an ordinary \"uniform float\"";
			return;
		}
		declared = true;
	}

	// Then the origin of an instance says little about where it ends up.
	if (p_code.contains("skip_vertex_transform") || p_code.contains("world_vertex_coords")) {
		if (declared) {
			problem = "not possible together with skip_vertex_transform or world_vertex_coords";
		}
		return;
	}

	bounded = !p_moves_vertices || p_uniforms.has(VERTEX_MARGIN);
	if (declared) {
		kind = DECLARED;
	} else if (!p_moves_vertices) {
		kind = STATIC;
	}
}

static float _number(const char *p_name, float p_otherwise, const HashMap<StringName, Variant> &p_values, const HashMap<StringName, ShaderLanguage::ShaderNode::Uniform> &p_uniforms) {
	const ShaderLanguage::ShaderNode::Uniform *u = p_uniforms.getptr(p_name);
	if (u == nullptr) {
		return p_otherwise;
	}
	const Variant *value = p_values.getptr(p_name);
	if (value != nullptr && value->is_num()) {
		return float(double(*value));
	}
	if (value != nullptr && value->get_type() != Variant::NIL) {
		return NAN; // Not a number: nothing can be said about it.
	}
	return u->default_value.is_empty() ? 0.0f : u->default_value[0].real;
}

void BcInstanceCulling::Range::read(const Rule &p_rule, const HashMap<StringName, Variant> &p_values, const HashMap<StringName, ShaderLanguage::ShaderNode::Uniform> &p_uniforms) {
	*this = Range();
	if (p_rule.kind != Rule::DECLARED) {
		return;
	}
	begin = _number(RANGE_BEGIN, 0.0f, p_values, p_uniforms);
	end = _number(RANGE_END, Math::INF, p_values, p_uniforms);
	margin = _number(VERTEX_MARGIN, 0.0f, p_values, p_uniforms);
}

////////////////////////////////////////////////////////////////////////////
// Choosing

BcInstanceCulling::View::View(const Transform3D &p_eye, const Transform3D &p_main_camera, const Projection &p_projection, bool p_has_sides, bool p_shadow) :
		eye(p_eye.origin), main_camera(p_main_camera.origin), shadow(p_shadow) {
	if (!p_has_sides) {
		return;
	}
	const Vector<Plane> planes = p_projection.get_projection_planes(p_eye);
	if (planes.size() == 6) {
		// Only sideways. Whatever is in front of the image of the sun is flattened onto it and does count.
		const Plane sideways[4] = { planes[Projection::PLANE_LEFT], planes[Projection::PLANE_TOP], planes[Projection::PLANE_RIGHT], planes[Projection::PLANE_BOTTOM] };
		add(sideways, 4);
	}
}

void BcInstanceCulling::View::add(const Plane *p_sides, int p_count) {
	for (int i = 0; i < p_count && count_sides < MAX_SIDES; i++) {
		if (p_sides[i].is_finite()) {
			sides[count_sides++] = p_sides[i];
		}
	}
}

// Without branches on purpose: then the processor does up to 16 at a time.
static void _outside_side(uint8_t *__restrict r_gone, uint32_t p_count, const float *__restrict p_x, const float *__restrict p_y, const float *__restrict p_z, const float *__restrict p_radius, const float *__restrict p_middle, Vector3 p_direction, float p_limit, float p_radius_scale, float p_radius_plus, float p_middle_scale) {
	const float rx = p_direction.x;
	const float ry = p_direction.y;
	const float rz = p_direction.z;
	const float limit = p_limit + p_radius_plus;
	const float middle = p_middle_scale * ry;
	for (uint32_t i = 0; i < p_count; i++) {
		const float past = rx * p_x[i] + ry * p_y[i] + rz * p_z[i] + middle * p_middle[i] - p_radius_scale * p_radius[i];
		r_gone[i] |= uint8_t(past > limit);
	}
}

static void _outside_distance(uint8_t *__restrict r_gone, uint32_t p_count, const float *__restrict p_x, const float *__restrict p_y, const float *__restrict p_z, Vector3 p_eye, float p_from, float p_until) {
	const float ox = p_eye.x;
	const float oy = p_eye.y;
	const float oz = p_eye.z;
	for (uint32_t i = 0; i < p_count; i++) {
		const float dx = p_x[i] - ox;
		const float dy = p_y[i] - oy;
		const float dz = p_z[i] - oz;
		const float d = dx * dx + dy * dy + dz * dz;
		r_gone[i] |= uint8_t(d < p_from) | uint8_t(d > p_until);
	}
}

static void _hidden(uint8_t *__restrict r_gone, uint32_t p_count, const float *__restrict p_scale) {
	for (uint32_t i = 0; i < p_count; i++) {
		r_gone[i] |= uint8_t(p_scale[i] == 0.0f);
	}
}

uint32_t BcInstanceCulling::choose(const View &p_view, const Group &p_group, const Rule &p_rule, const Range &p_range, List &r_list) {
	const BcInstancePlaces &places = *p_group.places;
	const uint32_t count = p_group.count;
	if (count > places.count || r_list.choices.size() >= MAX_CHOICES) {
		return 0;
	}
	const uint64_t begin = tally_instances.measuring ? OS::get_singleton()->get_ticks_usec() : 0;

	// Everything in the coordinates of the group itself, so the group may be rotated but not scaled.
	const Transform3D &place = p_group.place;
	const Vector3 columns[3] = { place.basis.get_column(0), place.basis.get_column(1), place.basis.get_column(2) };
	for (int i = 0; i < 3; i++) {
		if (!(Math::abs(columns[i].length_squared() - 1.0f) < 0.0002f) || !(Math::abs(columns[i].dot(columns[(i + 1) % 3])) < 0.0001f)) {
			return 0;
		}
	}
	const auto to_group = [&](const Vector3 &p_direction) {
		return Vector3(columns[0].dot(p_direction), columns[1].dot(p_direction), columns[2].dot(p_direction));
	};

	// From which to which distance. The slack makes up for rounding differences with the GPU. Written so that a value that
	// isn't a number leaves nothing out.
	constexpr float SLACK = 0.5f;
	const float range_begin = p_range.begin > SLACK ? p_range.begin - SLACK : 0.0f;
	const float range_end = p_range.end >= 0.0f ? p_range.end + SLACK : Math::INF;
	const Vector3 eye_group = to_group(p_view.main_camera - place.origin);

	// How far does an instance reach, from a point on its height axis?
	float middle = 0.0f; // Height of that point, times the height scale.
	float radius_scale = 0.0f;
	float radius_plus = 0.1f + p_range.margin;
	{
		Vector3 half = p_group.bounds.size * 0.5f;
		const Vector3 center = p_group.bounds.position + half;
		half.x += Math::abs(center.x);
		half.z += Math::abs(center.z);
		if (places.upright) {
			middle = center.y;
		} else {
			half.y += Math::abs(center.y);
		}
		radius_scale = half.length() * 1.001f;
	}
	const bool choose_sides = p_rule.bounded && p_range.margin >= 0.0f && Math::is_finite(p_range.margin) && Math::is_finite(radius_scale);

	// First the whole group at once.
	const Vector3 foot_min = places.foot_min;
	const Vector3 foot_max = places.foot_max;
	const Vector3 nearest = eye_group.clamp(foot_min, foot_max);
	const Vector3 farthest((eye_group.x - foot_min.x > foot_max.x - eye_group.x) ? foot_min.x : foot_max.x,
			(eye_group.y - foot_min.y > foot_max.y - eye_group.y) ? foot_min.y : foot_max.y,
			(eye_group.z - foot_min.z > foot_max.z - eye_group.z) ? foot_min.z : foot_max.z);
	const float distance_min = eye_group.distance_to(nearest);
	const float distance_max = eye_group.distance_to(farthest);
	bool nothing = places.first_zero == 0 && places.scale_max == 0.0f;
	nothing = nothing || distance_max < range_begin || distance_min > range_end;
	const bool choose_distance = distance_min < range_begin || distance_max > range_end;
	const bool choose_hidden = places.first_zero < count;

	Vector3 directions[View::MAX_SIDES];
	float limits[View::MAX_SIDES];
	uint32_t sides = 0;
	if (choose_sides && p_view.count_sides > 0 && !nothing) {
		if (!p_view.shadow) {
			// Temporal upscalers shift the image by up to half a pixel. Far away that is a part of an instance.
			const Vector3 eye_real = to_group(p_view.eye - place.origin);
			radius_plus += 0.002f * (eye_real.distance_to((foot_min + foot_max) * 0.5f) + (foot_max - foot_min).length() * 0.5f);
		}
		const float radius_max = radius_scale * places.scale_max + radius_plus;
		for (uint32_t i = 0; i < p_view.count_sides; i++) {
			const Plane &side = p_view.sides[i];
			const Vector3 direction = to_group(side.normal);
			const float limit = side.d - side.normal.dot(place.origin);
			// How far does the group stick out, at most and at least?
			const float up_a = direction.y * middle * places.height_min;
			const float up_b = direction.y * middle * places.height_max;
			float at_most = MAX(up_a, up_b) - limit;
			float at_least = MIN(up_a, up_b) - limit;
			for (int axis = 0; axis < 3; axis++) {
				const float a = direction[axis] * foot_min[axis];
				const float b = direction[axis] * foot_max[axis];
				at_most += MAX(a, b);
				at_least += MIN(a, b);
			}
			if (at_least > radius_max) {
				nothing = true;
				break;
			}
			if (at_most > radius_plus + radius_scale * places.scale_min) {
				directions[sides] = direction;
				limits[sides] = limit;
				sides++;
			}
		}
	}

	uint32_t outcome = 0;
	uint64_t remaining = count;
	if (nothing) {
		r_list.choices.push_back({ r_list.pieces.size(), 0 });
		outcome = r_list.choices.size();
		remaining = 0;
	} else if (choose_distance || choose_hidden || sides > 0) {
		static thread_local LocalVector<uint8_t> gone;
		if (gone.size() < count + 1) {
			gone.resize(count + 1);
		}
		uint8_t *w = gone.ptr();
		memset(w, 0, count);
		if (choose_hidden) {
			_hidden(w, count, places.scale());
		}
		if (choose_distance) {
			_outside_distance(w, count, places.x(), places.y(), places.z(), eye_group, range_begin * range_begin, range_end * range_end);
		}
		for (uint32_t i = 0; i < sides; i++) {
			_outside_side(w, count, places.x(), places.y(), places.z(), places.scale(), places.height(), directions[i], limits[i], radius_scale, radius_plus, middle);
		}

		// Another piece has a cost too. So a few light instances that can't be seen may come along.
		const uint32_t gap = 300 / MAX(p_group.triangles, 1u);
		const uint32_t first_piece = r_list.pieces.size();
		remaining = 0;
		uint32_t i = 0;
		while (i < count) {
			const void *next = memchr(w + i, 0, count - i);
			if (next == nullptr) {
				break;
			}
			const uint32_t first = uint32_t(static_cast<const uint8_t *>(next) - w);
			const void *finish = memchr(w + first, 1, count - first);
			const uint32_t past = finish != nullptr ? uint32_t(static_cast<const uint8_t *>(finish) - w) : count;
			if (r_list.pieces.size() > first_piece) {
				Piece &previous = r_list.pieces[r_list.pieces.size() - 1];
				if (first - (previous.first + previous.count) <= gap) {
					remaining += past - (previous.first + previous.count);
					previous.count = past - previous.first;
					i = past;
					continue;
				}
			}
			r_list.pieces.push_back({ first, past - first });
			remaining += past - first;
			i = past;
		}
		if (remaining < count) {
			r_list.choices.push_back({ first_piece, r_list.pieces.size() - first_piece });
			outcome = r_list.choices.size();
		} else {
			r_list.pieces.resize(first_piece);
		}
	}

	if (tally_instances.measuring) {
		const int kind = p_view.shadow ? 1 : 0;
		tally_instances.triangles_before[kind] += uint64_t(count) * p_group.triangles;
		tally_instances.triangles_after[kind] += remaining * p_group.triangles;
		tally_instances.pieces[kind] += outcome == 0 ? 1 : r_list.choices[outcome - 1].pieces;
		tally_instances.usec += OS::get_singleton()->get_ticks_usec() - begin;
	}
	return outcome;
}

bool BcInstanceCulling::instance_box(const Group &p_group, const Rule &p_rule, const Range &p_range, Box &r_box) {
	if (p_rule.kind == Rule::NONE || !p_rule.bounded || !(p_range.margin >= 0.0f)) {
		return false;
	}
	// The same space as in choose(), but separate for the sides and for up and down.
	const Vector3 half = p_group.bounds.size * 0.5f;
	const Vector3 center = p_group.bounds.position + half;
	r_box.sideways = Vector2(half.x + Math::abs(center.x), half.z + Math::abs(center.z)).length();
	if (p_group.places->upright) {
		r_box.middle = center.y;
		r_box.up = half.y;
	} else {
		r_box.middle = 0.0f;
		r_box.sideways = r_box.up = Vector2(r_box.sideways, half.y + Math::abs(center.y)).length();
	}
	r_box.sideways *= 1.001f;
	r_box.up *= 1.001f;
	r_box.plus = 0.1f + p_range.margin;
	return Math::is_finite(r_box.sideways) && Math::is_finite(r_box.up) && Math::is_finite(r_box.plus);
}
