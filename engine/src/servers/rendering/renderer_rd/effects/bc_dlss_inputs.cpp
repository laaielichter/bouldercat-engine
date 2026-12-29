/**************************************************************************/
/*  bc_dlss_inputs.cpp                                                    */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_dlss_inputs.h"

#include "core/config/bc_switch.h"
#include "core/os/os.h"
#include "drivers/vulkan/bc_framegen.h"
#include "drivers/vulkan/bc_upscaler.h"
#include "servers/rendering/renderer_rd/storage_rd/material_storage.h"
#include "servers/rendering/renderer_rd/storage_rd/texture_storage.h"
#include "servers/rendering/renderer_rd/uniform_set_cache_rd.h"
#include "servers/rendering/renderer_compositor.h"
#include "servers/rendering/rendering_server_globals.h"

using namespace RendererRD;

BcDlssInputs *BcDlssInputs::singleton = nullptr;

#define RB_SCOPE_BC_DLSS SNAME("bc_dlss")

static const uint32_t LAYOUT_READ = 5; // VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
static const uint32_t LAYOUT_GENERAL = 1; // VK_IMAGE_LAYOUT_GENERAL

// Only to check assumptions about axes and signs without building again. Added together: 1 flips jitter x, 2 flips
// jitter y, 4 camera with y down. (8, 32 and 64 belong to bc_streamline.cpp.)
static int _trial() {
	static const int state = OS::get_singleton()->get_environment("BOULDERCAT_DLSS_TRIAL").to_int();
	return state;
}

struct DlssCommand {
	BcStreamline::Texture color;
	BcStreamline::Texture depth;
	BcStreamline::Texture motion;
	BcStreamline::Texture output;
	bool with_guides = false;
	BcStreamline::RayGuides guides;
};

struct FramegenCommand {
	BcStreamline::Texture depth;
	BcStreamline::Texture motion;
	BcStreamline::Texture hudless;
	BcStreamline::Texture mask;
	BcStreamline::ScreenRegion on_screen;
};

// The command list of a frame is executed before the next one begins, so one of each is enough.
static DlssCommand dlss_command;
static FramegenCommand framegen_command;
static BcUpscaler::Frame upscaler_command;

static void _dlss_execute(RDD *p_driver, RDD::CommandBufferID p_command_buffer, void *p_data) {
	const DlssCommand &o = *(const DlssCommand *)p_data;
	void *commands = BcStreamline::command_buffer(p_command_buffer.id);
	if (o.with_guides && BcStreamline::rays_execute(commands, o.color, o.depth, o.motion, o.output, o.guides)) {
		return;
	}
	BcStreamline::dlss_execute(commands, o.color, o.depth, o.motion, o.output);
}

static void _upscaler_execute(RDD *p_driver, RDD::CommandBufferID p_command_buffer, void *p_data) {
	BcUpscaler::execute(BcStreamline::command_buffer(p_command_buffer.id), *(const BcUpscaler::Frame *)p_data);
}

static void _framegen_execute(RDD *p_driver, RDD::CommandBufferID p_command_buffer, void *p_data) {
	const FramegenCommand &o = *(const FramegenCommand *)p_data;
	void *commands = BcStreamline::command_buffer(p_command_buffer.id);
	if (BcFramegen::active()) {
		BcFramegen::textures(commands, o.depth, o.motion, o.hudless, o.on_screen);
	} else {
		BcStreamline::framegen_textures(commands, o.depth, o.motion, o.hudless, o.mask, o.on_screen);
	}
}

static BcStreamline::Texture _texture(RID p_rid, uint32_t p_layout) {
	RD *rd = RD::get_singleton();
	const RD::TextureFormat format = rd->texture_get_format(p_rid);
	BcStreamline::Texture t;
	t.image = rd->get_driver_resource(RD::DRIVER_RESOURCE_TEXTURE, p_rid);
	t.view = rd->get_driver_resource(RD::DRIVER_RESOURCE_TEXTURE_VIEW, p_rid);
	t.format = rd->get_driver_resource(RD::DRIVER_RESOURCE_TEXTURE_DATA_FORMAT, p_rid);
	t.layout = p_layout;
	t.width = format.width;
	t.height = format.height;
	const uint32_t u = format.usage_bits; // To VkImageUsageFlagBits.
	t.usage = ((u & RD::TEXTURE_USAGE_CAN_COPY_FROM_BIT) ? 1 : 0) | ((u & RD::TEXTURE_USAGE_CAN_COPY_TO_BIT) ? 2 : 0) | ((u & RD::TEXTURE_USAGE_SAMPLING_BIT) ? 4 : 0) | ((u & RD::TEXTURE_USAGE_STORAGE_BIT) ? 8 : 0) | ((u & RD::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT) ? 16 : 0) | ((u & RD::TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT) ? 32 : 0);
	return t;
}

static RD::CallbackResource _access(RID p_rid, bool p_writing = false) {
	RD::CallbackResource r;
	r.rid = p_rid;
	r.type = RD::CALLBACK_RESOURCE_TYPE_TEXTURE;
	r.usage = p_writing ? RD::CALLBACK_RESOURCE_USAGE_STORAGE_IMAGE_READ_WRITE : RD::CALLBACK_RESOURCE_USAGE_TEXTURE_SAMPLE;
	return r;
}

static void _copy(const Projection &p_from, float *r_to) {
	for (int i = 0; i < 4; i++) {
		for (int j = 0; j < 4; j++) {
			r_to[i * 4 + j] = p_from.columns[i][j];
		}
	}
}

static void _copy(const Vector3 &p_from, float *r_to) {
	r_to[0] = p_from.x;
	r_to[1] = p_from.y;
	r_to[2] = p_from.z;
}

bool BcDlssInputs::wants(const Ref<RenderSceneBuffersRD> &p_buffers) const {
	return (BcStreamline::get_mode() != BcStreamline::MODE_OFF || BcStreamline::wants_no_vsync() || (BcUpscaler::own_active() && p_buffers->get_scaling_3d_mode() == RSE::VIEWPORT_SCALING_3D_MODE_FSR2)) && is_main_view(p_buffers) && p_buffers->get_view_count() == 1 && p_buffers->has_velocity_buffer(false);
}

// Same layout as in bc_spinners.glsl.
struct SpinnersData {
	float to_previous[BcDlssInputs::MAX_SPINNERS][16];
	float depth[BcDlssInputs::MAX_SPINNERS][4];
};

bool BcDlssInputs::find_spinners(const Ref<RenderSceneBuffersRD> &p_buffers) {
	static const bool enabled = BcSwitch("spinners", true).enabled();
	if (!is_main_view(p_buffers)) {
		return false;
	}
	spinners_count = 0;
	return enabled && (BcStreamline::wants_no_vsync() || BcFramegen::active()) && wants(p_buffers);
}

// Is this a part that spins quickly around an axis that stands still for the camera? That's the rotor, propeller or
// wheel of the thing you're in or following. Of something that passes by the axis moves too; there the part has to stay
// attached, and Frame Generation handles it by itself.
void BcDlssInputs::inspect_spinner(const Transform3D &p_now, const Transform3D &p_then, const RenderSceneDataRD *p_scene, const AABB &p_extent, Vector3 &r_axis, uint64_t &r_axis_image) {
	const float TRACE = 1.0f + 2.0f * 0.99452f; // Trace of a rotation matrix at 6 degrees.
	const Basis spin = p_then.basis * p_now.basis.inverse(); // In the world, from now to then.
	if (likely(spin.rows[0][0] + spin.rows[1][1] + spin.rows[2][2] > TRACE)) {
		return;
	}
	const Transform3D &cam = p_scene->cam_transform;
	const Transform3D &cam_then = p_scene->prev_cam_transform;
	const Basis to_cam = cam.basis.inverse();
	const Basis to_cam_then = cam_then.basis.inverse();
	// First differences of positions, then rotate: far from the center of the world the positions are too coarse.
	const Transform3D m(to_cam_then * spin * cam.basis, to_cam_then.xform(p_then.origin - cam_then.origin + spin.xform(cam.origin - p_now.origin)));
	const float trace = m.basis.rows[0][0] + m.basis.rows[1][1] + m.basis.rows[2][2];
	if (trace > TRACE || !m.is_finite()) {
		return; // The camera rotates along, for instance in a vehicle that rolls.
	}
	const Vector3 place = to_cam.xform(p_now.origin - cam.origin);
	if (p_extent.get_longest_axis_size() < place.length() * 0.02f) {
		return; // Too small on screen.
	}

	// The axis: the point that m leaves in place, as close as possible to the part.
	const float corner = Math::acos(CLAMP((trace - 1.0f) * 0.5f, -1.0f, 1.0f));
	Vector3 axis(m.basis.rows[2][1] - m.basis.rows[1][2], m.basis.rows[0][2] - m.basis.rows[2][0], m.basis.rows[1][0] - m.basis.rows[0][1]);
	if (axis.length_squared() < 1e-6f) {
		return; // Exactly half a turn, the axis can't be seen then.
	}
	axis.normalize();
	const Vector3 step = m.xform(place) - place;
	const Vector3 across = step - axis * axis.dot(step);
	const Vector3 pivot = place + 0.5f * (across + axis.cross(across) / Math::tan(corner * 0.5f));
	const uint64_t frame = RSG::rasterizer->get_frame_number();
	const bool fixed = r_axis_image + 1 == frame && r_axis.distance_to(pivot) < 0.15f;
	r_axis = pivot;
	r_axis_image = frame;
	if (!fixed || spinners_count == MAX_SPINNERS) {
		return;
	}

	const float middle = -to_cam.xform(p_extent.get_center() - cam.origin).z;
	const float radius = p_extent.size.length() * 0.5f;
	for (uint32_t i = 0; i < spinners_count; i++) {
		const Transform3D &d = spinners[i].to_then;
		if (d.xform(place).distance_to(m.xform(place)) < 0.001f && d.basis.get_column(0).distance_to(m.basis.get_column(0)) + d.basis.get_column(1).distance_to(m.basis.get_column(1)) < 0.0005f) {
			// Another part of the same rotor.
			spinners[i].near_plane = MIN(spinners[i].near_plane, middle - radius);
			spinners[i].far_plane = MAX(spinners[i].far_plane, middle + radius);
			return;
		}
	}
	spinners[spinners_count++] = { m, middle - radius, middle + radius };
}

// Depth and motion without the blades. Only runs when something spins.
void BcDlssInputs::_spinners_space(const Ref<RenderSceneBuffersRD> &p_buffers, const RenderDataRD *p_data) {
	spinners_now = false;
	if (spinners_count > 0) {
		trail = TRAIL_FRAMES;
	} else if (trail > 0) {
		trail--;
	}
	if (trail == 0) {
		return;
	}

	RD *rd = RD::get_singleton();
	const uint64_t frame = RSG::rasterizer->get_frame_number();
	const Size2i measure = p_buffers->get_internal_size();
	const uint32_t usage = RD::TEXTURE_USAGE_SAMPLING_BIT | RD::TEXTURE_USAGE_STORAGE_BIT;
	const bool has_previous = space_image + 1 == frame && p_buffers->has_texture(RB_SCOPE_BC_DLSS, SNAME("depth_without"));
	const RID mask = p_buffers->create_texture(RB_SCOPE_BC_DLSS, SNAME("spinners"), RD::DATA_FORMAT_R8_UNORM, usage, RD::TEXTURE_SAMPLES_1, measure, 1);
	const RID depth_without = p_buffers->create_texture(RB_SCOPE_BC_DLSS, SNAME("depth_without"), RD::DATA_FORMAT_R32_SFLOAT, usage, RD::TEXTURE_SAMPLES_1, measure, 1);
	const RID motion_without = p_buffers->create_texture(RB_SCOPE_BC_DLSS, SNAME("motion_without"), RD::DATA_FORMAT_R16G16_SFLOAT, usage, RD::TEXTURE_SAMPLES_1, measure, 1);
	const RID depth = p_buffers->get_depth_texture();
	const RID sampler = MaterialStorage::get_singleton()->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_NEAREST, RSE::CANVAS_ITEM_TEXTURE_REPEAT_DISABLED);
	spinners_now = has_previous && spinners_count > 0;
	static uint32_t reported = 0;
	if (spinners_count > reported) {
		reported = spinners_count;
		print_line(vformat("BCDLSS spinning parts: %d go to Frame Generation separately", spinners_count));
	}

	rd->draw_command_begin_label("BC Spinners");
	RENDER_TIMESTAMP("BC Spinners");
	struct {
		float measure[2];
		uint32_t count;
		float scale;
	} push = { { (float)measure.x, (float)measure.y }, spinners_now ? spinners_count : 0, 1.0f };

	if (spinners_now) {
		const RenderSceneDataRD *scene = p_data->scene_data;
		Projection correction;
		correction.set_depth_correction(true, true, false);
		const Projection then = correction * scene->prev_cam_projection;
		const Projection now = correction * scene->cam_projection;
		const Projection back = now.inverse();
		SpinnersData data = {};
		for (uint32_t i = 0; i < spinners_count; i++) {
			const Spinner &d = spinners[i];
			_copy(then * Projection(d.to_then) * back, data.to_previous[i]);
			// Close by, the depth is the largest.
			data.depth[i][0] = now.xform(Vector3(0, 0, -MAX(d.far_plane, scene->z_near))).z * 0.5f + 0.5f;
			data.depth[i][1] = now.xform(Vector3(0, 0, -MAX(d.near_plane, scene->z_near))).z * 0.5f + 0.5f;
		}
		rd->buffer_update(spinners_buffer, 0, sizeof(data), &data);

		const RID shader = spinners_shader.version_get_shader(spinners_version, STEP_MASK);
		RD::Uniform u_depth(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, Vector<RID>({ sampler, depth }));
		RD::Uniform u_velocity(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, Vector<RID>({ sampler, p_buffers->get_velocity_buffer(false) }));
		RD::Uniform u_spinners(RD::UNIFORM_TYPE_UNIFORM_BUFFER, 2, spinners_buffer);
		RD::Uniform u_mask(RD::UNIFORM_TYPE_IMAGE, 3, mask);
		RD::ComputeListID list = rd->compute_list_begin();
		rd->compute_list_bind_compute_pipeline(list, spinners_pipelines[STEP_MASK]);
		rd->compute_list_bind_uniform_set(list, UniformSetCacheRD::get_singleton()->get_cache(shader, 0, u_depth, u_velocity, u_spinners, u_mask), 0);
		rd->compute_list_set_push_constant(list, &push, sizeof(push));
		rd->compute_list_dispatch_threads(list, measure.x, measure.y, 1);
		rd->compute_list_end();
	}
	{
		const RID shader = spinners_shader.version_get_shader(spinners_version, STEP_SPACE);
		RD::Uniform u_mask(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, Vector<RID>({ sampler, mask }));
		RD::Uniform u_depth(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, Vector<RID>({ sampler, depth }));
		RD::Uniform u_motion(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 2, Vector<RID>({ sampler, motion }));
		RD::Uniform u_depth_without(RD::UNIFORM_TYPE_IMAGE, 3, depth_without);
		RD::Uniform u_motion_without(RD::UNIFORM_TYPE_IMAGE, 4, motion_without);
		RD::ComputeListID list = rd->compute_list_begin();
		rd->compute_list_bind_compute_pipeline(list, spinners_pipelines[STEP_SPACE]);
		rd->compute_list_bind_uniform_set(list, UniformSetCacheRD::get_singleton()->get_cache(shader, 0, u_mask, u_depth, u_motion, u_depth_without, u_motion_without), 0);
		rd->compute_list_set_push_constant(list, &push, sizeof(push));
		rd->compute_list_dispatch_threads(list, measure.x, measure.y, 1);
		rd->compute_list_end();
	}
	space_image = frame;
	rd->draw_command_end_label();
}

// Takes the blades out of the image without HUD and puts them in the HUD mask.
void BcDlssInputs::_spinners_color(const Ref<RenderSceneBuffersRD> &p_buffers, RID p_hudless, RID p_hud_mask) {
	const uint64_t frame = RSG::rasterizer->get_frame_number();
	const StringName previous_name = color_nr == 0 ? SNAME("hudless_2") : SNAME("hudless");
	const bool has_previous = color_image + 1 == frame && p_buffers->has_texture(RB_SCOPE_BC_DLSS, previous_name);
	color_image = frame;
	if (!spinners_now || !has_previous) {
		return;
	}
	RD *rd = RD::get_singleton();
	const RD::TextureFormat format = rd->texture_get_format(p_hudless);
	const RID mask = p_buffers->get_texture(RB_SCOPE_BC_DLSS, SNAME("spinners"));
	const struct {
		float measure[2];
		uint32_t count;
		float scale;
	} push = { { (float)format.width, (float)format.height }, spinners_count, (float)p_buffers->get_internal_size().x / (float)format.width };
	const RID point_like = MaterialStorage::get_singleton()->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_NEAREST, RSE::CANVAS_ITEM_TEXTURE_REPEAT_DISABLED);
	const RID smoothed = MaterialStorage::get_singleton()->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_LINEAR, RSE::CANVAS_ITEM_TEXTURE_REPEAT_DISABLED);
	RD::Uniform u_spinners(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, Vector<RID>({ point_like, mask }));
	{
		const int step = format.format == RD::DATA_FORMAT_R16G16B16A16_SFLOAT ? STEP_COLOR_16 : STEP_COLOR;
		const RID shader = spinners_shader.version_get_shader(spinners_version, step);
		RD::Uniform u_motion(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, Vector<RID>({ point_like, p_buffers->get_texture(RB_SCOPE_BC_DLSS, SNAME("motion_without")) }));
		RD::Uniform u_previous(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 2, Vector<RID>({ smoothed, p_buffers->get_texture(RB_SCOPE_BC_DLSS, previous_name) }));
		RD::Uniform u_frame(RD::UNIFORM_TYPE_IMAGE, 3, p_hudless);
		RD::ComputeListID list = rd->compute_list_begin();
		rd->compute_list_bind_compute_pipeline(list, spinners_pipelines[step]);
		rd->compute_list_bind_uniform_set(list, UniformSetCacheRD::get_singleton()->get_cache(shader, 0, u_spinners, u_motion, u_previous, u_frame), 0);
		rd->compute_list_set_push_constant(list, &push, sizeof(push));
		rd->compute_list_dispatch_threads(list, format.width, format.height, 1);
		rd->compute_list_end();
	}
	{
		const RID shader = spinners_shader.version_get_shader(spinners_version, STEP_HUD);
		RD::Uniform u_hud(RD::UNIFORM_TYPE_IMAGE, 1, p_hud_mask);
		RD::ComputeListID list = rd->compute_list_begin();
		rd->compute_list_bind_compute_pipeline(list, spinners_pipelines[STEP_HUD]);
		rd->compute_list_bind_uniform_set(list, UniformSetCacheRD::get_singleton()->get_cache(shader, 0, u_spinners, u_hud), 0);
		rd->compute_list_set_push_constant(list, &push, sizeof(push));
		rd->compute_list_dispatch_threads(list, format.width, format.height, 1);
		rd->compute_list_end();
	}
}

void BcDlssInputs::set_guides(const Guides &p_guides) {
	guides = p_guides;
	guides_frame = RSG::rasterizer->get_frame_number();
}

bool BcDlssInputs::process(const Ref<RenderSceneBuffersRD> &p_buffers, const RenderDataRD *p_data) {
	const bool dlss = BcStreamline::get_mode() != BcStreamline::MODE_OFF;
	if (!wants(p_buffers)) {
		return false;
	}

	RD *rd = RD::get_singleton();
	const RenderSceneDataRD *scene = p_data->scene_data;
	const Size2i measure = p_buffers->get_internal_size();
	const RID depth = p_buffers->get_depth_texture();

	// First the difference between the two cameras, and only then multiply. Far from the center of the world the positions
	// themselves are so large that millimeters get lost otherwise.
	const Transform3D &now = scene->cam_transform;
	const Transform3D &then = scene->prev_cam_transform;
	const Basis then_back = then.basis.inverse();
	const Transform3D difference(then_back * now.basis, then_back.xform(now.origin - then.origin));

	motion = p_buffers->create_texture(RB_SCOPE_BC_DLSS, SNAME("motion"), RD::DATA_FORMAT_R16G16_SFLOAT, RD::TEXTURE_USAGE_SAMPLING_BIT | RD::TEXTURE_USAGE_STORAGE_BIT, RD::TEXTURE_SAMPLES_1, measure, 1);

	rd->draw_command_begin_label("BC Motion");
	RENDER_TIMESTAMP("BC Motion");
	{
		struct {
			float to_previous[16];
			float measure[2];
			uint32_t pad[2];
		} push = {};
		Projection correction;
		correction.set_depth_correction(true, true, false);
		_copy((correction * scene->prev_cam_projection) * Projection(difference) * (correction * scene->cam_projection).inverse(), push.to_previous);
		push.measure[0] = measure.x;
		push.measure[1] = measure.y;

		const RID sampler = MaterialStorage::get_singleton()->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_NEAREST, RSE::CANVAS_ITEM_TEXTURE_REPEAT_DISABLED);
		const RID shader = motion_shader.version_get_shader(motion_version, 0);
		RD::Uniform u_depth(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, Vector<RID>({ sampler, depth }));
		RD::Uniform u_velocity(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, Vector<RID>({ sampler, p_buffers->get_velocity_buffer(false) }));
		RD::Uniform u_motion(RD::UNIFORM_TYPE_IMAGE, 2, motion);

		RD::ComputeListID list = rd->compute_list_begin();
		rd->compute_list_bind_compute_pipeline(list, motion_pipeline);
		rd->compute_list_bind_uniform_set(list, UniformSetCacheRD::get_singleton()->get_cache(shader, 0, u_depth, u_velocity, u_motion), 0);
		rd->compute_list_set_push_constant(list, &push, sizeof(push));
		rd->compute_list_dispatch_threads(list, measure.x, measure.y, 1);
		rd->compute_list_end();
	}
	rd->draw_command_end_label();
	_spinners_space(p_buffers, p_data);

	{
		Projection correction;
		correction.set_depth_correction((_trial() & 4) != 0, true, true);
		const Projection to_clip = correction * scene->cam_projection;
		const Projection to_image = to_clip.inverse();
		const Projection to_previous = (correction * scene->prev_cam_projection) * Projection(difference) * to_image;

		BcStreamline::Camera c;
		_copy(to_clip, c.view_to_clip);
		_copy(to_image, c.clip_to_view);
		_copy(to_previous, c.clip_to_previous);
		_copy(to_previous.inverse(), c.previous_to_clip);
		const Vector2 jitter = scene->taa_jitter * Vector2(measure) * 0.5f;
		c.jitter[0] = (_trial() & 1) ? -jitter.x : jitter.x;
		c.jitter[1] = (_trial() & 2) ? -jitter.y : jitter.y;
		_copy(now.origin, c.place);
		_copy(now.basis.get_column(1), c.up);
		_copy(now.basis.get_column(0), c.right);
		_copy(-now.basis.get_column(2), c.forward);
		c.near_plane = scene->z_near;
		c.far_plane = scene->z_far;
		c.ratio = scene->cam_projection.get_aspect();
		c.fov = Math::deg_to_rad(scene->cam_projection.get_fovy(scene->cam_projection.get_fov(), 1.0 / c.ratio));
		// Another camera or a jump across the map: the previous frame says nothing about this one.
		c.reset = difference.origin.length_squared() > 300.0 * 300.0 || difference.basis.get_column(2).z < 0.5;
		BcStreamline::camera(c);
		BcFramegen::camera(c, CLAMP(RSG::rasterizer->get_frame_delta_time() * 1000.0, 0.1, 1000.0));
		upscaler_command.jitter[0] = c.jitter[0];
		upscaler_command.jitter[1] = c.jitter[1];
		upscaler_command.near_plane = c.near_plane;
		upscaler_command.far_plane = c.far_plane;
		upscaler_command.fov = c.fov;
		upscaler_command.reset = c.reset;
	}

	const Size2i target = p_buffers->get_target_size();
	if (!dlss) {
		return _upscaler(p_buffers, depth);
	}
	if (!BcStreamline::dlss_configure(target.x, target.y)) {
		return false;
	}

	rd->draw_command_begin_label("DLSS");
	RENDER_TIMESTAMP("DLSS");
	const RID color = p_buffers->get_internal_texture();
	const RID output = p_buffers->get_upscaled_texture();
	dlss_command.color = _texture(color, LAYOUT_READ);
	dlss_command.depth = _texture(depth, LAYOUT_READ);
	dlss_command.motion = _texture(motion, LAYOUT_READ);
	dlss_command.output = _texture(output, LAYOUT_GENERAL);
	thread_local LocalVector<RD::CallbackResource> access;
	access.clear();
	for (const RID &rid : { color, depth, motion }) {
		access.push_back(_access(rid));
	}
	access.push_back(_access(output, true));
	dlss_command.with_guides = guides_frame == RSG::rasterizer->get_frame_number() && BcStreamline::ray_reconstruction_active();
	if (dlss_command.with_guides) {
		BcStreamline::RayGuides &g = dlss_command.guides;
		g.albedo = _texture(guides.albedo, LAYOUT_READ);
		g.specular = _texture(guides.specular, LAYOUT_READ);
		g.normals = _texture(guides.normals, LAYOUT_READ);
		g.distance = guides.distance.is_valid() ? _texture(guides.distance, LAYOUT_READ) : BcStreamline::Texture();
		const Transform3D world(now.basis.orthonormalized(), now.origin);
		_copy(Projection(world), g.view_to_world);
		_copy(Projection(world.affine_inverse()), g.world_to_view);
		for (const RID &rid : { guides.albedo, guides.specular, guides.normals, guides.distance }) {
			if (rid.is_valid()) {
				access.push_back(_access(rid));
			}
		}
	}
	const Error error_sum = rd->driver_callback_add(&_dlss_execute, &dlss_command, VectorView<RD::CallbackResource>(access.ptr(), access.size()));
	rd->draw_command_end_label();
	return error_sum == OK;
}

bool BcDlssInputs::_upscaler(const Ref<RenderSceneBuffersRD> &p_buffers, RID p_depth) {
	const Size2i measure = p_buffers->get_internal_size();
	const Size2i target = p_buffers->get_target_size();
	if (p_buffers->get_scaling_3d_mode() != RSE::VIEWPORT_SCALING_3D_MODE_FSR2 || !BcUpscaler::configure(measure.x, measure.y, target.x, target.y)) {
		return false;
	}
	RD *rd = RD::get_singleton();
	rd->draw_command_begin_label("BC Upscaler");
	RENDER_TIMESTAMP("BC Upscaler");
	const RID color = p_buffers->get_internal_texture();
	const RID output = p_buffers->get_upscaled_texture();
	upscaler_command.color = _texture(color, LAYOUT_READ);
	upscaler_command.depth = _texture(p_depth, LAYOUT_READ);
	upscaler_command.motion = _texture(motion, LAYOUT_READ);
	upscaler_command.output = _texture(output, LAYOUT_GENERAL);
	upscaler_command.delta_ms = CLAMP(RSG::rasterizer->get_frame_delta_time() * 1000.0, 0.1, 1000.0);
	const RD::CallbackResource access[4] = { _access(color), _access(p_depth), _access(motion), _access(output, true) };
	const Error result = rd->driver_callback_add(&_upscaler_execute, &upscaler_command, VectorView<RD::CallbackResource>(access, 4));
	rd->draw_command_end_label();
	return result == OK;
}

void BcDlssInputs::keep_without_hud(const Ref<RenderSceneBuffers> &p_buffers, RID p_render_target) {
	hudless_from.unref();
	if (p_render_target != main_target || !(BcStreamline::framegen_active() || BcFramegen::active())) {
		return;
	}
	Ref<RenderSceneBuffersRD> rb = p_buffers;
	if (rb.is_null() || !motion.is_valid()) {
		return;
	}
	RD *rd = RD::get_singleton();
	const RID source = TextureStorage::get_singleton()->render_target_get_rd_texture(p_render_target);
	if (source.is_null()) {
		return;
	}
	const RD::TextureFormat format = rd->texture_get_format(source);
	const Size2i measure(format.width, format.height);
	// If something spins, the previous frame is needed too and there are two in turns.
	color_nr = trail > 0 ? 1 - color_nr : 0;
	const RID hudless = rb->create_texture(RB_SCOPE_BC_DLSS, color_nr == 0 ? SNAME("hudless") : SNAME("hudless_2"), format.format, RD::TEXTURE_USAGE_SAMPLING_BIT | RD::TEXTURE_USAGE_STORAGE_BIT | RD::TEXTURE_USAGE_CAN_COPY_TO_BIT | RD::TEXTURE_USAGE_CAN_COPY_FROM_BIT, RD::TEXTURE_SAMPLES_1, measure, 1);
	if (rd->texture_copy(source, hudless, Vector3(), Vector3(), Vector3(measure.x, measure.y, 1), 0, 0, 0, 0) == OK) {
		hudless_from = rb;
	}
}

void BcDlssInputs::before_screen(RID p_render_target, const Rect2 &p_on_screen) {
	Ref<RenderSceneBuffersRD> rb = hudless_from;
	hudless_from.unref();
	if (rb.is_null() || p_render_target != main_target) {
		return;
	}
	RD *rd = RD::get_singleton();
	const RID with_hud = TextureStorage::get_singleton()->render_target_get_rd_texture(p_render_target);
	const RID hudless = rb->get_texture(RB_SCOPE_BC_DLSS, color_nr == 0 ? SNAME("hudless") : SNAME("hudless_2"));
	const RD::TextureFormat format = rd->texture_get_format(hudless);
	const Size2i measure(format.width, format.height);
	// The image has to reach the screen undistorted, but may be smaller: in fullscreen the window is 2 pixels higher than
	// the image (_get_screen_expand_offset), and with black bars it doesn't fit exactly either.
	const Rect2i part(p_on_screen);
	const Size2i screen(rd->screen_get_width(), rd->screen_get_height());
	if (Rect2(part) != p_on_screen || part.size != measure || !Rect2i(Point2i(), screen).encloses(part)) {
		static Rect2i reported;
		if (reported != part) {
			reported = part;
			print_line(vformat("BCDLSS no Frame Generation: image %s is shown as %s on a screen of %s", measure, p_on_screen, screen));
		}
		return;
	}
	framegen_command.on_screen = { (uint32_t)part.position.x, (uint32_t)part.position.y, (uint32_t)measure.x, (uint32_t)measure.y, measure != screen };

	rd->draw_command_begin_label("BC HUD Mask");
	RENDER_TIMESTAMP("BC HUD Mask");
	// No R8_UNORM: NVIDIA's layer doesn't know it on Vulkan (getFormat in sl.chi/vulkan.cpp), which gave eight errors per
	// frame.
	const RID mask = rb->create_texture(RB_SCOPE_BC_DLSS, SNAME("mask"), RD::DATA_FORMAT_R16_SFLOAT, RD::TEXTURE_USAGE_SAMPLING_BIT | RD::TEXTURE_USAGE_STORAGE_BIT, RD::TEXTURE_SAMPLES_1, measure, 1);
	const bool without_blades = trail > 0 && space_image == RSG::rasterizer->get_frame_number();
	if (without_blades || !BcFramegen::active()) { // FSR finds the HUD by itself.
		const float push[4] = { (float)measure.x, (float)measure.y, 1.5f / 255.0f, 0.0f };
		const RID sampler = MaterialStorage::get_singleton()->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_NEAREST, RSE::CANVAS_ITEM_TEXTURE_REPEAT_DISABLED);
		const RID shader = mask_shader.version_get_shader(mask_version, 0);
		RD::Uniform u_without(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, Vector<RID>({ sampler, hudless }));
		RD::Uniform u_with(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, Vector<RID>({ sampler, with_hud }));
		RD::Uniform u_mask(RD::UNIFORM_TYPE_IMAGE, 2, mask);

		RD::ComputeListID list = rd->compute_list_begin();
		rd->compute_list_bind_compute_pipeline(list, mask_pipeline);
		rd->compute_list_bind_uniform_set(list, UniformSetCacheRD::get_singleton()->get_cache(shader, 0, u_without, u_with, u_mask), 0);
		rd->compute_list_set_push_constant(list, push, sizeof(push));
		rd->compute_list_dispatch_threads(list, measure.x, measure.y, 1);
		rd->compute_list_end();
	}

	if (without_blades) {
		_spinners_color(rb, hudless, mask);
	}

	// After this nobody reads or writes these four in this frame, so they stay like this until the screen gets them.
	const RID depth = without_blades ? rb->get_texture(RB_SCOPE_BC_DLSS, SNAME("depth_without")) : rb->get_depth_texture();
	const RID fg_motion = without_blades ? rb->get_texture(RB_SCOPE_BC_DLSS, SNAME("motion_without")) : motion;
	framegen_command.depth = _texture(depth, LAYOUT_READ);
	framegen_command.motion = _texture(fg_motion, LAYOUT_READ);
	framegen_command.hudless = _texture(hudless, LAYOUT_READ);
	framegen_command.mask = _texture(mask, LAYOUT_READ);
	const RD::CallbackResource access[4] = { _access(depth), _access(fg_motion), _access(hudless), _access(mask) };
	rd->driver_callback_add(&_framegen_execute, &framegen_command, VectorView<RD::CallbackResource>(access, 4));
	rd->draw_command_end_label();
}

BcDlssInputs::BcDlssInputs() {
	singleton = this;

	Vector<String> kinds;
	kinds.push_back("");
	motion_shader.initialize(kinds);
	motion_version = motion_shader.version_create();
	motion_pipeline = RD::get_singleton()->compute_pipeline_create(motion_shader.version_get_shader(motion_version, 0));
	mask_shader.initialize(kinds);
	mask_version = mask_shader.version_create();
	mask_pipeline = RD::get_singleton()->compute_pipeline_create(mask_shader.version_get_shader(mask_version, 0));

	Vector<String> steps;
	steps.push_back("\n#define STEP_MASK\n");
	steps.push_back("\n#define STEP_SPACE\n");
	steps.push_back("\n#define STEP_COLOR\n");
	steps.push_back("\n#define STEP_COLOR\n#define COLOR_16\n");
	steps.push_back("\n#define STEP_HUD\n");
	spinners_shader.initialize(steps);
	spinners_version = spinners_shader.version_create();
	for (int i = 0; i < STEPS; i++) {
		spinners_pipelines[i] = RD::get_singleton()->compute_pipeline_create(spinners_shader.version_get_shader(spinners_version, i));
	}
	spinners_buffer = RD::get_singleton()->uniform_buffer_create(sizeof(SpinnersData));
}

BcDlssInputs::~BcDlssInputs() {
	hudless_from.unref();
	motion_shader.version_free(motion_version);
	mask_shader.version_free(mask_version);
	spinners_shader.version_free(spinners_version);
	RD::get_singleton()->free_rid(spinners_buffer);
	singleton = nullptr;
}
