/**************************************************************************/
/*  bc_shadow_tiles.cpp                                                   */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_shadow_tiles.h"

#include "core/config/bc_switch.h"
#include "servers/rendering/renderer_rd/storage_rd/material_storage.h"
#include "servers/rendering/renderer_rd/uniform_set_cache_rd.h"

using namespace RendererRD;

bool BcShadowTiles::enabled() {
	static const bool state = BcSwitch("shadow_tiles", true).enabled();
	return state;
}

BcShadowTiles::Gpu BcShadowTiles::_make(int p_measure, bool p_16_bits) {
	RD *rd = RD::get_singleton();
	RD::TextureFormat tf;
	tf.format = p_16_bits ? RD::DATA_FORMAT_R16G16_UNORM : RD::DATA_FORMAT_R32G32_SFLOAT;
	tf.width = p_measure;
	tf.height = p_measure;
	tf.mipmaps = LAYERS;
	tf.usage_bits = RD::TEXTURE_USAGE_SAMPLING_BIT | RD::TEXTURE_USAGE_STORAGE_BIT | RD::TEXTURE_USAGE_CAN_COPY_TO_BIT;

	Gpu new_;
	new_.everything = rd->texture_create(tf, RD::TextureView());
	rd->set_resource_name(new_.everything, "BC Shadow Tiles");
	for (int i = 0; i < LAYERS; i++) {
		new_.layers[i] = rd->texture_create_shared_from_slice(RD::TextureView(), new_.everything, 0, i);
	}
	return new_;
}

void BcShadowTiles::_gone(Gpu &r_gpu) {
	if (r_gpu.everything.is_valid()) {
		RD::get_singleton()->free_rid(r_gpu.everything); // The layers go along.
	}
	r_gpu = Gpu();
}

void BcShadowTiles::clear(RID p_image_tex, int p_measure, bool p_16_bits) {
	if (p_image_tex != image_tex) {
		_gone(gpu);
		image_tex = RID();
		if (p_measure < (TILE << (LAYERS - 1))) {
			return; // So small that seven layers don't fit.
		}
		gpu = _make(p_measure / TILE, p_16_bits);
		image_tex = p_image_tex;
		bits_16 = p_16_bits;
	}
	if (gpu.everything.is_valid()) {
		RD::get_singleton()->texture_clear(gpu.everything, Color(0, 0, 0, 0), 0, LAYERS, 0, 1);
	}
}

void BcShadowTiles::_step(int p_step, RID p_source, int p_first, int p_count, const Rect2i &p_tiles) {
	RD *rd = RD::get_singleton();
	const int serial = p_step + (bits_16 ? STEPS : 0);
	const RID step_shader = shader.version_get_shader(version, serial);
	ERR_FAIL_COND(step_shader.is_null());

	const RID sampler = MaterialStorage::get_singleton()->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_NEAREST, RSE::CANVAS_ITEM_TEXTURE_REPEAT_DISABLED);
	thread_local LocalVector<RD::Uniform> output;
	output.clear();
	for (int i = 0; i < p_count; i++) {
		output.push_back(RD::Uniform(RD::UNIFORM_TYPE_IMAGE, i, gpu.layers[p_first + i]));
	}

	int32_t constants[4] = { p_tiles.position.x, p_tiles.position.y, 0, 0 };
	RD::ComputeListID list = rd->compute_list_begin();
	rd->compute_list_bind_compute_pipeline(list, pipelines[serial]);
	rd->compute_list_bind_uniform_set(list, UniformSetCacheRD::get_singleton()->get_cache(step_shader, 0, RD::Uniform(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, Vector<RID>({ sampler, p_source }))), 0);
	rd->compute_list_bind_uniform_set(list, UniformSetCacheRD::get_singleton()->get_cache_vec(step_shader, 1, output), 1);
	rd->compute_list_set_push_constant(list, constants, sizeof(constants));
	rd->compute_list_dispatch_threads(list, p_tiles.size.x, p_tiles.size.y, 1);
	rd->compute_list_end();
}

void BcShadowTiles::at(RID p_image_tex, const Rect2i &p_part) {
	if (p_image_tex != image_tex || image_tex.is_null()) {
		return;
	}
	// Each step makes several layers at once and therefore works in blocks of 8 tiles. A part that doesn't line up with that
	// is taken larger; what lies next to it is read from the shadow map again and doesn't change.
	const auto blocks = [&](int p_tile) {
		const int block = p_tile * 8;
		const Point2i from_value = p_part.position / block;
		const Point2i until = (p_part.get_end() + Point2i(block - 1, block - 1)) / block;
		return Rect2i(from_value * 8, (until - from_value) * 8);
	};
	_step(STEP_TEXTURE, image_tex, 0, 4, blocks(TILE));
	_step(STEP_LAYERS, gpu.layers[3], 4, 3, blocks(TILE << 4));
}

BcShadowTiles::BcShadowTiles() {
	if (!enabled()) {
		return;
	}
	Vector<String> steps;
	for (const char *bits : { "", "\n#define BITS_16\n" }) {
		steps.push_back(String("\n#define STEP_TEXTURE\n") + bits);
		steps.push_back(String("\n#define STEP_LAYERS\n") + bits);
	}
	shader.initialize(steps);
	version = shader.version_create();
	for (int i = 0; i < steps.size(); i++) {
		pipelines[i] = RD::get_singleton()->compute_pipeline_create(shader.version_get_shader(version, i));
	}

	open = _make(1 << (LAYERS - 1), true);
	RD::get_singleton()->texture_clear(open.everything, Color(0, 1, 0, 0), 0, LAYERS, 0, 1);
}

BcShadowTiles::~BcShadowTiles() {
	_gone(gpu);
	_gone(open);
	if (version.is_valid()) {
		shader.version_free(version);
	}
}
