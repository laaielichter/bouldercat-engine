/**************************************************************************/
/*  bc_streamline.h                                                       */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include <stdint.h>

// NVIDIA Streamline: DLSS/DLAA, Frame Generation and Reflex.
//
// Only does something when there is a folder `dlss` next to the executable with sl.interposer.dll and NVIDIA's plugins.
// Without that folder, without an RTX card or with the switch "dlss" off, everything is drawn exactly as without this
// file.
//
// Only the functions that Streamline really needs go through its DLL (creating the device, swapchain, present).
// Everything else goes straight to the driver, so draw commands cost no extra processor time.
class BcStreamline {
public:
	enum Mode {
		MODE_AUTO = -1,
		MODE_OFF = 0,
		MODE_DLAA = 1,
		MODE_QUALITY = 2,
		MODE_BALANCED = 3,
		MODE_PERFORMANCE = 4,
	};

	struct Texture {
		uint64_t image = 0; // VkImage
		uint64_t view = 0; // VkImageView
		uint32_t layout = 0; // VkImageLayout at the moment of use
		uint32_t format = 0; // VkFormat
		uint32_t usage = 0; // VkImageUsageFlags
		uint32_t width = 0;
		uint32_t height = 0;
	};

	struct RayGuides { // What Ray Reconstruction wants to know besides the usual.
		Texture albedo;
		Texture specular;
		Texture normals; // With how rough the surface is in the fourth channel.
		Texture distance; // image is 0: there are no reflections.
		float world_to_view[16] = {};
		float view_to_world[16] = {};
	};

	struct ScreenRegion { // Where the image is on the screen.
		uint32_t left = 0;
		uint32_t top = 0;
		uint32_t width = 0;
		uint32_t height = 0;
		bool is_part = false; // It doesn't fill the whole screen.
	};

	// Matrices as Projection stores them: four columns one after the other, without jitter.
	struct Camera {
		float view_to_clip[16] = {};
		float clip_to_view[16] = {};
		float clip_to_previous[16] = {};
		float previous_to_clip[16] = {};
		float jitter[2] = {};
		float place[3] = {};
		float up[3] = {};
		float right[3] = {};
		float forward[3] = {};
		float near_plane = 0.05f;
		float far_plane = 4000.0f;
		float fov = 1.0f;
		float ratio = 1.0f;
		bool reset = false;
	};

	// Loading, before and during creation of the Vulkan device.
	static void preload(); // Very early during startup: loads NVIDIA's files on a separate thread.
	static void end_preload(); // Before OS is gone: that thread uses it.
	static void load();
	static void *hook(const char *p_name, void *p_original, void *p_instance, void *p_device = nullptr);
	static bool is_loaded();
	static bool matches_vendor(uint32_t p_vendor); // Before the device is created. False: use the regular vkCreateDevice.
	static void device_ready(void *p_physical_device, void *p_device);
	static void shutdown(void *p_device);
	static void *command_buffer(uint64_t p_id); // VkCommandBuffer behind a CommandBufferID of the driver.

	static bool can_dlss();
	static bool can_framegen();
	static bool can_reconstruct_rays(); // DLSS Ray Reconstruction.
	static bool can_reflex();
	static int framegen_max(); // How many frames can be generated between two real ones, 0 if it isn't possible.

	// Choices. They apply from the next frame.
	static void set_mode(int p_mode);
	static int get_mode_choice();
	static int get_mode(); // What is really running, so never MODE_AUTO.
	static void set_scale(float p_scale); // 0 = the scale of the mode.
	static float get_scale();
	static void set_project_scale(float p_scale); // Render thread. What MODE_AUTO uses if set_scale() chose nothing.
	static void set_model(int p_model); // DLSS model: 0 = what NVIDIA chooses for this mode, 11 = K, 12 = L, 13 = M.
	static int get_model();
	static void set_framegen(int p_count); // -1 = choose automatically, 0 = off, 1 = 2x, 2 = 3x, 3 = 4x.
	static int get_framegen_choice();
	static int get_framegen(); // How many are generated right now.
	static void set_framegen_paused(bool p_pause); // For menus and loading screens.
	static void set_reflex(int p_state); // 0 off, 1 on, 2 on with boost.
	static int get_reflex();
	static void set_target_fps(int p_fps); // 0 = no limit.
	static int get_target_fps();
	static double get_real_fps();
	static double get_presented_fps();
	static void set_ray_reconstruction(bool p_enabled);
	static bool ray_reconstruction_active();
	static const char *get_rays_reason(); // "on", or why it doesn't run.
	static uint64_t get_choice_counter(); // Changes when the internal resolution has to be determined again.
	static const char *get_message();
	static const char *get_framegen_reason();

	static bool wants_no_vsync(); // Frame Generation can't be combined with V-Sync under Vulkan.
	static bool swapchain_outdated(); // True once after that has changed.

	// Per frame, main thread.
	static void begin_frame();
	static void end_simulation();
	// Per frame, render thread.
	static void begin_rendering();
	static void camera(const Camera &p_camera);
	static bool dlss_configure(uint32_t p_out_width, uint32_t p_out_height);
	static void dlss_execute(void *p_command_buffer, const Texture &p_color, const Texture &p_depth, const Texture &p_motion, const Texture &p_out);
	// In the place of dlss_execute(). False: it didn't work, so do that after all.
	static bool rays_execute(void *p_command_buffer, const Texture &p_color, const Texture &p_depth, const Texture &p_motion, const Texture &p_out, const RayGuides &p_guides);
	static bool framegen_active(); // Do the image without HUD and the HUD mask have to be made?
	static void framegen_textures(void *p_command_buffer, const Texture &p_depth, const Texture &p_motion, const Texture &p_hudless, const Texture &p_hud_mask, const ScreenRegion &p_on_screen);
	static void before_present();
	static void after_present();
	static void gpu_time(double p_ms); // Our own measurement of a whole frame. With Frame Generation, NVIDIA's includes the waiting.
	static void waited(uint64_t p_usec); // Time the processor stood still waiting for the GPU or the screen.
};
