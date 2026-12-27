/**************************************************************************/
/*  bc_hidden.h                                                           */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/math/projection.h"
#include "core/math/transform_3d.h"
#include "core/object/ref_counted.h"
#include "core/templates/local_vector.h"
#include "servers/rendering/renderer_rd/shaders/effects/bc_depth_pyramid.glsl.gen.h"
#include "servers/rendering/renderer_rd/shaders/effects/bc_hidden.glsl.gen.h"
#include "servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.h"

// Skips what is completely hidden behind something else: a tree behind a hill, a street behind a tall building.
//
// Godot only leaves out what is off screen. Something on screen but covered goes through the GPU with all of its triangles,
// and is only dropped pixel by pixel. Here the GPU looks first. From the depth of the image it makes a pyramid: the farthest
// point of each tile. If the nearest point of the box around an item isn't in front of that in any tile, nothing of the item
// can be seen and its draw call gets a count of 0.
//
// Color and motion are tested against the depth of the same frame. So nothing can appear a frame late: when even one point
// of an item is visible, that point itself is in the depth, and it's never in front of its own box.
//
// The depth pass itself goes in two rounds (switch "hidden_depth"). First what was visible according to the previous frame.
// Then the pyramid, and after that everything that isn't hidden behind it. So the depth is complete too.
//
// Boxes are always generous. When in doubt (unknown shape, skeleton, particles, a shader that moves vertices without saying
// how far) an object stays out of this and is drawn as usual.
//
// Switches: "hidden" (everything) and "hidden_depth". See docs/engine/hidden-objects.md.
class BcHidden {
public:
	// The same as in bc_hidden.glsl.
	struct Item {
		float middle[3]; // From the camera, in meters.
		float half[3];
		uint32_t first; // Instance.
		uint32_t count;
		uint32_t shape;
		uint32_t kind;
	};
	enum Kind {
		IN_GROUP,
		SEPARATE,
		KINDS,
	};
	struct Run {
		uint32_t first;
		uint32_t count;
	};
	enum Pass {
		PASS_OPAQUE,
		PASS_MOTION,
		PASS_SHADOW,
		PASSES,
	};
	enum { MAX_ITEMS = 1 << 17 };
	enum { MIN_TRIANGLES = 200 }; // Anything lighter isn't worth its own draw call.
	enum { STRIDE = 5 * sizeof(uint32_t) };

private:
	struct Shape {
		uint32_t indices_color;
		uint32_t indices_depth;
	};
	enum { LAYERS = 7 };
	enum { STEP_IMAGE, STEP_LAYERS, STEPS };
	enum { BANDS = 8 }; // Parts of groups are also counted by distance; bc_hidden.glsl has the same limits.
	static constexpr int BAND_LIMITS[BANDS - 1] = { 25, 50, 100, 200, 400, 800, 1600 };
	enum { COUNTERS = 6 * KINDS + 2 * BANDS };

	class Previous : public RenderBufferCustomDataRD {
		GDCLASS(Previous, RenderBufferCustomDataRD);

	public:
		bool valid = false;
		Projection to_image;
		Vector3 eye;

		virtual void configure(RenderSceneBuffersRD *p_render_buffers) override { valid = false; }
		virtual void free_data() override { valid = false; }
	};

	BcDepthPyramidShaderRD pyramid_shader;
	RID pyramid_version;
	RID pyramid_pipelines[STEPS];
	BcHiddenShaderRD test_shader;
	RID test_version;
	RID test_pipeline;

	RID item_buffer;
	RID shape_buffer;
	RID color_buffer;
	RID depth_buffer;
	RID late_depth_buffer;
	RID tally_buffer;
	uint32_t capacity = 0;
	uint32_t shape_capacity = 0;

	LocalVector<Item> items;
	LocalVector<Shape> shapes;
	LocalVector<Run> runs;
	LocalVector<uint32_t> runs_of[PASSES]; // Per element of the list: run + 1, or 0.
	uint32_t turn = 0;
	bool active = false;
	bool two_rounds = false;
	bool first_round_done = false;
	Projection to_image;
	Vector3 eye;
	Size2i size;

	void _make_buffers();
	// Where is looked from, and which part of the texture belongs to that.
	struct View {
		Projection to_image;
		Vector3 eye;
		Rect2i rect;
		uint32_t first = 0;
		uint32_t count = 0;
	};
	LocalVector<View> splits;

	void _test(RID p_pyramid, const View &p_view, int p_tile, uint32_t p_mode);
	void _make_pyramid(const Ref<RenderSceneBuffersRD> &p_buffers);
	RID _pyramid(const Ref<RenderSceneBuffersRD> &p_buffers, bool &r_is_new);

public:
	// First begin(), then per begin_pass() the elements, then first_round() and test(). If begin() returns false, this class does nothing in this frame.
	bool begin(const Ref<RenderSceneBuffersRD> &p_buffers, const Projection &p_projection, const Transform3D &p_camera, bool p_possible);
	void begin_pass(Pass p_pass, uint32_t p_elements);

	// For the sun shadow: first begin_shadow(), then per split split() and its elements. See count_shadow().
	bool begin_shadow();
	void split(const Projection &p_projection, const Transform3D &p_light, const Rect2i &p_rect);
	// Counts how much in the shadow map is completely behind something else, seen from the sun. Changes nothing in the image.
	void count_shadow(RID p_tiles);
	uint32_t shape(uint32_t p_indices_color, uint32_t p_indices_depth);
	uint32_t count() const { return items.size(); }
	bool fits(uint32_t p_count) const { return items.size() + p_count <= MAX_ITEMS; }
	void add(const Vector3 &p_middle_from_eye, const Vector3 &p_half, uint32_t p_first, uint32_t p_count, uint32_t p_shape, Kind p_kind) {
		constexpr float SLACK = 0.05f; // Far from the center of the world the vertices themselves are rounded to millimeters.
		items.push_back({ { float(p_middle_from_eye.x), float(p_middle_from_eye.y), float(p_middle_from_eye.z) },
				{ float(p_half.x) + SLACK, float(p_half.y) + SLACK, float(p_half.z) + SLACK }, p_first, p_count, p_shape, uint32_t(p_kind) });
	}
	void back_to(uint32_t p_from) { items.resize(p_from); }
	uint32_t make_run(uint32_t p_from); // Everything since p_from is one draw.
	void set(Pass p_pass, uint32_t p_element, uint32_t p_run) { runs_of[p_pass][p_element] = p_run; }
	uint32_t this_turn() const { return turn; }
	const Vector3 &from() const { return eye; }

	// For the depth pass. Returns true when it goes in two rounds.
	bool first_round(const Ref<RenderSceneBuffersRD> &p_buffers);
	// After the (first round of the) depth pass.
	void test(const Ref<RenderSceneBuffersRD> &p_buffers);

	const uint32_t *get_runs(Pass p_pass) const { return active && runs_of[p_pass].size() > 0 ? runs_of[p_pass].ptr() : nullptr; }
	const Run &get_run(uint32_t p_run) const { return runs[p_run - 1]; }
	RID get_color_draws() const { return color_buffer; }
	RID get_depth_draws() const { return depth_buffer; }
	RID get_late_depth_draws() const { return late_depth_buffer; }

	// For --gpu-profile.
	static String summary();
	static bool wants_count();

	BcHidden();
	~BcHidden();
};
