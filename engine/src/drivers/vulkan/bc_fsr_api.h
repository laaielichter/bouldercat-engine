/**************************************************************************/
/*  bc_fsr_api.h                                                          */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "drivers/vulkan/bc_streamline.h"
#include "drivers/vulkan/godot_vulkan.h"

// The parts of the FSR SDK 2.4 that are used here, described again. AMD's own headers aren't needed to build.
//
// In the "FSR API" every description starts with a type and a pointer to the next one.
namespace fsr {

struct Header {
	uint64_t type = 0;
	Header *next = nullptr;
};

struct Size {
	uint32_t width = 0;
	uint32_t height = 0;
};

struct Pair {
	float x = 0.0f;
	float y = 0.0f;
};

struct Resource {
	void *image = nullptr;
	uint32_t type = 0;
	uint32_t format = 0;
	uint32_t width = 0;
	uint32_t height = 0;
	uint32_t depth = 0;
	uint32_t mipmaps = 0;
	uint32_t flags = 0;
	uint32_t usage = 0;
	uint32_t state = 0;
};

typedef void (*Message)(uint32_t p_type, const wchar_t *p_text);

struct CreateUpscale {
	Header header;
	uint32_t flags = 0;
	Size max_in;
	Size max_out;
	Message message = nullptr;
};

struct CreateVersion {
	Header header;
	uint32_t version = 0;
};

struct CreateVulkan {
	Header header;
	VkDevice device = VK_NULL_HANDLE;
	VkPhysicalDevice physical_device = VK_NULL_HANDLE;
	PFN_vkGetDeviceProcAddr get_device_proc_addr = nullptr;
};

struct QueryProvider {
	Header header;
	uint64_t id = 0;
	const char *name = nullptr;
};

struct DispatchUpscale {
	Header header;
	void *command_buffer = nullptr;
	Resource color;
	Resource depth;
	Resource motion;
	Resource exposure;
	Resource reactive;
	Resource composition;
	Resource output;
	Pair jitter;
	Pair motion_scale;
	Size in;
	Size out;
	bool sharpen = false;
	float sharpness = 0.0f;
	float delta_ms = 0.0f;
	float pre_exposure = 1.0f;
	bool reset = false;
	float near_plane = 0.0f;
	float far_plane = 0.0f;
	float fov = 0.0f;
	float meters = 1.0f;
	uint32_t flags = 0;
};

// Frame generation.

struct Rect {
	int32_t left = 0;
	int32_t top = 0;
	int32_t width = 0;
	int32_t height = 0;
};

typedef VkResult (*Submit)(uint32_t p_count, const VkSubmitInfo *p_submits, VkFence p_fence);

struct QueueInfo {
	VkQueue queue = VK_NULL_HANDLE;
	uint32_t family = 0;
	Submit submit = nullptr; // For a queue that others use too.
};

struct CreateSwapchain {
	Header header;
	VkPhysicalDevice physical_device = VK_NULL_HANDLE;
	VkDevice device = VK_NULL_HANDLE;
	VkSwapchainKHR *swapchain = nullptr;
	VkAllocationCallbacks *allocator = nullptr;
	VkSwapchainCreateInfoKHR info = {};
	QueueInfo game;
	QueueInfo compute;
	QueueInfo present;
	QueueInfo acquire;
};

struct QuerySwapchainFunctions {
	Header header;
	VkResult (*create)(VkDevice, const VkSwapchainCreateInfoKHR *, const VkAllocationCallbacks *, VkSwapchainKHR *, void *) = nullptr;
	void (*destroy)(VkDevice, VkSwapchainKHR, const VkAllocationCallbacks *, void *) = nullptr;
	PFN_vkGetSwapchainImagesKHR get_images = nullptr;
	PFN_vkAcquireNextImageKHR acquire = nullptr;
	PFN_vkQueuePresentKHR present = nullptr;
	PFN_vkSetHdrMetadataEXT hdr = nullptr;
	uint64_t (*count)(VkSwapchainKHR) = nullptr;
};

struct CreateFramegen {
	Header header;
	uint32_t flags = 0;
	Size out;
	Size max_in;
	uint32_t format = 0;
};

struct CreateFramegenHudless {
	Header header;
	uint32_t format = 0;
};

struct DispatchFramegen {
	Header header;
	void *command_buffer = nullptr;
	Resource color;
	Resource outputs[4];
	uint32_t count = 0;
	bool reset = false;
	uint32_t transfer = 0;
	float luminance[2] = {};
	Rect rect;
	uint64_t frame = 0;
};

typedef uint32_t (*PresentCallback)(void *p_description, void *p_self);
typedef uint32_t (*FramegenCallback)(DispatchFramegen *p_description, void *p_self);

struct ConfigureFramegen {
	Header header;
	VkSwapchainKHR swapchain = VK_NULL_HANDLE;
	PresentCallback on_present = nullptr;
	void *on_present_self = nullptr;
	FramegenCallback on_generate = nullptr;
	void *on_generate_self = nullptr;
	bool enabled = false;
	bool async = false;
	Resource hudless;
	uint32_t flags = 0;
	bool only_generated = false;
	Rect rect;
	uint64_t frame = 0;
};

struct PrepareFramegen {
	Header header;
	uint64_t frame = 0;
	uint32_t flags = 0;
	void *command_buffer = nullptr;
	Size in;
	Pair jitter;
	Pair motion_scale;
	float delta_ms = 0.0f;
	bool reset = false;
	float near_plane = 0.0f;
	float far_plane = 0.0f;
	float fov = 0.0f;
	float meters = 1.0f;
	Resource depth;
	Resource motion;
	float place[3] = {};
	float up[3] = {};
	float right[3] = {};
	float forward[3] = {};
};

enum : uint64_t {
	TYPE_CREATE_FRAMEGEN = 0x00020001,
	TYPE_CONFIGURE_FRAMEGEN = 0x00020002,
	TYPE_CREATE_FRAMEGEN_HUDLESS = 0x00020009,
	TYPE_PREPARE_FRAMEGEN = 0x0002000c,
	TYPE_CREATE_FRAMEGEN_VERSION = 0x0002000e,
	TYPE_CREATE_SWAPCHAIN = 0x00040001,
	TYPE_QUERY_SWAPCHAIN_FUNCTIONS = 0x00040005,
	TYPE_CREATE_SWAPCHAIN_VERSION = 0x0004000a,
};

enum : uint32_t {
	FRAMEGEN_VERSION = (4u << 22) | 2u,
	SWAPCHAIN_VERSION = 4u << 22,
	FRAMEGEN_FLAG_DEPTH_INVERTED = 1 << 3,
	FRAMEGEN_FLAG_HDR = 1 << 5,
	FRAMEGEN_FLAG_CHECK = 1 << 6,
};

enum : uint64_t {
	TYPE_CREATE_UPSCALE = 0x00010000,
	TYPE_DISPATCH_UPSCALE = 0x00010001,
	TYPE_CREATE_VERSION = 0x0001000b,
	TYPE_CREATE_VULKAN = 0x01000003,
	TYPE_QUERY_PROVIDER = 6,
};

enum : uint32_t {
	VERSION = (4u << 22) | (1u << 12) | 2u, // The version these descriptions belong to.
	FLAG_HDR = 1 << 0,
	FLAG_DEPTH_INVERTED = 1 << 3,
	FLAG_AUTO_EXPOSURE = 1 << 5,
	FLAG_DYNAMIC_RESOLUTION = 1 << 6,
	FLAG_CHECK = 1 << 7,
	TEXTURE_2D = 2,
	STATE_WRITE = 1 << 1,
	STATE_READ = 1 << 2,
	USAGE_WRITE = 1 << 1,
	USAGE_DEPTH = 1 << 2,
	USAGE_STENCIL = 1 << 5,
};

typedef uint32_t (*Create)(void **r_context, Header *p_description, const void *p_memory);
typedef uint32_t (*Destroy)(void **p_context, const void *p_memory);
typedef uint32_t (*Configure)(void **p_context, const Header *p_description);
typedef uint32_t (*Query)(void **p_context, Header *r_description);
typedef uint32_t (*Dispatch)(void **p_context, const Header *p_description);

Resource resource(const BcStreamline::Texture &p_texture, bool p_writing = false);
uint32_t format(VkFormat p_format);

// Some drivers also give the functions for names in debugging tools when those are off. FSR then uses them each frame.
VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL device_function(VkDevice p_device, const char *p_name);

} // namespace fsr
