/**************************************************************************/
/*  bc_upscaler.cpp                                                       */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_upscaler.h"

#include "core/math/math_funcs.h"
#include "core/typedefs.h"

#include <atomic>

static std::atomic<int> upscaler_mode{ BcStreamline::MODE_AUTO };
static std::atomic<float> upscaler_scale{ 0.0f };
static std::atomic<uint64_t> upscaler_counter{ 1 };
static std::atomic<float> upscaler_project_scale{ 1.0f };

void BcUpscaler::set_mode(int p_mode) {
	upscaler_mode = CLAMP(p_mode, (int)BcStreamline::MODE_AUTO, (int)BcStreamline::MODE_PERFORMANCE);
	BcStreamline::set_mode(p_mode);
	upscaler_counter++;
}

int BcUpscaler::get_mode_choice() {
	return upscaler_mode;
}

void BcUpscaler::set_scale(float p_scale) {
	upscaler_scale = p_scale <= 0.0f ? 0.0f : CLAMP(p_scale, 0.34f, 1.0f);
	BcStreamline::set_scale(p_scale);
	upscaler_counter++;
}

uint64_t BcUpscaler::get_choice_counter() {
	return upscaler_counter + BcStreamline::get_choice_counter();
}

bool BcUpscaler::active(float p_project_scale) {
	upscaler_project_scale = p_project_scale;
	BcStreamline::set_project_scale(p_project_scale);
	if (BcStreamline::get_mode() != BcStreamline::MODE_OFF) {
		return true;
	}
	return own_active();
}

float BcUpscaler::get_scale() {
	if (BcStreamline::get_mode() != BcStreamline::MODE_OFF) {
		return BcStreamline::get_scale();
	}
	if (upscaler_scale > 0.0f) {
		return upscaler_scale;
	}
	switch (upscaler_mode) {
		case BcStreamline::MODE_AUTO:
			return CLAMP((float)upscaler_project_scale, 0.34f, 1.0f);
		case BcStreamline::MODE_QUALITY:
			return 2.0f / 3.0f;
		case BcStreamline::MODE_BALANCED:
			return 0.58f;
		case BcStreamline::MODE_PERFORMANCE:
			return 0.5f;
		default:
			return 1.0f;
	}
}

#ifdef WINDOWS_ENABLED

#include "core/config/bc_switch.h"
#include "core/os/os.h"
#include "core/string/print_string.h"
#include "core/string/ustring.h"
#include "core/templates/local_vector.h"

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include "drivers/vulkan/godot_vulkan.h"

// The parts of the two libraries that are used here, described again. Their own headers aren't needed to build.
//
// FSR SDK 2.4, "FSR API": every description starts with a type and a pointer to the next one.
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
typedef uint32_t (*Query)(void **p_context, Header *r_description);
typedef uint32_t (*Dispatch)(void **p_context, const Header *p_description);

} // namespace fsr

// XeSS SDK 3.0, super resolution on Vulkan.
namespace xess {

struct Size {
	uint32_t width = 0;
	uint32_t height = 0;
};

struct Version {
	uint16_t major = 0;
	uint16_t minor = 0;
	uint16_t patch = 0;
	uint16_t reserved = 0;
};

struct Image {
	VkImageView view = VK_NULL_HANDLE;
	VkImage image = VK_NULL_HANDLE;
	VkImageSubresourceRange range = {};
	VkFormat format = VK_FORMAT_UNDEFINED;
	uint32_t width = 0;
	uint32_t height = 0;
};

struct Init {
	Size out;
	int quality = 0;
	uint32_t flags = 0;
	uint32_t creation_mask = 0;
	uint32_t visible_mask = 0;
	VkDeviceMemory buffer_memory = VK_NULL_HANDLE;
	uint64_t buffer_offset = 0;
	VkDeviceMemory texture_memory = VK_NULL_HANDLE;
	uint64_t texture_offset = 0;
	VkPipelineCache cache = VK_NULL_HANDLE;
};

struct Execute {
	Image color;
	Image motion;
	Image depth;
	Image exposure;
	Image mask;
	Image output;
	float jitter_x = 0.0f;
	float jitter_y = 0.0f;
	float exposure_scale = 1.0f;
	uint32_t reset = 0;
	uint32_t in_width = 0;
	uint32_t in_height = 0;
	Size places[6]; // Where the image starts in each texture.
};

enum : uint32_t {
	FLAG_DEPTH_INVERTED = 1 << 1,
	FLAG_AUTO_EXPOSURE = 1 << 8,
};

// From fine to coarse: native, ultra quality plus, ultra quality, quality, balanced, performance, ultra performance.
static const int QUALITIES[7] = { 106, 105, 104, 103, 102, 101, 100 };

typedef void (*Message)(const char *p_text, int p_level);
typedef int (*GetVersion)(Version *r_version);
typedef int (*InstanceExtensions)(uint32_t *r_count, const char *const **r_names, uint32_t *r_api);
typedef int (*DeviceExtensions)(VkInstance p_instance, VkPhysicalDevice p_physical_device, uint32_t *r_count, const char *const **r_names);
typedef int (*DeviceFeatures)(VkInstance p_instance, VkPhysicalDevice p_physical_device, void **r_features);
typedef int (*Create)(VkInstance p_instance, VkPhysicalDevice p_physical_device, VkDevice p_device, void **r_context);
typedef int (*Destroy)(void *p_context);
typedef int (*Start)(void *p_context, const Init *p_init);
typedef int (*Run)(void *p_context, VkCommandBuffer p_command_buffer, const Execute *p_execute);
typedef int (*SetScale)(void *p_context, float p_x, float p_y);
typedef int (*Resolution)(void *p_context, const Size *p_out, int p_quality, Size *r_best, Size *r_min, Size *r_max);
typedef int (*Logging)(void *p_context, int p_level, Message p_message);

} // namespace xess

static struct {
	fsr::Create fsr_create = nullptr;
	fsr::Destroy fsr_destroy = nullptr;
	fsr::Query fsr_query = nullptr;
	fsr::Dispatch fsr_dispatch = nullptr;

	xess::GetVersion xess_version = nullptr;
	xess::InstanceExtensions xess_instance_extensions = nullptr;
	xess::DeviceExtensions xess_device_extensions = nullptr;
	xess::DeviceFeatures xess_device_features = nullptr;
	xess::Create xess_create = nullptr;
	xess::Destroy xess_destroy = nullptr;
	xess::Start xess_init = nullptr;
	xess::Run xess_execute = nullptr;
	xess::SetScale xess_motion_scale = nullptr;
	xess::Resolution xess_resolution = nullptr;
	xess::Logging xess_logging = nullptr;
} lib;

static HMODULE lib_dll = nullptr;
static int kind = BcUpscaler::KIND_NONE; // What is loaded.
static VkInstance instance = VK_NULL_HANDLE;
static VkPhysicalDevice physical_device = VK_NULL_HANDLE;
static VkDevice device = VK_NULL_HANDLE;
static uint32_t instance_version = VK_API_VERSION_1_2;
static std::atomic<bool> usable{ false };
static std::atomic<int> errors{ 0 };
static CharString lib_message;
static CharString version;

static void *context = nullptr;
static fsr::Size context_in;
static fsr::Size context_out;
static int context_quality = 0;

// The GPU can still be busy with a context for a few frames after the last use.
struct Retired {
	void *context = nullptr;
	int frames = 0;
};
static LocalVector<Retired> retired;
static const int FRAMES_TO_WAIT = 8;

static void _report_upscaler(const String &p_text) {
	lib_message = p_text.utf8();
	print_line("BCUPSCALER " + p_text);
}

static void _give_up(const String &p_text) {
	usable = false;
	upscaler_counter++;
	_report_upscaler(p_text + ", continuing without");
}

static bool _wants_log() {
	static const bool everything = OS::get_singleton()->get_environment("BOULDERCAT_UPSCALER_LOG") == "1";
	return everything;
}

static void _log_lib(const String &p_text) {
	static std::atomic<int> count{ 0 };
	if (_wants_log() || count.fetch_add(1) < 25) {
		print_line("BCUPSCALER library: " + p_text.strip_edges());
	}
}

static void _fsr_message(uint32_t p_type, const wchar_t *p_text) {
	_log_lib(String::utf16((const char16_t *)p_text));
}

static void _xess_message(const char *p_text, int p_level) {
	_log_lib(String::utf8(p_text));
}

template <typename T>
static bool _from_lib(const char *p_name, T &r_function) {
	r_function = reinterpret_cast<T>((void *)GetProcAddress(lib_dll, p_name));
	return r_function != nullptr;
}

static String _path(const char *p_folder, const char *p_file) {
	return OS::get_singleton()->get_executable_path().get_base_dir().path_join(p_folder).path_join(p_file).replace_char('/', '\\');
}

static bool _file_exists(const String &p_path) {
	return GetFileAttributesW((LPCWSTR)p_path.utf16().get_data()) != INVALID_FILE_ATTRIBUTES;
}

static bool _load_lib(int p_kind) {
	const String path = p_kind == BcUpscaler::KIND_FSR ? _path("fsr", "amd_fidelityfx_loader_vk.dll") : _path("xess", "libxess.dll");
	lib_dll = LoadLibraryExW((LPCWSTR)path.utf16().get_data(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
	if (!lib_dll) {
		_report_upscaler(vformat("%s doesn't load (Windows error %d)", path.get_file(), (int)GetLastError()));
		return false;
	}
	bool complete = true;
	if (p_kind == BcUpscaler::KIND_FSR) {
		complete = _from_lib("ffxCreateContext", lib.fsr_create) && complete;
		complete = _from_lib("ffxDestroyContext", lib.fsr_destroy) && complete;
		complete = _from_lib("ffxQuery", lib.fsr_query) && complete;
		complete = _from_lib("ffxDispatch", lib.fsr_dispatch) && complete;
	} else {
		complete = _from_lib("xessGetVersion", lib.xess_version) && complete;
		complete = _from_lib("xessVKGetRequiredInstanceExtensions", lib.xess_instance_extensions) && complete;
		complete = _from_lib("xessVKGetRequiredDeviceExtensions", lib.xess_device_extensions) && complete;
		complete = _from_lib("xessVKGetRequiredDeviceFeatures", lib.xess_device_features) && complete;
		complete = _from_lib("xessVKCreateContext", lib.xess_create) && complete;
		complete = _from_lib("xessDestroyContext", lib.xess_destroy) && complete;
		complete = _from_lib("xessVKInit", lib.xess_init) && complete;
		complete = _from_lib("xessVKExecute", lib.xess_execute) && complete;
		complete = _from_lib("xessSetVelocityScale", lib.xess_motion_scale) && complete;
		complete = _from_lib("xessGetOptimalInputResolution", lib.xess_resolution) && complete;
		_from_lib("xessSetLoggingCallback", lib.xess_logging);
	}
	if (!complete) {
		_report_upscaler(path.get_file() + " lacks functions, other version than this engine expects");
		FreeLibrary(lib_dll);
		lib_dll = nullptr;
		return false;
	}
	return true;
}

// Extensions and features that FSR looks for. It asks what the card can do and then expects that to be on.
struct Feature {
	VkStructureType type;
	const char *extension;
	uint32_t count; // Of VkBool32 in the structure.
	uint32_t wanted; // One bit each.
};

static const Feature FSR_FEATURES[] = {
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FLOAT16_INT8_FEATURES, VK_KHR_SHADER_FLOAT16_INT8_EXTENSION_NAME, 2, 0b11 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_8BIT_STORAGE_FEATURES, VK_KHR_8BIT_STORAGE_EXTENSION_NAME, 3, 0b111 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DESCRIPTOR_INDEXING_FEATURES, VK_EXT_DESCRIPTOR_INDEXING_EXTENSION_NAME, 20, 0xfffff },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TIMELINE_SEMAPHORE_FEATURES, VK_KHR_TIMELINE_SEMAPHORE_EXTENSION_NAME, 1, 0b1 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_BUFFER_DEVICE_ADDRESS_FEATURES, VK_KHR_BUFFER_DEVICE_ADDRESS_EXTENSION_NAME, 3, 0b1 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_MEMORY_MODEL_FEATURES, VK_KHR_VULKAN_MEMORY_MODEL_EXTENSION_NAME, 3, 0b11 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_SUBGROUP_EXTENDED_TYPES_FEATURES, VK_KHR_SHADER_SUBGROUP_EXTENDED_TYPES_EXTENSION_NAME, 1, 0b1 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SCALAR_BLOCK_LAYOUT_FEATURES, VK_EXT_SCALAR_BLOCK_LAYOUT_EXTENSION_NAME, 1, 0b1 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SEPARATE_DEPTH_STENCIL_LAYOUTS_FEATURES, VK_KHR_SEPARATE_DEPTH_STENCIL_LAYOUTS_EXTENSION_NAME, 1, 0b1 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_SIZE_CONTROL_FEATURES, VK_EXT_SUBGROUP_SIZE_CONTROL_EXTENSION_NAME, 2, 0b11 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SYNCHRONIZATION_2_FEATURES, VK_KHR_SYNCHRONIZATION_2_EXTENSION_NAME, 1, 0b1 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MAINTENANCE_4_FEATURES, VK_KHR_MAINTENANCE_4_EXTENSION_NAME, 1, 0b1 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ZERO_INITIALIZE_WORKGROUP_MEMORY_FEATURES, VK_KHR_ZERO_INITIALIZE_WORKGROUP_MEMORY_EXTENSION_NAME, 1, 0b1 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_DEMOTE_TO_HELPER_INVOCATION_FEATURES, VK_EXT_SHADER_DEMOTE_TO_HELPER_INVOCATION_EXTENSION_NAME, 1, 0b1 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_INTEGER_DOT_PRODUCT_FEATURES, VK_KHR_SHADER_INTEGER_DOT_PRODUCT_EXTENSION_NAME, 1, 0b1 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_COMPUTE_SHADER_DERIVATIVES_FEATURES_KHR, VK_KHR_COMPUTE_SHADER_DERIVATIVES_EXTENSION_NAME, 2, 0b11 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_COOPERATIVE_MATRIX_FEATURES_KHR, VK_KHR_COOPERATIVE_MATRIX_EXTENSION_NAME, 2, 0b1 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FLOAT8_FEATURES_EXT, VK_EXT_SHADER_FLOAT8_EXTENSION_NAME, 2, 0b11 },
	{ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_COHERENT_MEMORY_FEATURES_AMD, VK_AMD_DEVICE_COHERENT_MEMORY_EXTENSION_NAME, 1, 0b1 },
};

static const char *FSR_EXTENSIONS[] = {
	VK_KHR_DEDICATED_ALLOCATION_EXTENSION_NAME,
	VK_KHR_GET_MEMORY_REQUIREMENTS_2_EXTENSION_NAME,
	VK_AMD_BUFFER_MARKER_EXTENSION_NAME,
};

// Everything the changed VkDeviceCreateInfo points to. Stays until the device exists.
struct Additions {
	LocalVector<const char *> names;
	LocalVector<uint64_t *> structures;
	VkPhysicalDeviceFeatures2 features = {};
};
static Additions additions;

static VkBool32 *_bools(VkBaseOutStructure *p_structure) {
	return (VkBool32 *)(p_structure + 1);
}

static void _add_name(const char *p_name) {
	for (const char *name : additions.names) {
		if (strcmp(name, p_name) == 0) {
			return;
		}
	}
	additions.names.push_back(p_name);
}

static bool _has(const LocalVector<VkExtensionProperties> &p_available, const char *p_name) {
	for (const VkExtensionProperties &e : p_available) {
		if (strcmp(e.extensionName, p_name) == 0) {
			return true;
		}
	}
	return false;
}

static void _fsr_wishes(const LocalVector<VkExtensionProperties> &p_available) {
	for (const char *name : FSR_EXTENSIONS) {
		if (_has(p_available, name)) {
			_add_name(name);
		}
	}

	VkPhysicalDeviceFeatures can = {};
	vkGetPhysicalDeviceFeatures(physical_device, &can);
	VkPhysicalDeviceFeatures &on = additions.features.features;
	on.shaderInt16 |= can.shaderInt16;
	on.shaderInt64 |= can.shaderInt64;
	on.shaderStorageImageReadWithoutFormat |= can.shaderStorageImageReadWithoutFormat;
	on.shaderStorageImageWriteWithoutFormat |= can.shaderStorageImageWriteWithoutFormat;

	for (const Feature &feature : FSR_FEATURES) {
		if (!_has(p_available, feature.extension)) {
			continue;
		}
		VkBaseOutStructure *own = (VkBaseOutStructure *)memalloc(sizeof(VkBaseOutStructure) + 32 * sizeof(VkBool32));
		memset((void *)own, 0, sizeof(VkBaseOutStructure) + 32 * sizeof(VkBool32));
		own->sType = feature.type;
		VkPhysicalDeviceFeatures2 question = {};
		question.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2;
		question.pNext = own;
		vkGetPhysicalDeviceFeatures2(physical_device, &question);

		bool any = false;
		for (uint32_t i = 0; i < feature.count; i++) {
			if (!(feature.wanted & (1u << i))) {
				_bools(own)[i] = VK_FALSE;
			}
			any = any || _bools(own)[i];
		}
		if (!any) {
			memfree(own);
			continue;
		}
		_add_name(feature.extension);

		// The engine may already ask for the same structure. Two of a kind aren't allowed.
		VkBaseOutStructure *there = (VkBaseOutStructure *)additions.features.pNext;
		while (there && there->sType != feature.type) {
			there = there->pNext;
		}
		if (there) {
			for (uint32_t i = 0; i < feature.count; i++) {
				_bools(there)[i] |= _bools(own)[i];
			}
			memfree(own);
			continue;
		}
		own->pNext = (VkBaseOutStructure *)additions.features.pNext;
		additions.features.pNext = own;
		additions.structures.push_back((uint64_t *)own);
	}
}

// XeSS adds the structures that hold everything of Vulkan 1.2 and 1.3. The engine uses the older ones with a few features
// each, and the same feature may not be in two structures. So those move to the large ones.
static void _fold() {
	VkPhysicalDeviceVulkan12Features *in_12 = nullptr;
	VkPhysicalDeviceVulkan13Features *in_13 = nullptr;
	for (VkBaseOutStructure *s = (VkBaseOutStructure *)additions.features.pNext; s; s = s->pNext) {
		if (s->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES) {
			in_12 = (VkPhysicalDeviceVulkan12Features *)s;
		} else if (s->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES) {
			in_13 = (VkPhysicalDeviceVulkan13Features *)s;
		}
	}
	VkBaseOutStructure *previous = (VkBaseOutStructure *)&additions.features;
	while (previous->pNext) {
		VkBaseOutStructure *s = previous->pNext;
		bool moved = false;
		if (in_12 && s->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FLOAT16_INT8_FEATURES) {
			const VkPhysicalDeviceShaderFloat16Int8Features &o = *(const VkPhysicalDeviceShaderFloat16Int8Features *)s;
			in_12->shaderFloat16 |= o.shaderFloat16;
			in_12->shaderInt8 |= o.shaderInt8;
			moved = true;
		} else if (in_12 && s->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_BUFFER_DEVICE_ADDRESS_FEATURES) {
			in_12->bufferDeviceAddress |= ((const VkPhysicalDeviceBufferDeviceAddressFeatures *)s)->bufferDeviceAddress;
			moved = true;
		} else if (in_12 && s->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_MEMORY_MODEL_FEATURES) {
			const VkPhysicalDeviceVulkanMemoryModelFeatures &o = *(const VkPhysicalDeviceVulkanMemoryModelFeatures *)s;
			in_12->vulkanMemoryModel |= o.vulkanMemoryModel;
			in_12->vulkanMemoryModelDeviceScope |= o.vulkanMemoryModelDeviceScope;
			moved = true;
		} else if (in_13 && s->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PIPELINE_CREATION_CACHE_CONTROL_FEATURES) {
			in_13->pipelineCreationCacheControl |= ((const VkPhysicalDevicePipelineCreationCacheControlFeatures *)s)->pipelineCreationCacheControl;
			moved = true;
		}
		if (moved) {
			previous->pNext = s->pNext;
		} else {
			previous = s;
		}
	}
}

static bool _xess_wishes() {
	uint32_t count = 0;
	const char *const *names = nullptr;
	uint32_t api = 0;
	int result = lib.xess_instance_extensions(&count, &names, &api);
	if (result < 0 || count > 0 || api > instance_version) {
		_report_upscaler(vformat("XeSS can't use this Vulkan driver (code %d)", result));
		return false;
	}
	result = lib.xess_device_extensions(instance, physical_device, &count, &names);
	if (result < 0) {
		_report_upscaler(vformat("XeSS can't use this GPU or driver (code %d)", result));
		return false;
	}
	for (uint32_t i = 0; i < count; i++) {
		_add_name(names[i]);
	}
	void *chain = &additions.features;
	result = lib.xess_device_features(instance, physical_device, &chain);
	if (result < 0 || chain != &additions.features) {
		_report_upscaler(vformat("XeSS can't use the features of this GPU (code %d)", result));
		return false;
	}
	_fold();
	return true;
}

static void _forget_additions() {
	for (uint64_t *structure : additions.structures) {
		memfree(structure);
	}
	additions.structures.clear();
	additions.names.clear();
}

static bool _has_fsr() {
	static BcSwitch setting("fsr", true);
	return setting.enabled() && _file_exists(_path("fsr", "amd_fidelityfx_loader_vk.dll")) && _file_exists(_path("fsr", "amd_fidelityfx_upscaler_vk.dll"));
}

static bool _has_xess() {
	static BcSwitch setting("xess", true);
	return setting.enabled() && _file_exists(_path("xess", "libxess.dll"));
}

uint32_t BcUpscaler::api_version(uint32_t p_usual, uint32_t p_available) {
	instance_version = p_usual;
	if (_has_xess() && p_usual < VK_API_VERSION_1_3 && p_available >= VK_API_VERSION_1_3) {
		instance_version = VK_API_VERSION_1_3; // Current versions of XeSS ask for it.
	}
	return instance_version;
}

bool BcUpscaler::wishes(void *p_instance, void *p_physical_device, uint32_t p_vendor, void *p_create_info) {
	if (device || kind != KIND_NONE) {
		return false; // Only the first device, the one that draws.
	}
	if (OS::get_singleton()->get_current_rendering_method() != "forward_plus") {
		return false;
	}
	const bool has_fsr = _has_fsr();
	const bool has_xess = _has_xess();
	if (!has_fsr && !has_xess) {
		return false;
	}

	instance = (VkInstance)p_instance;
	physical_device = (VkPhysicalDevice)p_physical_device;
	VkPhysicalDeviceProperties properties = {};
	vkGetPhysicalDeviceProperties(physical_device, &properties);
	if (properties.apiVersion < VK_API_VERSION_1_2 || !vkGetPhysicalDeviceFeatures2) {
		_report_upscaler("the graphics driver is too old: FSR and XeSS need Vulkan 1.2");
		return false;
	}
	uint32_t count = 0;
	vkEnumerateDeviceExtensionProperties(physical_device, nullptr, &count, nullptr);
	LocalVector<VkExtensionProperties> available;
	available.resize(count);
	vkEnumerateDeviceExtensionProperties(physical_device, nullptr, &count, available.ptr());

	// NVIDIA cards that can do DLSS also have this extension, older ones don't.
	if (BcStreamline::is_loaded() && p_vendor == 0x10DE && _has(available, "VK_NV_cooperative_matrix")) {
		return false;
	}

	const bool intel = p_vendor == 0x8086;
	const int chosen = has_xess && (intel || !has_fsr) ? KIND_XESS : KIND_FSR;
	if (!_load_lib(chosen)) {
		return false;
	}

	VkDeviceCreateInfo &info = *(VkDeviceCreateInfo *)p_create_info;
	for (uint32_t i = 0; i < info.enabledExtensionCount; i++) {
		_add_name(info.ppEnabledExtensionNames[i]);
	}
	additions.features = {};
	additions.features.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2;
	additions.features.pNext = const_cast<void *>(info.pNext);
	if (info.pEnabledFeatures) {
		additions.features.features = *info.pEnabledFeatures;
	}

	if (chosen == KIND_XESS) {
		if (!_xess_wishes()) {
			_forget_additions();
			return false;
		}
	} else {
		_fsr_wishes(available);
	}
	kind = chosen;
	info.pNext = &additions.features;
	info.pEnabledFeatures = nullptr;
	info.enabledExtensionCount = additions.names.size();
	info.ppEnabledExtensionNames = additions.names.ptr();
	if (_wants_log()) {
		for (const char *name : additions.names) {
			print_line(String("BCUPSCALER extension ") + name);
		}
		for (const VkBaseOutStructure *s = (const VkBaseOutStructure *)info.pNext; s; s = s->pNext) {
			print_line(vformat("BCUPSCALER structure %d", (int)s->sType));
		}
	}
	return true;
}

void BcUpscaler::refused() {
	_report_upscaler("the graphics driver refuses what FSR or XeSS needs, continuing without");
	kind = KIND_NONE;
	_forget_additions();
}

void BcUpscaler::device_ready(void *p_device) {
	if (kind == KIND_NONE || device) {
		return;
	}
	_forget_additions();
	device = (VkDevice)p_device;
	usable = true;
	upscaler_counter++;
	if (kind == KIND_XESS) {
		xess::Version v;
		lib.xess_version(&v);
		version = vformat("%d.%d.%d", v.major, v.minor, v.patch).utf8();
	}
	_report_upscaler(vformat("%s is ready", kind == KIND_FSR ? "FSR" : "XeSS"));
}

static void _destroy(void *p_context) {
	if (kind == BcUpscaler::KIND_FSR) {
		lib.fsr_destroy(&p_context, nullptr);
	} else {
		lib.xess_destroy(p_context);
	}
}

static void _retire() {
	if (context) {
		retired.push_back({ context, FRAMES_TO_WAIT });
		context = nullptr;
	}
}

void BcUpscaler::shutdown(void *p_device) {
	if (!device || p_device != device) {
		return;
	}
	_retire();
	for (const Retired &r : retired) {
		_destroy(r.context);
	}
	retired.clear();
	usable = false;
	device = VK_NULL_HANDLE;
	kind = KIND_NONE;
}

bool BcUpscaler::own_active() {
	if (!usable || upscaler_mode == BcStreamline::MODE_OFF || BcStreamline::get_mode() != BcStreamline::MODE_OFF) {
		return false;
	}
	// Above 1 the project draws more pixels than the screen has. That is not work for an upscaler.
	return upscaler_mode != BcStreamline::MODE_AUTO || upscaler_project_scale <= 1.0001f;
}

int BcUpscaler::get_kind() {
	if (BcStreamline::get_mode() != BcStreamline::MODE_OFF) {
		return KIND_DLSS;
	}
	return own_active() ? kind : (int)KIND_NONE;
}

const char *BcUpscaler::get_version() {
	return own_active() && version.length() ? version.get_data() : "";
}

const char *BcUpscaler::get_message() {
	return lib_message.length() ? lib_message.get_data() : "";
}

// Some drivers also give the functions for names in debugging tools when those are off. FSR then uses them each frame.
static VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL _device_function(VkDevice p_device, const char *p_name) {
	return strstr(p_name, "DebugUtils") ? nullptr : vkGetDeviceProcAddr(p_device, p_name);
}

static bool _fsr_configure(fsr::Size p_in, fsr::Size p_out) {
	fsr::CreateVersion made_for;
	made_for.header.type = fsr::TYPE_CREATE_VERSION;
	made_for.version = fsr::VERSION;
	fsr::CreateVulkan vulkan;
	vulkan.header.type = fsr::TYPE_CREATE_VULKAN;
	vulkan.header.next = &made_for.header;
	vulkan.device = device;
	vulkan.physical_device = physical_device;
	vulkan.get_device_proc_addr = &_device_function;
	fsr::CreateUpscale create;
	create.header.type = fsr::TYPE_CREATE_UPSCALE;
	create.header.next = &vulkan.header;
	create.flags = fsr::FLAG_HDR | fsr::FLAG_DEPTH_INVERTED | fsr::FLAG_AUTO_EXPOSURE | fsr::FLAG_DYNAMIC_RESOLUTION | (_wants_log() ? fsr::FLAG_CHECK : 0u);
	create.max_in = p_out; // So that another scale needs no new context.
	create.max_out = p_out;
	create.message = &_fsr_message;

	const uint32_t result = lib.fsr_create(&context, &create.header, nullptr);
	if (result != 0 || !context) {
		context = nullptr;
		_give_up(vformat("FSR doesn't start (code %d)", (int)result));
		return false;
	}
	fsr::QueryProvider provider;
	provider.header.type = fsr::TYPE_QUERY_PROVIDER;
	if (lib.fsr_query(&context, &provider.header) == 0 && provider.name) {
		version = CharString(provider.name);
	}
	_report_upscaler(vformat("FSR %s, %d x %d to %d x %d", String(version.get_data()), p_in.width, p_in.height, p_out.width, p_out.height));
	return true;
}

static bool _xess_fits(void *p_context, int p_quality, fsr::Size p_in, fsr::Size p_out) {
	const xess::Size out = { p_out.width, p_out.height };
	xess::Size best;
	xess::Size least;
	xess::Size most;
	return lib.xess_resolution(p_context, &out, p_quality, &best, &least, &most) >= 0 && p_in.width >= least.width && p_in.height >= least.height && p_in.width <= most.width && p_in.height <= most.height;
}

static bool _xess_configure(fsr::Size p_in, fsr::Size p_out) {
	int result = lib.xess_create(instance, physical_device, device, &context);
	if (result < 0 || !context) {
		context = nullptr;
		_give_up(vformat("XeSS doesn't start (code %d)", result));
		return false;
	}
	if (lib.xess_logging) {
		lib.xess_logging(context, _wants_log() ? 0 : 2, &_xess_message);
	}
	context_quality = 0;
	for (int quality : xess::QUALITIES) {
		if (_xess_fits(context, quality, p_in, p_out)) {
			context_quality = quality;
			break;
		}
	}
	if (context_quality == 0) {
		_give_up(vformat("XeSS can't go from %d x %d to %d x %d", p_in.width, p_in.height, p_out.width, p_out.height));
		return false;
	}
	xess::Init init;
	init.out = { p_out.width, p_out.height };
	init.quality = context_quality;
	init.flags = xess::FLAG_DEPTH_INVERTED | xess::FLAG_AUTO_EXPOSURE;
	// It sends its network to the GPU itself, on a queue of the engine.
	BcUpscaler::lock_queues(true);
	result = lib.xess_init(context, &init);
	BcUpscaler::lock_queues(false);
	if (result < 0) {
		_give_up(vformat("XeSS refuses the setting (code %d)", result));
		return false;
	}
	_report_upscaler(vformat("XeSS %s, %d x %d to %d x %d, quality %d", String(version.get_data()), p_in.width, p_in.height, p_out.width, p_out.height, context_quality));
	return true;
}

bool BcUpscaler::configure(uint32_t p_in_width, uint32_t p_in_height, uint32_t p_out_width, uint32_t p_out_height) {
	for (uint32_t i = 0; i < retired.size();) {
		if (--retired[i].frames > 0) {
			i++;
			continue;
		}
		_destroy(retired[i].context);
		retired.remove_at(i);
	}
	if (!own_active()) {
		return false;
	}

	const fsr::Size in = { p_in_width, p_in_height };
	const fsr::Size out = { p_out_width, p_out_height };
	if (context && out.width == context_out.width && out.height == context_out.height) {
		if (in.width == context_in.width && in.height == context_in.height) {
			return true;
		}
		if (kind == KIND_FSR || _xess_fits(context, context_quality, in, out)) {
			context_in = in;
			return true;
		}
	}
	_retire();
	context_in = in;
	context_out = out;
	return kind == KIND_FSR ? _fsr_configure(in, out) : _xess_configure(in, out);
}

static fsr::Resource _fsr_resource(const BcStreamline::Texture &p_texture, bool p_writing = false) {
	fsr::Resource r;
	r.image = (void *)p_texture.image;
	r.type = fsr::TEXTURE_2D;
	r.width = p_texture.width;
	r.height = p_texture.height;
	r.depth = 1;
	r.mipmaps = 1;
	r.usage = p_writing ? fsr::USAGE_WRITE : 0u;
	r.state = p_writing ? fsr::STATE_WRITE : fsr::STATE_READ;
	switch ((VkFormat)p_texture.format) {
		case VK_FORMAT_R16G16B16A16_SFLOAT:
			r.format = 4;
			break;
		case VK_FORMAT_A2B10G10R10_UNORM_PACK32:
			r.format = 17;
			break;
		case VK_FORMAT_R16G16_SFLOAT:
			r.format = 18;
			break;
		case VK_FORMAT_R32_SFLOAT:
			r.format = 28;
			break;
		case VK_FORMAT_D32_SFLOAT:
			r.format = 28;
			r.usage |= fsr::USAGE_DEPTH;
			break;
		case VK_FORMAT_D32_SFLOAT_S8_UINT:
			r.format = 28;
			r.usage |= fsr::USAGE_DEPTH | fsr::USAGE_STENCIL;
			break;
		case VK_FORMAT_D24_UNORM_S8_UINT:
			r.format = 8; // R32_UINT stands for 24 bits of depth.
			r.usage |= fsr::USAGE_DEPTH | fsr::USAGE_STENCIL;
			break;
		default:
			r.format = 0;
			break;
	}
	return r;
}

static xess::Image _xess_image(const BcStreamline::Texture &p_texture, bool p_depth = false) {
	xess::Image r;
	r.view = (VkImageView)p_texture.view;
	r.image = (VkImage)p_texture.image;
	r.range.aspectMask = p_depth && p_texture.format != VK_FORMAT_R32_SFLOAT ? VK_IMAGE_ASPECT_DEPTH_BIT : VK_IMAGE_ASPECT_COLOR_BIT;
	r.range.levelCount = 1;
	r.range.layerCount = 1;
	r.format = (VkFormat)p_texture.format;
	r.width = p_texture.width;
	r.height = p_texture.height;
	return r;
}

void BcUpscaler::execute(void *p_command_buffer, const Frame &p_frame) {
	if (!context) {
		return;
	}
	const uint32_t width = p_frame.color.width;
	const uint32_t height = p_frame.color.height;
	int result = 0;
	if (kind == KIND_FSR) {
		fsr::DispatchUpscale d;
		d.header.type = fsr::TYPE_DISPATCH_UPSCALE;
		d.command_buffer = p_command_buffer;
		d.color = _fsr_resource(p_frame.color);
		d.depth = _fsr_resource(p_frame.depth);
		d.motion = _fsr_resource(p_frame.motion);
		d.output = _fsr_resource(p_frame.output, true);
		d.jitter = { p_frame.jitter[0], p_frame.jitter[1] };
		d.motion_scale = { (float)width, (float)height };
		d.in = { width, height };
		d.out = { p_frame.output.width, p_frame.output.height };
		d.delta_ms = p_frame.delta_ms;
		d.reset = p_frame.reset;
		d.near_plane = p_frame.near_plane;
		d.far_plane = p_frame.far_plane;
		d.fov = p_frame.fov;
		result = (int)lib.fsr_dispatch(&context, &d.header);
	} else {
		xess::Execute e;
		e.color = _xess_image(p_frame.color);
		e.motion = _xess_image(p_frame.motion);
		e.depth = _xess_image(p_frame.depth, true);
		e.output = _xess_image(p_frame.output);
		e.jitter_x = CLAMP(p_frame.jitter[0], -0.5f, 0.5f);
		e.jitter_y = CLAMP(p_frame.jitter[1], -0.5f, 0.5f);
		e.reset = p_frame.reset;
		e.in_width = width;
		e.in_height = height;
		lib.xess_motion_scale(context, (float)width, (float)height);
		result = MIN(0, lib.xess_execute(context, (VkCommandBuffer)p_command_buffer, &e));
	}
	if (result == 0) {
		errors = 0;
	} else if (errors.fetch_add(1) == 4) {
		_give_up(vformat("%s stops after 5 errors (code %d)", kind == KIND_FSR ? "FSR" : "XeSS", result));
	}
}

#else // WINDOWS_ENABLED

uint32_t BcUpscaler::api_version(uint32_t p_usual, uint32_t p_available) {
	return p_usual;
}
bool BcUpscaler::wishes(void *p_instance, void *p_physical_device, uint32_t p_vendor, void *p_create_info) {
	return false;
}
void BcUpscaler::refused() {}
void BcUpscaler::device_ready(void *p_device) {}
void BcUpscaler::shutdown(void *p_device) {}
bool BcUpscaler::own_active() {
	return false;
}
int BcUpscaler::get_kind() {
	return BcStreamline::get_mode() != BcStreamline::MODE_OFF ? (int)KIND_DLSS : (int)KIND_NONE;
}
const char *BcUpscaler::get_version() {
	return "";
}
const char *BcUpscaler::get_message() {
	return "only on Windows";
}
bool BcUpscaler::configure(uint32_t p_in_width, uint32_t p_in_height, uint32_t p_out_width, uint32_t p_out_height) {
	return false;
}
void BcUpscaler::execute(void *p_command_buffer, const Frame &p_frame) {}

#endif // WINDOWS_ENABLED
