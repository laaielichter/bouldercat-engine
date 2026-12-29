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
#include "servers/rendering/renderer_rd/shaders/effects/bc_clusters.glsl.gen.h"
#include "servers/rendering/renderer_rd/shaders/effects/bc_depth_pyramid.glsl.gen.h"
#include "servers/rendering/renderer_rd/shaders/effects/bc_hidden.glsl.gen.h"
#include "servers/rendering/renderer_rd/storage_rd/bc_clusters.h"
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
// Heavy meshes close by are tested in clusters of at most 128 triangles instead of as a whole (switch "clusters", see BcClusters).
// Of a building that is half behind another one, only the visible half is drawn. For solid meshes the GPU also chooses per
// cluster how fine it is drawn (switch "cluster_detail", see BcClusterLod): the coarsest version that differs less than about
// a pixel from the real mesh. Everything in a frame chooses with the same camera and the same numbers, so depth and color
// always have the same shape. Shadow maps keep the shape that Godot chooses.
//
// Switches: "hidden" (everything) and "hidden_depth". See docs/engine/hidden-objects.md and docs/engine/clusters.md.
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
	enum { NO_COUNTER = UINT32_MAX };
	struct Run {
		uint32_t first;
		uint32_t count; // With a counter: at most.
		uint32_t counter = NO_COUNTER; // Clusters: the GPU counts how many draws there are.
		RID indices; // Clusters: the same triangles, cluster by cluster.
		RID indices_depth;
	};
	// These are the same in bc_clusters.glsl.
	struct Model {
		float row[3][4]; // From the mesh to meters from the camera.
		float slack; // So many meters the shader may move a vertex.
		float scale; // The largest, or 0 if the whole mesh always stays fine.
		float error_scale; // The same, with the LOD bias of the instance.
		float empty;
	};
	struct Piece {
		uint32_t model;
		uint32_t instance;
		uint32_t first_box;
		uint32_t count;
		uint32_t run_first;
		uint32_t run_end;
		uint32_t draw;
		uint32_t counter;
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
	enum { MAX_PIECES = 4096 }; // 64 blocks of 64, see STEP_SUM.
	enum { PER_PIECE = BcClusters::PER_BLOCK, DRAWS_PER_PIECE = PER_PIECE / 2 }; // Neighbors are joined, so at most every other one.

private:
	struct Shape {
		uint32_t indices_color;
		uint32_t indices_depth;
	};
	enum { LAYERS = 7 };
	enum { STEP_IMAGE, STEP_LAYERS, STEPS };
	enum { BANDS = 8 }; // Parts of groups are also counted by distance; bc_hidden.glsl has the same limits.
	static constexpr int BAND_LIMITS[BANDS - 1] = { 25, 50, 100, 200, 400, 800, 1600 };
	enum { CLUSTER_COUNTERS = 6 };
	enum { COUNTERS = 6 * KINDS + 2 * BANDS + CLUSTER_COUNTERS };
	enum { CLUSTERS_TEST, CLUSTERS_SUM, CLUSTERS_WRITE, CLUSTERS_STEPS };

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
	BcClustersShaderRD clusters_shader;
	RID clusters_version;
	RID clusters_pipelines[CLUSTERS_STEPS];

	RID item_buffer;
	RID shape_buffer;
	RID color_buffer;
	RID depth_buffer;
	RID late_depth_buffer;
	RID tally_buffer;
	uint32_t capacity = 0;
	uint32_t shape_capacity = 0;

	// Clusters.
	enum { OUT_COLOR, OUT_DEPTH, OUT_LATE_DEPTH, OUTS };
	RID cluster_draws[OUTS];
	RID cluster_counts[OUTS];
	RID model_buffer;
	RID piece_buffer;
	RID view_buffer;
	RID sum_buffer;
	uint32_t model_capacity = 0;
	uint32_t piece_capacity = 0;
	LocalVector<Model> models;
	LocalVector<Piece> pieces;
	uint32_t counters = 0;
	uint32_t promised = 0; // Something that moves is in the second list too, and needs as many pieces there.
	uint32_t promised_kept = 0;
	float detail_limit = 0.0f; // So many meters of deviation per meter of distance can't be seen. 0: everything fine.
	uint32_t detail_models = 0;
	uint64_t detail_triangles = 0; // If everything stayed fine.
	void _make_cluster_buffers();
	void _test_clusters(RID p_pyramid, const Projection &p_to_image, uint32_t p_mode, int p_a, int p_b);
	void _new_model(const Transform3D &p_place, float p_slack);
	bool _add_detail(const Transform3D &p_place, uint32_t p_instance, const BcClusters::Shape &p_shape, uint32_t p_triangles, float p_lod_bias, uint32_t p_limit);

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
	bool begin(const Ref<RenderSceneBuffersRD> &p_buffers, const Projection &p_projection, const Transform3D &p_camera, float p_lod_threshold, bool p_possible);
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

	// Clusters: first wants_clusters() and clusters_fit(), then per instance add_clusters(), then make_cluster_run(). Places are
	// from the camera.
	bool wants_clusters() const;
	bool clusters_fit(uint32_t p_instances, const BcClusters::Shape &p_shape) const { return uint64_t(pieces.size()) + promised + uint64_t(p_instances) * ((p_shape.count + PER_PIECE - 1) / PER_PIECE) <= MAX_PIECES; }
	uint32_t count_pieces() const { return pieces.size(); }
	void add_clusters(const Transform3D &p_place, uint32_t p_instance, const BcClusters::Shape &p_shape, float p_slack);
	// The same, but with a choice from fine and coarse. Returns false if it doesn't fit anymore, call back_to_piece() then.
	// With p_moves it's also in the second list (PASS_MOTION), and must get the same shape there. So room is kept for that.
	bool wants_detail() const { return detail_limit > 0.0f && wants_clusters(); }
	bool add_detail(Pass p_pass, bool p_moves, const Transform3D &p_place, uint32_t p_instance, const BcClusters::Shape &p_shape, uint32_t p_triangles, float p_lod_bias);
	void back_to_piece(uint32_t p_from);
	uint32_t make_cluster_run(uint32_t p_from, const BcClusters::Shape &p_shape);

	// For the depth pass. Returns true when it goes in two rounds; without a previous frame the first one draws everything.
	bool first_round(const Ref<RenderSceneBuffersRD> &p_buffers);
	// After the (first round of the) depth pass.
	void test(const Ref<RenderSceneBuffersRD> &p_buffers);

	const uint32_t *get_runs(Pass p_pass) const { return active && runs_of[p_pass].size() > 0 ? runs_of[p_pass].ptr() : nullptr; }
	const Run &get_run(uint32_t p_run) const { return runs[p_run - 1]; }
	RID get_color_draws() const { return color_buffer; }
	RID get_depth_draws() const { return depth_buffer; }
	RID get_late_depth_draws() const { return late_depth_buffer; }
	RID get_color_clusters() const { return cluster_draws[OUT_COLOR]; }
	RID get_depth_clusters() const { return cluster_draws[OUT_DEPTH]; }
	RID get_late_depth_clusters() const { return cluster_draws[OUT_LATE_DEPTH]; }
	RID get_color_counts() const { return cluster_counts[OUT_COLOR]; }
	RID get_depth_counts() const { return cluster_counts[OUT_DEPTH]; }
	RID get_late_depth_counts() const { return cluster_counts[OUT_LATE_DEPTH]; }

	// For --gpu-profile.
	static String summary();
	static bool wants_count();

	BcHidden();
	~BcHidden();
};
