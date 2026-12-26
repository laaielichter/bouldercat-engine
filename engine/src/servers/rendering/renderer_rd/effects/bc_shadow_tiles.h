/**************************************************************************/
/*  bc_shadow_tiles.h                                                     */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "servers/rendering/renderer_rd/shaders/effects/bc_shadow_tiles.glsl.gen.h"

namespace RendererRD {

// Fewer reads for the sun shadow, with exactly the same image.
//
// A soft shadow reads 24 places per pixel and per split to see whether something blocks the sun, and then 24 more to
// blend the edge. In most places the outcome is known beforehand: all light or all dark. So for each tile of 8x8 texels
// of the shadow map the smallest and largest depth is kept, and for groups of tiles too. The shader looks at those first
// and only reads the 48 places where the outcome is really open (bc_tile_outcome in scene_forward_lights_inc.glsl).
//
// Switch "shadow_tiles". Can only be chosen at startup.
class BcShadowTiles {
	enum { LAYERS = 7 }; // The shader uses the same number: BC_TILE_LAYERS.
	enum { TILE = 8 };
	enum { STEP_TEXTURE, STEP_LAYERS, STEPS };

	BcShadowTilesShaderRD shader;
	RID version;
	RID pipelines[STEPS * 2]; // First for a 32 bits shadow map, then for a 16 bits one.

	struct Gpu {
		RID everything;
		RID layers[LAYERS];
	};
	Gpu gpu; // Of the shadow map.
	Gpu open; // For when there is no shadow map: "anything is possible", so the shader just samples as usual.
	RID image_tex;
	bool bits_16 = false;

	static Gpu _make(int p_measure, bool p_16_bits);
	static void _gone(Gpu &r_gpu);
	void _step(int p_step, RID p_source, int p_first, int p_count, const Rect2i &p_tiles);

public:
	static bool enabled();

	// The whole shadow map was cleared.
	void clear(RID p_image_tex, int p_measure, bool p_16_bits);
	// This part of the shadow map was drawn again.
	void at(RID p_image_tex, const Rect2i &p_part);
	RID give(RID p_image_tex) const { return p_image_tex.is_valid() && p_image_tex == image_tex ? gpu.everything : open.everything; }

	BcShadowTiles();
	~BcShadowTiles();
};

} // namespace RendererRD
