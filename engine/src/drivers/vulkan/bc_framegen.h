/**************************************************************************/
/*  bc_framegen.h                                                         */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "drivers/vulkan/bc_streamline.h"

// Frame generation of AMD: a made-up frame between every two real ones. For cards that use FSR (bc_upscaler.h).
//
// Only does something with amd_fidelityfx_framegeneration_vk.dll in the folder `fsr`, and only after a script turned it
// on. Then AMD's swapchain takes the place of the regular one: it shows the frames from a thread of its own, on queues of
// its own. Off means the regular swapchain, so it costs nothing.
class BcFramegen {
public:
	struct Queue {
		void *queue = nullptr; // VkQueue
		uint32_t family = 0;
		uint32_t flags = 0; // VkQueueFlags
		bool can_present = false;
	};

	// Script, any thread.
	static bool available();
	static void set_enabled(bool p_enabled);
	static bool is_enabled();
	static void set_paused(bool p_paused); // For menus and loading screens.
	static bool is_running(); // Were frames generated just now?
	static double get_presented_fps(); // Real and generated together, 0 if it doesn't run.
	static const char *get_message();

	// The driver.
	static uint32_t queues_per_family(uint32_t p_vendor); // How many to ask for. The engine itself uses one.
	static bool wants_swapchain(uint64_t p_surface); // Only the first window.
	// p_info: VkSwapchainCreateInfoKHR. p_submit: vkQueueSubmit for the game's queue, with the lock of the engine.
	static bool swapchain_create(void *p_physical_device, void *p_device, const void *p_info, const Queue &p_game, const Queue *p_free, uint32_t p_free_count, void *p_submit, void *r_swapchain);
	static void swapchain_free(void *p_device);
	static int32_t get_images(void *p_device, uint64_t p_swapchain, uint32_t *r_count, void *r_images);
	static int32_t acquire(void *p_device, uint64_t p_swapchain, void *p_semaphore, uint32_t *r_index);
	static int32_t present(void *p_queue, const void *p_present_info);

	// Per frame, render thread.
	static bool active(); // Are the inputs needed?
	static void camera(const BcStreamline::Camera &p_camera, float p_delta_ms);
	static void textures(void *p_command_buffer, const BcStreamline::Texture &p_depth, const BcStreamline::Texture &p_motion, const BcStreamline::Texture &p_hudless, const BcStreamline::ScreenRegion &p_on_screen);
};
