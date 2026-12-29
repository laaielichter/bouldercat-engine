/**************************************************************************/
/*  bc_dlss_inputs.h                                                      */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "servers/rendering/renderer_rd/shaders/effects/bc_motion.glsl.gen.h"
#include "servers/rendering/renderer_rd/shaders/effects/bc_spinners.glsl.gen.h"
#include "servers/rendering/renderer_rd/shaders/effects/bc_hud_mask.glsl.gen.h"
#include "servers/rendering/renderer_rd/storage_rd/render_data_rd.h"
#include "servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.h"

namespace RendererRD {

// Provides BcStreamline with what DLSS and Frame Generation need: complete motion, camera, the image without HUD and a
// mask of the HUD. Only for the main view; other viewports stay as they are.
class BcDlssInputs {
public:
	enum { MAX_SPINNERS = 12 };

	struct Guides { // For Ray Reconstruction, see BcRays.
		RID albedo;
		RID specular;
		RID normals;
		RID distance;
	};

private:
	static BcDlssInputs *singleton;

	BcMotionShaderRD motion_shader;
	RID motion_version;
	RID motion_pipeline;
	BcHudMaskShaderRD mask_shader;
	RID mask_version;
	RID mask_pipeline;

	RID main_target; // Render target of the window, this frame.
	Ref<RenderSceneBuffersRD> hudless_from; // Set as long as an image without HUD is ready for this frame.
	RID motion;
	Guides guides;
	uint64_t guides_frame = 0;

	// Spinning blades go to Frame Generation separately from the rest, see bc_spinners.glsl.
	enum { TRAIL_FRAMES = 30 };
	enum { STEP_MASK, STEP_SPACE, STEP_COLOR, STEP_COLOR_16, STEP_HUD, STEPS };
	BcSpinnersShaderRD spinners_shader;
	RID spinners_version;
	RID spinners_pipelines[STEPS];
	RID spinners_buffer;
	struct Spinner {
		Transform3D to_then; // Seen from the camera: from now to one frame earlier.
		float near_plane; // The part lies between these distances to the camera.
		float far_plane;
	};
	Spinner spinners[MAX_SPINNERS];
	uint32_t spinners_count = 0;
	int trail = 0; // Keep track of what is behind the blades for this many more frames.
	bool spinners_now = false; // There is a mask of the blades in this frame.
	uint64_t space_image = 0; // Last frame of which depth and motion without blades are ready.
	uint64_t color_image = 0; // Same for the image without HUD.
	int color_nr = 0;

	bool _upscaler(const Ref<RenderSceneBuffersRD> &p_buffers, RID p_depth); // FSR or XeSS, see bc_upscaler.h.
	void _spinners_space(const Ref<RenderSceneBuffersRD> &p_buffers, const RenderDataRD *p_data);
	void _spinners_color(const Ref<RenderSceneBuffersRD> &p_buffers, RID p_hudless, RID p_hud_mask);

public:
	static BcDlssInputs *get_singleton() { return singleton; }

	void set_main_target(RID p_render_target) { main_target = p_render_target; }
	bool is_main_view(const Ref<RenderSceneBuffersRD> &p_buffers) const { return main_target.is_valid() && p_buffers->get_render_target() == main_target; }

	// After drawing the 3D world. Returns true if DLSS, FSR 4 or XeSS made the image, otherwise FSR 2 has to do it.
	// Will DLSS or Frame Generation use this frame?
	bool wants(const Ref<RenderSceneBuffersRD> &p_buffers) const;
	// Does this frame look for blades? If so, the renderer reports each part that moved to inspect_spinner().
	bool find_spinners(const Ref<RenderSceneBuffersRD> &p_buffers);
	void inspect_spinner(const Transform3D &p_now, const Transform3D &p_then, const RenderSceneDataRD *p_scene, const AABB &p_extent, Vector3 &r_axis, uint64_t &r_axis_image);
	void set_guides(const Guides &p_guides); // The rays of this frame still have their noise.
	bool process(const Ref<RenderSceneBuffersRD> &p_buffers, const RenderDataRD *p_data);
	void keep_without_hud(const Ref<RenderSceneBuffers> &p_buffers, RID p_render_target);
	void before_screen(RID p_render_target, const Rect2 &p_on_screen);

	BcDlssInputs();
	~BcDlssInputs();
};

} // namespace RendererRD
