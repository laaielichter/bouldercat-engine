/**************************************************************************/
/*  bc_instance_culling.h                                                 */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/math/plane.h"
#include "core/math/transform_3d.h"
#include "core/templates/hash_map.h"
#include "core/templates/local_vector.h"
#include "servers/rendering/renderer_rd/storage_rd/bc_instance_places.h"
#include "servers/rendering/shader_language.h"

struct Projection;

// Draws only the instances of a MultiMesh that can be seen, with exactly the same image.
//
// Godot draws a MultiMesh as a whole or not at all. When it covers a large area, most of its instances are next to the
// screen. And when a shader shows an instance at certain distances only (levels of detail within one MultiMesh, for example
// a near and a far shape of the same tree), it does that by folding the instance into a point. Neither can be seen, but the
// GPU still processes every vertex, in every pass and for every split of the sun shadow.
//
// This class looks at each instance on the processor and only passes on the parts of the group that remain. The limits are
// generous: when in doubt an instance is drawn and the shader decides, as before.
//
// What it may leave out follows from the shader:
// - A shader that doesn't move vertices: whatever is off screen. Nothing has to be declared, this includes most materials.
// - "uniform float bc_vertex_margin": a promise that vertex() moves no vertex further than this many meters. Then the same
//   goes for a shader that does move vertices, for example in the wind.
// - "uniform float bc_range_begin" and/or "bc_range_end": a promise that an instance draws nothing when the distance between
//   its origin and the main camera is less than begin, or more than end. Meters, also in the shadow passes the distance to
//   the main camera (MAIN_CAM_INV_VIEW_MATRIX), not to the light. Works with and without bc_vertex_margin.
// These must be ordinary material uniforms, not "global" or "instance". See docs/engine/instance-culling.md.
//
// Switches: "instance_range" (whatever declares a range or a margin) and "instance_frustum" (all other groups).
class BcInstanceCulling {
public:
	// What the shader does with a whole instance. Belongs to the shader.
	struct Rule {
		enum Kind : uint8_t {
			NONE, // Unknown: always draw the whole group.
			STATIC, // Moves nothing and declares nothing.
			DECLARED, // Has at least one of the uniforms above.
		};
		Kind kind = NONE;
		bool bounded = false; // Known how far vertices can move, so what is off screen may be left out.
		String problem; // Why a declaration can't be used. Ends up in the --gpu-profile summary.

		void read(const String &p_code, const HashMap<StringName, ShaderLanguage::ShaderNode::Uniform> &p_uniforms, bool p_moves_vertices);
	};

	// The numbers of one material that the rule needs.
	struct Range {
		float begin = 0.0f;
		float end = Math::INF;
		float margin = 0.0f;

		void read(const Rule &p_rule, const HashMap<StringName, Variant> &p_values, const HashMap<StringName, ShaderLanguage::ShaderNode::Uniform> &p_uniforms);
	};

	// Where this pass looks from.
	struct View {
		Vector3 eye;
		Vector3 main_camera;
		enum { MAX_SIDES = 40 };
		Plane sides[MAX_SIDES]; // Whatever is outside of these is not needed.
		uint32_t count_sides = 0;
		bool shadow = false;

		View(const Transform3D &p_eye, const Transform3D &p_main_camera, const Projection &p_projection, bool p_has_sides, bool p_shadow);
		void add(const Plane *p_sides, int p_count);
	};

	struct Piece {
		uint32_t first;
		uint32_t count;
	};
	struct Choice {
		uint32_t first_piece;
		uint32_t pieces; // 0: nothing to see.
	};
	enum { MAX_CHOICES = (1 << 18) - 1 };

	struct List {
		LocalVector<Choice> choices;
		LocalVector<Piece> pieces;

		void clear() {
			choices.clear();
			pieces.clear();
		}
	};

	struct Group {
		const BcInstancePlaces *places = nullptr;
		Transform3D place;
		AABB bounds; // Of the mesh.
		uint32_t count = 0;
		uint32_t triangles = 0; // Per instance.
	};

	static bool enabled(const Rule &p_rule);
	static bool worth_it(uint32_t p_triangles, uint32_t p_count) { return uint64_t(p_triangles) * p_count >= 1500; }

	// Returns the number of the choice + 1, or 0 to draw the whole group as usual.
	static uint32_t choose(const View &p_view, const Group &p_group, const Rule &p_rule, const Range &p_range, List &r_list);

	static void refresh();

	// For BcHidden: how large is the box around each instance, in the measures of the group? Generous, like in choose(). For
	// instance i the middle is at place(i) + (0, middle * height(i), 0), and it reaches sideways * scale(i) + plus and
	// up * scale(i) + plus. False if it isn't known how far the shader moves vertices.
	struct Box {
		float middle = 0.0f;
		float sideways = 0.0f;
		float up = 0.0f;
		float plus = 0.0f;
	};
	static bool instance_box(const Group &p_group, const Rule &p_rule, const Range &p_range, Box &r_box);

	// For --gpu-profile.
	static String summary(uint32_t p_frames);

	static void report_problem(const String &p_path, const String &p_problem);
};
