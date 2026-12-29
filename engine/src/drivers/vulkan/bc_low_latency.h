/**************************************************************************/
/*  bc_low_latency.h                                                        */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include <cstdint>

// Shorter time between the mouse and the picture, on AMD cards: Anti-Lag 2, through the Vulkan extension VK_AMD_anti_lag. No
// files are needed, it is part of the driver. The driver holds back the start of a frame until the graphics card is nearly
// ready for it, so that the input is as fresh as possible. On NVIDIA, Reflex does this: bc_streamline.h.
class BcLowLatency {
public:
	static void device_ready(void *p_device, void *p_update); // p_update: vkAntiLagUpdateAMD, or nullptr if the driver has none.
	static void shutdown();

	static bool available();
	static void set_enabled(bool p_enabled); // Any thread. Off by default: then the setting in the driver counts.
	static bool is_running(); // Was it used in the last frame?

	static void begin_frame(); // Main thread, just before the input is read. May wait.
	static void end_simulation(); // Main thread, when the frame goes to the renderer.
	static void before_present(); // Render thread, for the frame that is shown now.
};
