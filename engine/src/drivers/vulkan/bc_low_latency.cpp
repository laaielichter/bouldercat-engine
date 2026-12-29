/**************************************************************************/
/*  bc_low_latency.cpp                                                      */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#ifdef VULKAN_ENABLED

#include "bc_low_latency.h"

#include "core/config/bc_switch.h"
#include "core/os/mutex.h"
#include "drivers/vulkan/godot_vulkan.h"

#include <atomic>

static BcSwitch low_latency_switch("low_latency", true);

static Mutex lag_mutex; // Not while the device goes away.
static VkDevice lag_device = VK_NULL_HANDLE;
static PFN_vkAntiLagUpdateAMD lag_update = nullptr;
static std::atomic<bool> lag_chosen{ false };
static std::atomic<bool> lag_running{ false };
static uint64_t lag_main_frame = 0; // Main thread only.
static bool lag_main_told = false; // Did the driver hear of this frame?
static std::atomic<uint64_t> lag_render_frame{ 0 }; // 0 when the driver didn't.

static void _lag_tell(VkAntiLagModeAMD p_mode, const VkAntiLagPresentationInfoAMD *p_moment) {
	VkAntiLagDataAMD data = {};
	data.sType = VK_STRUCTURE_TYPE_ANTI_LAG_DATA_AMD;
	data.mode = p_mode;
	data.maxFPS = 0; // No limit from here. The engine has its own.
	data.pPresentationInfo = p_moment;
	lag_update(lag_device, &data);
}

static void _lag_tell(VkAntiLagStageAMD p_stage, uint64_t p_frame) {
	VkAntiLagPresentationInfoAMD moment = {};
	moment.sType = VK_STRUCTURE_TYPE_ANTI_LAG_PRESENTATION_INFO_AMD;
	moment.stage = p_stage;
	moment.frameIndex = p_frame;
	_lag_tell(VK_ANTI_LAG_MODE_ON_AMD, &moment);
}

void BcLowLatency::device_ready(void *p_device, void *p_update) {
	if (lag_update || !p_update || !low_latency_switch.enabled()) {
		return; // Only the first device, the one that draws.
	}
	lag_device = (VkDevice)p_device;
	lag_update = (PFN_vkAntiLagUpdateAMD)p_update;
}

void BcLowLatency::shutdown() {
	MutexLock lock(lag_mutex);
	lag_update = nullptr;
	lag_device = VK_NULL_HANDLE;
	lag_running = false;
}

bool BcLowLatency::available() {
	return lag_update != nullptr;
}

void BcLowLatency::set_enabled(bool p_enabled) {
	lag_chosen = p_enabled;
}

bool BcLowLatency::is_running() {
	return lag_running;
}

void BcLowLatency::begin_frame() {
	lag_main_told = false;
	if (!lag_update) {
		return;
	}
	if (lag_chosen) {
		lag_main_frame++;
		_lag_tell(VK_ANTI_LAG_STAGE_INPUT_AMD, lag_main_frame);
		lag_main_told = true;
		lag_running = true;
	} else if (lag_running) {
		_lag_tell(VK_ANTI_LAG_MODE_DRIVER_CONTROL_AMD, nullptr); // Back to what the player set in the driver.
		lag_running = false;
	}
}

void BcLowLatency::end_simulation() {
	lag_render_frame = lag_main_told ? lag_main_frame : 0;
}

void BcLowLatency::before_present() {
	const uint64_t frame = lag_render_frame.exchange(0); // Once per frame, also with several windows.
	if (frame == 0) {
		return;
	}
	MutexLock lock(lag_mutex);
	if (lag_update) {
		_lag_tell(VK_ANTI_LAG_STAGE_PRESENT_AMD, frame);
	}
}

#endif // VULKAN_ENABLED
