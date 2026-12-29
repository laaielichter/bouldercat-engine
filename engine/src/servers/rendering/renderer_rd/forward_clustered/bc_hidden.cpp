/**************************************************************************/
/*  bc_hidden.cpp                                                         */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_hidden.h"

#include "core/config/bc_switch.h"
#include "core/object/callable_mp.h"
#include "core/os/os.h"
#include "servers/rendering/bc_clusters_script.h"
#include "servers/rendering/renderer_rd/storage_rd/material_storage.h"
#include "servers/rendering/renderer_rd/uniform_set_cache_rd.h"
#include "servers/rendering/rendering_server_globals.h"

using namespace RendererRD;

static BcSwitch hidden_switch("hidden", true);
static BcSwitch depth_switch("hidden_depth", true);
static BcSwitch clusters_switch("clusters", false);
static BcSwitch cluster_detail_switch("cluster_detail", true);
static BcSwitch cluster_test_switch("cluster_test", true); // Off: draw in clusters, but leave nothing out. To look for faults.

#define RB_SCOPE_BC_HIDDEN SNAME("bc_hidden")
#define RB_BC_HIDDEN_PREVIOUS SNAME("bc_hidden_previous")
#define RB_TEX_BC_DEPTH_PYRAMID SNAME("depth_pyramid")

enum {
	MODE_FIRST_ROUND = 1,
	MODE_TWO_ROUNDS = 2,
	MODE_COUNT = 4,
	MODE_ALL = 8,
};

// Which buffers each step of bc_clusters.glsl uses.
static constexpr uint32_t clusters_use[3] = {
	(1 << 0) | (1 << 1) | (1 << 2) | (1 << 3) | (1 << 9) | (1 << 10),
	(1 << 3) | (1 << 4),
	(1 << 1) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 5) | (1 << 6) | (1 << 7) | (1 << 8),
};

////////////////////////////////////////////////////////////////////////////
// Counting, only with --gpu-profile

static constexpr int NUMBERS = 34; // As many as BcHidden::COUNTERS.

struct Tally {
	uint64_t sum[NUMBERS] = {};
	uint32_t frames = 0;
	bool on_its_way = false;
	bool two_rounds = false;
	uint64_t detail_models = 0;
	uint64_t detail_triangles = 0;
	uint64_t next_models = 0; // Belongs to the numbers that are on their way.
	uint64_t next_triangles = 0;

	void clear() {
		detail_models = detail_triangles = 0;
		for (uint64_t &number : sum) {
			number = 0;
		}
		frames = 0;
	}
};
static Tally tally;
static Tally tally_shadow;
static bool measuring = false;

static void _tally_received(const Vector<uint8_t> &p_data, bool p_shadow) {
	Tally &t = p_shadow ? tally_shadow : tally;
	t.on_its_way = false;
	if (p_data.size() < int(sizeof(uint32_t) * NUMBERS)) {
		return;
	}
	const uint32_t *numbers = reinterpret_cast<const uint32_t *>(p_data.ptr());
	for (int i = 0; i < NUMBERS; i++) {
		t.sum[i] += numbers[i];
	}
	t.detail_models += t.next_models;
	t.detail_triangles += t.next_triangles;
	t.frames++;
}

bool BcHidden::wants_count() {
	return measuring && RSG::utilities->capturing_timestamps;
}

String BcHidden::summary() {
	measuring = true;
	String text = "hidden behind something else: ";
	if (tally.frames == 0) {
		text += "not counted";
	} else {
		const double part = 1.0 / tally.frames;
		const uint64_t *s = tally.sum;
		text += vformat("%d of %d parts of groups, %d of %d separate objects; color %.2f of %.2f million triangles, depth%s %.2f of %.2f million (%d frames counted)",
				int64_t(s[2] * part), int64_t(s[0] * part), int64_t(s[8] * part), int64_t(s[6] * part),
				(s[3] + s[9]) * part / 1000000.0, (s[1] + s[7]) * part / 1000000.0, tally.two_rounds ? "" : " (not skipped, only counted)",
				(s[5] + s[11]) * part / 1000000.0, (s[4] + s[10]) * part / 1000000.0, tally.frames);
		static_assert(NUMBERS == COUNTERS);
		text += "; color of groups by distance:";
		for (int i = 0; i < BANDS; i++) {
			const uint64_t *b = s + 6 * KINDS + 2 * i;
			text += vformat("%s %s %.2f of %.2f", i ? "," : "", i < BANDS - 1 ? vformat("to %d m", BAND_LIMITS[i]) : String("beyond"), b[1] * part / 1000000.0, b[0] * part / 1000000.0);
		}
		const uint64_t *c = s + 6 * KINDS + 2 * BANDS;
		if (c[0] > 0) {
			text += vformat("; clusters: %d of %d not drawn, color %.2f of %.2f million triangles, %d draws for the rest (%d meshes, %.1f MB of video memory)", int64_t((c[0] - c[1]) * part), int64_t(c[0] * part), (c[3] - c[4]) * part / 1000000.0, c[3] * part / 1000000.0, int64_t(c[2] * part), BcClusters::count_models(), BcClusters::video_memory() / 1048576.0);
			if (tally.detail_models > 0) {
				text += vformat("; cluster detail: %d solid objects need %.2f of %.2f million triangles before anything hidden is left out (%d meshes", int64_t(tally.detail_models * part), c[5] * part / 1000000.0, tally.detail_triangles * part / 1000000.0, BcClusters::count_detail());
				text += BcClusters::count_refused() > 0 ? vformat(", %d don't fit)", BcClusters::count_refused()) : String(")");
			}
		}
	}
	if (tally_shadow.frames > 0) {
		const double part = 1.0 / tally_shadow.frames;
		const uint64_t *s = tally_shadow.sum;
		text += vformat("; seen from the sun%s: %d of %d parts of groups, %d of %d separate objects, %.2f of %.2f million triangles (%d frames counted)",
				tally_shadow.two_rounds ? "" : " (not skipped, only counted)",
				int64_t(s[2] * part), int64_t(s[0] * part), int64_t(s[8] * part), int64_t(s[6] * part),
				(s[5] + s[11]) * part / 1000000.0, (s[4] + s[10]) * part / 1000000.0, tally_shadow.frames);
	}
	tally.clear();
	tally_shadow.clear();
	return text;
}

////////////////////////////////////////////////////////////////////////////

bool BcHidden::begin(const Ref<RenderSceneBuffersRD> &p_buffers, const Projection &p_projection, const Transform3D &p_camera, float p_lod_threshold, bool p_possible) {
	hidden_switch.refresh();
	depth_switch.refresh();
	clusters_switch.refresh();
	cluster_detail_switch.refresh();
	cluster_test_switch.refresh();
	models.clear();
	pieces.clear();
	counters = 0;
	promised = 0;
	promised_kept = 0;
	detail_limit = 0.0f;
	detail_models = 0;
	detail_triangles = 0;
	items.clear();
	shapes.clear();
	runs.clear();
	for (LocalVector<uint32_t> &row : runs_of) {
		row.clear();
	}
	turn++;
	first_round_done = false;
	static const bool vulkan = OS::get_singleton()->get_current_rendering_driver_name() == "vulkan";
	active = p_possible && vulkan && p_buffers.is_valid() && hidden_switch.enabled();
	if (!active) {
		return false;
	}
	size = p_buffers->get_internal_size();
	active = size.x >= 256 && size.y >= 128;
	two_rounds = active && depth_switch.enabled();
	eye = p_camera.origin;
	to_image = p_projection * Projection(Transform3D(p_camera.basis.inverse(), Vector3()));
	if (cluster_detail_switch.enabled() && !p_projection.is_orthogonal()) {
		// The threshold is a part of the width of the image: Viewport.mesh_lod_threshold, usually 1 pixel. A bit stricter than for
		// the LODs of a whole mesh, because here fine and coarse are side by side.
		detail_limit = 0.7f * p_lod_threshold * 2.0f / MAX(Math::abs(float(p_projection.columns[0][0])), 0.001f);
	}
	return active;
}

void BcHidden::begin_pass(Pass p_pass, uint32_t p_elements) {
	LocalVector<uint32_t> &row = runs_of[p_pass];
	const uint32_t had = row.size(); // The splits of the shadow are added one by one.
	row.resize(p_elements);
	if (p_elements > had) {
		memset(row.ptr() + had, 0, (p_elements - had) * sizeof(uint32_t));
	}
}

bool BcHidden::begin_shadow() {
	items.clear();
	shapes.clear();
	runs.clear();
	splits.clear();
	for (LocalVector<uint32_t> &row : runs_of) {
		row.clear();
	}
	turn++;
	static const bool vulkan = OS::get_singleton()->get_current_rendering_driver_name() == "vulkan";
	active = vulkan && hidden_switch.enabled() && wants_count();
	return active;
}

void BcHidden::split(const Projection &p_projection, const Transform3D &p_light, const Rect2i &p_rect) {
	turn++; // In each split the same group is at another place in the texture.
	View view;
	view.eye = eye = p_light.origin;
	view.to_image = p_projection * Projection(Transform3D(p_light.basis.inverse(), Vector3()));
	view.rect = p_rect;
	view.first = items.size();
	splits.push_back(view);
}

void BcHidden::count_shadow(RID p_tiles) {
	if (!active || items.is_empty() || tally_shadow.on_its_way) {
		return;
	}
	RD *rd = RD::get_singleton();
	_make_buffers();
	rd->buffer_clear(tally_buffer, 0, COUNTERS * sizeof(uint32_t));
	for (uint32_t i = 0; i < splits.size(); i++) {
		View &view = splits[i];
		view.count = (i + 1 < splits.size() ? splits[i + 1].first : items.size()) - view.first;
		if (view.count > 0) {
			_test(p_tiles, view, 3, MODE_COUNT);
		}
	}
	tally_shadow.on_its_way = rd->buffer_get_data_async(tally_buffer, callable_mp_static(&_tally_received).bind(true)) == OK;
}

uint32_t BcHidden::shape(uint32_t p_indices_color, uint32_t p_indices_depth) {
	if (shapes.size() > 0) {
		const Shape &last = shapes[shapes.size() - 1];
		if (last.indices_color == p_indices_color && last.indices_depth == p_indices_depth) {
			return shapes.size() - 1;
		}
	}
	shapes.push_back({ p_indices_color, p_indices_depth });
	return shapes.size() - 1;
}

uint32_t BcHidden::make_run(uint32_t p_from) {
	Run run;
	run.first = p_from;
	run.count = items.size() - p_from;
	runs.push_back(run);
	return runs.size();
}

////////////////////////////////////////////////////////////////////////////
// Clusters

bool BcHidden::wants_clusters() const {
	BouldercatClusters::State &state = BouldercatClusters::state;
	const bool possible = RD::get_singleton()->has_draw_indirect_count();
	state.on = active && clusters_switch.enabled() && possible;
	state.meshes = BcClusters::count_models();
	state.meshes_detail = BcClusters::count_detail();
	if (state.on) {
		state.message = state.meshes ? "on" : "On. There is no mesh of 2000 triangles or more yet that it can split.";
	} else if (!clusters_switch.enabled()) {
		state.message = "The switch clusters is off.";
	} else if (!possible) {
		state.message = "This graphics card can't take the number of draws from a buffer, or it is a processor that imitates one.";
	} else {
		state.message = "Off in this view: the switch hidden is off, MSAA is on, or the view is very small.";
	}
	return state.on;
}

void BcHidden::_new_model(const Transform3D &p_place, float p_slack) {
	Model model = {};
	for (int i = 0; i < 3; i++) {
		for (int j = 0; j < 3; j++) {
			model.row[i][j] = p_place.basis.rows[i][j];
		}
		model.row[i][3] = p_place.origin[i];
	}
	model.slack = p_slack;
	models.push_back(model);
}

void BcHidden::add_clusters(const Transform3D &p_place, uint32_t p_instance, const BcClusters::Shape &p_shape, float p_slack) {
	const uint32_t model = models.size();
	_new_model(p_place, p_slack);
	for (uint32_t i = 0; i < p_shape.count; i += PER_PIECE) {
		pieces.push_back({ model, p_instance, p_shape.first + i, MIN(uint32_t(PER_PIECE), p_shape.count - i), 0, 0, 0, 0 });
	}
}

bool BcHidden::_add_detail(const Transform3D &p_place, uint32_t p_instance, const BcClusters::Shape &p_shape, uint32_t p_triangles, float p_lod_bias, uint32_t p_limit) {
	const uint32_t number = models.size();
	_new_model(p_place, 0.0f);
	const Basis &basis = p_place.basis;
	const float scale = MAX(MAX(basis.get_column(0).length(), basis.get_column(1).length()), basis.get_column(2).length()) * 1.0001f;
	const float error_scale = scale / MAX(p_lod_bias, 0.0001f);
	models[number].scale = scale;
	models[number].error_scale = error_scale;
	detail_models++;
	detail_triangles += p_triangles;

	// What is certainly too coarse or needlessly fine from here, the GPU doesn't have to look at. A bit generous, it does the rest.
	const float distance = p_place.xform(p_shape.middle).length();
	const float slack = 0.01f + distance * 0.0001f;
	for (uint32_t i = 0; i < p_shape.count_detail; i += PER_PIECE) {
		const BcClusters::Block &block = p_shape.blocks[i / PER_PIECE];
		if (block.own_error * error_scale > detail_limit * (distance + block.own_reach * scale + slack)) {
			continue;
		}
		if (block.parent_error * error_scale <= detail_limit * MAX(distance - block.parent_reach * scale - slack, 0.0f)) {
			continue;
		}
		if (pieces.size() >= p_limit) {
			return false;
		}
		pieces.push_back({ number, p_instance, p_shape.first + i, MIN(uint32_t(PER_PIECE), p_shape.count_detail - i), 0, 0, 0, 0 });
	}
	return true;
}

bool BcHidden::add_detail(Pass p_pass, bool p_moves, const Transform3D &p_place, uint32_t p_instance, const BcClusters::Shape &p_shape, uint32_t p_triangles, float p_lod_bias) {
	const uint32_t from = pieces.size();
	if (p_pass == PASS_MOTION) {
		const bool fits = _add_detail(p_place, p_instance, p_shape, p_triangles, p_lod_bias, MAX_PIECES); // This room was promised.
		promised -= MIN(promised, pieces.size() - from);
		return fits;
	}
	bool fits = _add_detail(p_place, p_instance, p_shape, p_triangles, p_lod_bias, MAX_PIECES - promised);
	if (p_moves) {
		promised += pieces.size() - from;
		fits = fits && pieces.size() + promised <= MAX_PIECES;
	}
	return fits;
}

void BcHidden::back_to_piece(uint32_t p_from) {
	pieces.resize(p_from); // Their models stay unused.
	promised = promised_kept;
}

uint32_t BcHidden::make_cluster_run(uint32_t p_from, const BcClusters::Shape &p_shape) {
	Run run;
	run.first = p_from * DRAWS_PER_PIECE;
	run.count = (pieces.size() - p_from) * DRAWS_PER_PIECE;
	run.counter = counters++;
	run.indices = p_shape.indices;
	run.indices_depth = p_shape.indices_depth;
	for (uint32_t i = p_from; i < pieces.size(); i++) {
		Piece &piece = pieces[i];
		piece.run_first = p_from;
		piece.run_end = pieces.size();
		piece.draw = run.first;
		piece.counter = run.counter;
	}
	promised_kept = promised;
	runs.push_back(run);
	return runs.size();
}

void BcHidden::_make_cluster_buffers() {
	if (pieces.is_empty()) {
		return;
	}
	RD *rd = RD::get_singleton();
	if (models.size() > model_capacity) {
		model_capacity = Math::nearest_power_of_2_templated(MAX(models.size(), 256u));
		if (model_buffer.is_valid()) {
			rd->free_rid(model_buffer);
		}
		model_buffer = rd->storage_buffer_create(model_capacity * sizeof(Model));
	}
	if (pieces.size() > piece_capacity) {
		piece_capacity = Math::nearest_power_of_2_templated(MAX(pieces.size(), 256u));
		for (RID *buffer : { &piece_buffer, &view_buffer, &cluster_draws[0], &cluster_draws[1], &cluster_draws[2], &cluster_counts[0], &cluster_counts[1], &cluster_counts[2] }) {
			if (buffer->is_valid()) {
				rd->free_rid(*buffer);
			}
		}
		piece_buffer = rd->storage_buffer_create(piece_capacity * sizeof(Piece));
		view_buffer = rd->storage_buffer_create(piece_capacity * 8 * sizeof(uint32_t));
		for (int i = 0; i < OUTS; i++) {
			cluster_draws[i] = rd->storage_buffer_create(piece_capacity * DRAWS_PER_PIECE * STRIDE, {}, RD::STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT);
			rd->set_resource_name(cluster_draws[i], "Clusters That Can Be Seen");
			cluster_counts[i] = rd->storage_buffer_create(piece_capacity * sizeof(uint32_t), {}, RD::STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT);
			rd->set_resource_name(cluster_counts[i], "How Many Draws Of Clusters");
		}
	}
	if (sum_buffer.is_null()) {
		sum_buffer = rd->storage_buffer_create(65 * 2 * sizeof(uint32_t));
	}
	rd->buffer_update(model_buffer, 0, models.size() * sizeof(Model), models.ptr());
	rd->buffer_update(piece_buffer, 0, pieces.size() * sizeof(Piece), pieces.ptr());
}

void BcHidden::_test_clusters(RID p_pyramid, const Projection &p_to_image, uint32_t p_mode, int p_a, int p_b) {
	if (pieces.is_empty()) {
		return;
	}
	RD *rd = RD::get_singleton();
	struct {
		float to_image[16];
		int32_t size[2];
		uint32_t count;
		uint32_t mode;
		float detail_limit;
		uint32_t empty[3];
	} constants = {};
	MaterialStorage::store_camera(p_to_image, constants.to_image);
	constants.size[0] = size.x;
	constants.size[1] = size.y;
	constants.count = pieces.size();
	constants.mode = p_mode | (cluster_test_switch.enabled() ? 0 : MODE_ALL);
	constants.detail_limit = detail_limit;
	const RID sampler = MaterialStorage::get_singleton()->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_NEAREST, RSE::CANVAS_ITEM_TEXTURE_REPEAT_DISABLED);
	constexpr int BUFFERS = 11;
	const RID buffers[BUFFERS] = { model_buffer, piece_buffer, BcClusters::all_boxes(), view_buffer, sum_buffer, cluster_draws[p_a], cluster_draws[p_b], cluster_counts[p_a], cluster_counts[p_b], tally_buffer, BcClusters::all_spheres() };
	for (int step = 0; step < CLUSTERS_STEPS; step++) {
		const RID shader = clusters_shader.version_get_shader(clusters_version, step);
		thread_local LocalVector<RD::Uniform> uniforms;
		uniforms.clear();
		for (int i = 0; i < BUFFERS; i++) {
			if (clusters_use[step] & (1 << i)) {
				uniforms.push_back(RD::Uniform(RD::UNIFORM_TYPE_STORAGE_BUFFER, i, buffers[i]));
			}
		}
		RD::ComputeListID list_id = rd->compute_list_begin();
		rd->compute_list_bind_compute_pipeline(list_id, clusters_pipelines[step]);
		rd->compute_list_bind_uniform_set(list_id, UniformSetCacheRD::get_singleton()->get_cache_vec(shader, 0, uniforms), 0);
		if (step == CLUSTERS_TEST) {
			rd->compute_list_bind_uniform_set(list_id, UniformSetCacheRD::get_singleton()->get_cache(shader, 1, RD::Uniform(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, Vector<RID>({ sampler, p_pyramid }))), 1);
		}
		rd->compute_list_set_push_constant(list_id, &constants, sizeof(constants));
		rd->compute_list_dispatch(list_id, step == CLUSTERS_SUM ? 1 : pieces.size(), 1, 1);
		rd->compute_list_end();
	}
}

////////////////////////////////////////////////////////////////////////////

void BcHidden::_make_buffers() {
	RD *rd = RD::get_singleton();
	_make_cluster_buffers();
	if (items.size() > capacity) {
		capacity = Math::nearest_power_of_2_templated(MAX(items.size(), 2048u));
		for (RID *buffer : { &item_buffer, &color_buffer, &depth_buffer, &late_depth_buffer }) {
			if (buffer->is_valid()) {
				rd->free_rid(*buffer);
			}
		}
		item_buffer = rd->storage_buffer_create(capacity * sizeof(Item));
		for (RID *buffer : { &color_buffer, &depth_buffer, &late_depth_buffer }) {
			*buffer = rd->storage_buffer_create(capacity * STRIDE, {}, RD::STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT);
			rd->set_resource_name(*buffer, "Draws That Can Be Seen");
		}
	}
	if (shapes.size() > shape_capacity) {
		shape_capacity = Math::nearest_power_of_2_templated(MAX(shapes.size(), 256u));
		if (shape_buffer.is_valid()) {
			rd->free_rid(shape_buffer);
		}
		shape_buffer = rd->storage_buffer_create(shape_capacity * sizeof(Shape));
	}
	if (tally_buffer.is_null()) {
		tally_buffer = rd->storage_buffer_create(COUNTERS * sizeof(uint32_t));
	}
	if (items.is_empty()) {
		return;
	}
	rd->buffer_update(item_buffer, 0, items.size() * sizeof(Item), items.ptr());
	rd->buffer_update(shape_buffer, 0, shapes.size() * sizeof(Shape), shapes.ptr());
}

RID BcHidden::_pyramid(const Ref<RenderSceneBuffersRD> &p_buffers, bool &r_is_new) {
	r_is_new = !p_buffers->has_texture(RB_SCOPE_BC_HIDDEN, RB_TEX_BC_DEPTH_PYRAMID);
	if (r_is_new) {
		// A multiple of 64 tiles, then each layer is exactly half of the one before.
		constexpr int BLOCK = 1 << (LAYERS - 1);
		const Size2i tiles((size.x + 1) / 2, (size.y + 1) / 2);
		const Size2i padded((tiles.x + BLOCK - 1) / BLOCK * BLOCK, (tiles.y + BLOCK - 1) / BLOCK * BLOCK);
		p_buffers->create_texture(RB_SCOPE_BC_HIDDEN, RB_TEX_BC_DEPTH_PYRAMID, RD::DATA_FORMAT_R32_SFLOAT, RD::TEXTURE_USAGE_SAMPLING_BIT | RD::TEXTURE_USAGE_STORAGE_BIT, RD::TEXTURE_SAMPLES_1, padded, 1, LAYERS);
	}
	return p_buffers->get_texture_slice(RB_SCOPE_BC_HIDDEN, RB_TEX_BC_DEPTH_PYRAMID, 0, 0, 1, LAYERS);
}

void BcHidden::_make_pyramid(const Ref<RenderSceneBuffersRD> &p_buffers) {
	RD *rd = RD::get_singleton();
	const RID sampler = MaterialStorage::get_singleton()->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_NEAREST, RSE::CANVAS_ITEM_TEXTURE_REPEAT_DISABLED);
	const Size2i padded = p_buffers->get_texture_slice_size(RB_SCOPE_BC_HIDDEN, RB_TEX_BC_DEPTH_PYRAMID, 0);
	const auto layer = [&](int p_layer) {
		return p_buffers->get_texture_slice(RB_SCOPE_BC_HIDDEN, RB_TEX_BC_DEPTH_PYRAMID, 0, p_layer);
	};
	for (int step = 0; step < STEPS; step++) {
		const RID shader = pyramid_shader.version_get_shader(pyramid_version, step);
		const RID source = step == STEP_IMAGE ? p_buffers->get_depth_texture(0) : layer(3);
		thread_local LocalVector<RD::Uniform> images;
		images.clear();
		for (int i = 0; i < (step == STEP_IMAGE ? 4 : 3); i++) {
			images.push_back(RD::Uniform(RD::UNIFORM_TYPE_IMAGE, i, layer((step == STEP_IMAGE ? 0 : 4) + i)));
		}
		const int32_t constants[4] = { size.x, size.y, 0, 0 };
		const Size2i tiles = step == STEP_IMAGE ? padded : padded / 16;
		RD::ComputeListID list_id = rd->compute_list_begin();
		rd->compute_list_bind_compute_pipeline(list_id, pyramid_pipelines[step]);
		rd->compute_list_bind_uniform_set(list_id, UniformSetCacheRD::get_singleton()->get_cache(shader, 0, RD::Uniform(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, Vector<RID>({ sampler, source }))), 0);
		rd->compute_list_bind_uniform_set(list_id, UniformSetCacheRD::get_singleton()->get_cache_vec(shader, 1, images), 1);
		rd->compute_list_set_push_constant(list_id, constants, sizeof(constants));
		rd->compute_list_dispatch_threads(list_id, tiles.x, tiles.y, 1);
		rd->compute_list_end();
	}
}

void BcHidden::_test(RID p_pyramid, const View &p_view, int p_tile, uint32_t p_mode) {
	RD *rd = RD::get_singleton();
	struct {
		float to_image[16];
		int32_t corner[2];
		int32_t size[2];
		uint32_t first;
		uint32_t count;
		uint32_t mode;
		int32_t tile;
	} constants;
	MaterialStorage::store_camera(p_view.to_image, constants.to_image);
	constants.corner[0] = p_view.rect.position.x;
	constants.corner[1] = p_view.rect.position.y;
	constants.size[0] = p_view.rect.size.x;
	constants.size[1] = p_view.rect.size.y;
	constants.first = p_view.first;
	constants.count = p_view.count;
	constants.mode = p_mode;
	constants.tile = p_tile;

	const RID shader = test_shader.version_get_shader(test_version, 0);
	const RID sampler = MaterialStorage::get_singleton()->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_NEAREST, RSE::CANVAS_ITEM_TEXTURE_REPEAT_DISABLED);
	RD::ComputeListID list_id = rd->compute_list_begin();
	rd->compute_list_bind_compute_pipeline(list_id, test_pipeline);
	rd->compute_list_bind_uniform_set(list_id, UniformSetCacheRD::get_singleton()->get_cache(shader, 0, RD::Uniform(RD::UNIFORM_TYPE_STORAGE_BUFFER, 0, item_buffer), RD::Uniform(RD::UNIFORM_TYPE_STORAGE_BUFFER, 1, shape_buffer), RD::Uniform(RD::UNIFORM_TYPE_STORAGE_BUFFER, 2, color_buffer), RD::Uniform(RD::UNIFORM_TYPE_STORAGE_BUFFER, 3, depth_buffer), RD::Uniform(RD::UNIFORM_TYPE_STORAGE_BUFFER, 4, late_depth_buffer), RD::Uniform(RD::UNIFORM_TYPE_STORAGE_BUFFER, 5, tally_buffer)), 0);
	rd->compute_list_bind_uniform_set(list_id, UniformSetCacheRD::get_singleton()->get_cache(shader, 1, RD::Uniform(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, Vector<RID>({ sampler, p_pyramid }))), 1);
	rd->compute_list_set_push_constant(list_id, &constants, sizeof(constants));
	rd->compute_list_dispatch_threads(list_id, p_view.count, 1, 1);
	rd->compute_list_end();
}

bool BcHidden::first_round(const Ref<RenderSceneBuffersRD> &p_buffers) {
	if (!active) {
		return false;
	}
	if (items.is_empty() && pieces.is_empty()) {
		active = false;
		return false;
	}
	_make_buffers();

	Ref<Previous> previous;
	if (p_buffers->has_custom_data(RB_BC_HIDDEN_PREVIOUS)) {
		previous = p_buffers->get_custom_data(RB_BC_HIDDEN_PREVIOUS);
	} else {
		previous.instantiate();
		p_buffers->set_custom_data(RB_BC_HIDDEN_PREVIOUS, previous);
	}
	bool is_new = false;
	const RID pyramid = _pyramid(p_buffers, is_new);
	// Without a previous frame everything at once. Of a mesh in clusters that has to be the clusters that the color pass chooses.
	const bool all = !two_rounds || is_new || !previous->valid;
	const uint32_t mode = MODE_FIRST_ROUND | (all ? MODE_ALL : 0);
	// The same places, but seen from where the camera was then.
	View then;
	then.to_image = all ? to_image : previous->to_image * Projection(Transform3D(Basis(), eye - previous->eye));
	then.rect = Rect2i(Point2i(), size);
	then.count = items.size();
	if (then.count > 0) {
		_test(pyramid, then, 1, mode);
	}
	_test_clusters(pyramid, then.to_image, mode, OUT_DEPTH, OUT_LATE_DEPTH);
	first_round_done = true;
	return true;
}

void BcHidden::test(const Ref<RenderSceneBuffersRD> &p_buffers) {
	if (!active) {
		return;
	}
	RD *rd = RD::get_singleton();
	bool is_new = false;
	const RID pyramid = _pyramid(p_buffers, is_new);
	_make_pyramid(p_buffers);

	const bool count_now = !tally.on_its_way && wants_count();
	if (count_now) {
		rd->buffer_clear(tally_buffer, 0, COUNTERS * sizeof(uint32_t));
	}
	View now;
	now.to_image = to_image;
	now.rect = Rect2i(Point2i(), size);
	now.count = items.size();
	const uint32_t mode = (first_round_done ? MODE_TWO_ROUNDS : 0) | (count_now ? MODE_COUNT : 0);
	if (now.count > 0) {
		_test(pyramid, now, 1, mode);
	}
	_test_clusters(pyramid, to_image, mode, OUT_COLOR, OUT_LATE_DEPTH);
	if (count_now) {
		tally.two_rounds = first_round_done && two_rounds;
		tally.next_models = detail_models;
		tally.next_triangles = detail_triangles;
		tally.on_its_way = rd->buffer_get_data_async(tally_buffer, callable_mp_static(&_tally_received).bind(false)) == OK;
	}

	Ref<Previous> previous = p_buffers->get_custom_data(RB_BC_HIDDEN_PREVIOUS);
	previous->valid = true;
	previous->to_image = to_image;
	previous->eye = eye;
}

BcHidden::BcHidden() {
	pyramid_shader.initialize({ "\n#define STEP_IMAGE\n", "\n#define STEP_LAYERS\n" });
	pyramid_version = pyramid_shader.version_create();
	for (int i = 0; i < STEPS; i++) {
		pyramid_pipelines[i] = RD::get_singleton()->compute_pipeline_create(pyramid_shader.version_get_shader(pyramid_version, i));
	}
	test_shader.initialize({ "" });
	test_version = test_shader.version_create();
	test_pipeline = RD::get_singleton()->compute_pipeline_create(test_shader.version_get_shader(test_version, 0));
	clusters_shader.initialize({ "\n#define STEP_TEST\n", "\n#define STEP_SUM\n", "\n#define STEP_WRITE\n" });
	clusters_version = clusters_shader.version_create();
	for (int i = 0; i < CLUSTERS_STEPS; i++) {
		clusters_pipelines[i] = RD::get_singleton()->compute_pipeline_create(clusters_shader.version_get_shader(clusters_version, i));
	}
}

BcHidden::~BcHidden() {
	for (RID buffer : { item_buffer, shape_buffer, color_buffer, depth_buffer, late_depth_buffer, tally_buffer, model_buffer, piece_buffer, view_buffer, sum_buffer, cluster_draws[0], cluster_draws[1], cluster_draws[2], cluster_counts[0], cluster_counts[1], cluster_counts[2] }) {
		if (buffer.is_valid()) {
			RD::get_singleton()->free_rid(buffer);
		}
	}
	pyramid_shader.version_free(pyramid_version);
	test_shader.version_free(test_version);
	clusters_shader.version_free(clusters_version);
}
