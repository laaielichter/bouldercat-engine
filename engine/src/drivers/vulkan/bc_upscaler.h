/**************************************************************************/
/*  bc_upscaler.h                                                         */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "drivers/vulkan/bc_streamline.h"

#include <stdint.h>

// AMD FSR and Intel XeSS, next to NVIDIA DLSS (bc_streamline.h), and the choice between the three.
//
// Only does something when AMD's files are in a folder `fsr`, or Intel's in a folder `xess`, next to the executable.
// Without them everything is drawn exactly as without this file.
//
// At most one of the two is used, chosen by the card: Intel gets XeSS, all others FSR, and if only one of them is there
// it is that one. A card that can do DLSS uses that. After an error the image comes from FSR 2 in the engine again.
class BcUpscaler {
public:
	enum Kind {
		KIND_NONE = 0, // FSR 2 of the engine, or whatever the project chose.
		KIND_DLSS = 1,
		KIND_FSR = 2,
		KIND_XESS = 3,
	};

	struct Frame {
		BcStreamline::Texture color;
		BcStreamline::Texture depth;
		BcStreamline::Texture motion; // Fraction of the image, from now to the previous frame.
		BcStreamline::Texture output;
		float jitter[2] = {}; // Pixels.
		float near_plane = 0.05f;
		float far_plane = 4000.0f;
		float fov = 1.0f; // Vertical, in radians.
		float delta_ms = 16.0f;
		bool reset = false;
	};

	// Creating the device. wishes() adds the extensions and features the chosen library needs to a VkDeviceCreateInfo.
	// Returns true if it changed something; if the device can't be created then, call refused() and try without.
	static uint32_t api_version(uint32_t p_usual, uint32_t p_available); // Of Vulkan, for creating the instance.
	static bool wishes(void *p_instance, void *p_physical_device, uint32_t p_vendor, void *p_create_info);
	static void refused();
	static void device_ready(void *p_device);
	static void shutdown(void *p_device);
	static void lock_queues(bool p_lock); // In rendering_device_driver_vulkan.cpp.

	// What draws the main view: DLSS, FSR, XeSS or none of them.
	static int get_kind();
	static const char *get_version(); // Of the part that is running, for instance 4.1.2.
	static const char *get_message();
	static void *fsr_library(); // HMODULE of the loader of AMD, nullptr if this card doesn't use FSR.

	// Choices, the same modes as DLSS. MODE_AUTO follows the scaling_3d_scale of the project.
	static void set_mode(int p_mode);
	static int get_mode_choice();
	static void set_scale(float p_scale); // 0 = the scale of the mode.

	// For the main view, render thread.
	static bool active(float p_project_scale); // Does DLSS, FSR or XeSS make the image?
	static float get_scale(); // Of the last question to active().
	static uint64_t get_choice_counter(); // Changes when the internal resolution has to be determined again.

	static bool own_active(); // FSR or XeSS, not DLSS.
	static bool configure(uint32_t p_in_width, uint32_t p_in_height, uint32_t p_out_width, uint32_t p_out_height);
	static void execute(void *p_command_buffer, const Frame &p_frame);
};
