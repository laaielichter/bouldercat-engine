/**************************************************************************/
/*  bc_framegen.cpp                                                       */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_framegen.h"

#ifdef WINDOWS_ENABLED

#include "bc_upscaler.h"

#include "core/config/bc_switch.h"
#include "core/os/os.h"
#include "core/string/print_string.h"
#include "core/string/ustring.h"

#include <atomic>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include "drivers/vulkan/bc_fsr_api.h"

// One structure, because Godot's fast build puts this file together with others.
static struct {
	fsr::Create create = nullptr;
	fsr::Destroy destroy = nullptr;
	fsr::Configure configure = nullptr;
	fsr::Query query = nullptr;
	fsr::Dispatch dispatch = nullptr;

	std::atomic<bool> choice{ false };
	std::atomic<bool> pause_choice{ false };
	std::atomic<bool> broken{ false };
	std::atomic<bool> running{ false };
	std::atomic<double> presented_fps{ 0.0 };
	CharString message;

	// Render thread.
	VkPhysicalDevice physical_device = VK_NULL_HANDLE;
	VkDevice device = VK_NULL_HANDLE;
	VkSwapchainKHR swapchain = VK_NULL_HANDLE;
	VkFormat swapchain_format = VK_FORMAT_UNDEFINED;
	fsr::Size swapchain_size;
	fsr::QuerySwapchainFunctions functions;
	void *swapchain_context = nullptr;
	void *context = nullptr;
	uint32_t context_hudless = 0;
	uint64_t frame = 0;
	bool prepared = false; // This frame has everything.
	bool prepared_before = false;
	BcStreamline::Camera view;
	float delta_ms = 16.0f;
} fg;

static void _framegen_tell(const String &p_text) {
	fg.message = p_text.utf8();
	print_line("BCFRAMEGEN " + p_text);
}

static void _framegen_stop_for_good(const String &p_text) {
	fg.broken = true; // The driver then goes back to a regular swapchain.
	fg.running = false;
	_framegen_tell(p_text + ", continuing without");
}

// Only for testing. Added together: 1 shows only the generated frames, 2 draws what AMD calls the debug view, 4 lets the
// library check everything.
static int _framegen_trial() {
	static const int state = OS::get_singleton()->get_environment("BOULDERCAT_FRAMEGEN_TRIAL").to_int();
	return state;
}

static bool _framegen_has_files() {
	static BcSwitch setting("fsr_framegen", true);
	static const bool there = GetFileAttributesW((LPCWSTR)OS::get_singleton()->get_executable_path().get_base_dir().path_join("fsr/amd_fidelityfx_framegeneration_vk.dll").replace_char('/', '\\').utf16().get_data()) != INVALID_FILE_ATTRIBUTES;
	return there && setting.enabled();
}

template <typename T>
static bool _framegen_find(HMODULE p_library, const char *p_name, T &r_function) {
	r_function = reinterpret_cast<T>((void *)GetProcAddress(p_library, p_name));
	return r_function != nullptr;
}

bool BcFramegen::available() {
	return !fg.broken && _framegen_has_files() && BcUpscaler::fsr_library();
}

void BcFramegen::set_enabled(bool p_enabled) {
	fg.choice = p_enabled;
}

bool BcFramegen::is_enabled() {
	return fg.choice;
}

void BcFramegen::set_paused(bool p_paused) {
	fg.pause_choice = p_paused;
}

bool BcFramegen::is_running() {
	return fg.running;
}

double BcFramegen::get_presented_fps() {
	return fg.running ? (double)fg.presented_fps : 0.0;
}

const char *BcFramegen::get_message() {
	return fg.message.length() ? fg.message.get_data() : "";
}

uint32_t BcFramegen::queues_per_family(uint32_t p_vendor) {
	if (!_framegen_has_files() || (BcStreamline::is_loaded() && p_vendor == 0x10DE)) {
		return 1;
	}
	return 4;
}

bool BcFramegen::wants_swapchain(uint64_t p_surface) {
	static uint64_t first = 0;
	if (first == 0) {
		first = p_surface;
	}
	return fg.choice && p_surface == first && available() && BcUpscaler::get_kind() == BcUpscaler::KIND_FSR;
}

static uint32_t _framegen_generate(fsr::DispatchFramegen *p_description, void *p_self) {
	p_description->reset = p_description->reset || fg.view.reset;
	return fg.dispatch(&fg.context, &p_description->header);
}

static uint32_t _framegen_configure(bool p_enabled, const fsr::Resource &p_hudless, const fsr::Rect &p_rect) {
	fsr::ConfigureFramegen c;
	c.header.type = fsr::TYPE_CONFIGURE_FRAMEGEN;
	c.swapchain = fg.swapchain;
	c.on_generate = p_enabled ? &_framegen_generate : nullptr;
	c.enabled = p_enabled;
	c.hudless = p_hudless;
	c.flags = (_framegen_trial() & 2) ? 1u << 2 : 0u;
	c.only_generated = p_enabled && (_framegen_trial() & 3);
	c.rect = p_rect;
	c.frame = fg.frame;
	return fg.configure(&fg.context, &c.header);
}

static void _framegen_free_context() {
	if (!fg.context) {
		return;
	}
	_framegen_configure(false, fsr::Resource(), fsr::Rect()); // Also waits until the last generated frame is done.
	fg.destroy(&fg.context, nullptr);
	fg.context = nullptr;
	fg.running = false;
}

// The present queue preferably draws and computes: then AMD puts the frame together there. Of the others, one only passes
// semaphores on and one isn't used, because generating happens between the frames of the game.
static bool _framegen_choose_queues(const BcFramegen::Queue *p_free, uint32_t p_free_count, int r_chosen[3]) {
	const uint32_t everything = VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT;
	r_chosen[0] = r_chosen[1] = r_chosen[2] = -1;
	for (uint32_t needed : { everything, (uint32_t)VK_QUEUE_COMPUTE_BIT }) {
		for (uint32_t i = 0; i < p_free_count && r_chosen[0] < 0; i++) {
			if (p_free[i].can_present && (p_free[i].flags & needed) == needed) {
				r_chosen[0] = i;
			}
		}
	}
	for (uint32_t i = 0; i < p_free_count && r_chosen[1] < 0; i++) {
		if ((int)i != r_chosen[0]) {
			r_chosen[1] = i;
		}
	}
	for (uint32_t i = 0; i < p_free_count && r_chosen[2] < 0; i++) {
		if ((int)i != r_chosen[0] && (int)i != r_chosen[1] && (p_free[i].flags & VK_QUEUE_COMPUTE_BIT)) {
			r_chosen[2] = i;
		}
	}
	return r_chosen[0] >= 0 && r_chosen[1] >= 0;
}

static fsr::QueueInfo _framegen_queue(const BcFramegen::Queue &p_queue) {
	fsr::QueueInfo q;
	q.queue = (VkQueue)p_queue.queue;
	q.family = p_queue.family;
	return q;
}

bool BcFramegen::swapchain_create(void *p_physical_device, void *p_device, const void *p_info, const Queue &p_game, const Queue *p_free, uint32_t p_free_count, void *p_submit, void *r_swapchain) {
	HMODULE library = (HMODULE)BcUpscaler::fsr_library();
	if (!library || fg.swapchain) {
		return false;
	}
	if (!_framegen_find(library, "ffxCreateContext", fg.create) || !_framegen_find(library, "ffxDestroyContext", fg.destroy) || !_framegen_find(library, "ffxConfigure", fg.configure) || !_framegen_find(library, "ffxQuery", fg.query) || !_framegen_find(library, "ffxDispatch", fg.dispatch)) {
		_framegen_stop_for_good("the FSR library lacks functions for frame generation");
		return false;
	}
	int chosen[3];
	if (!_framegen_choose_queues(p_free, p_free_count, chosen)) {
		_framegen_stop_for_good(vformat("this graphics card has too few queues for frame generation (%d free)", p_free_count));
		return false;
	}

	fg.physical_device = (VkPhysicalDevice)p_physical_device;
	fg.device = (VkDevice)p_device;
	fsr::CreateVersion made_for;
	made_for.header.type = fsr::TYPE_CREATE_SWAPCHAIN_VERSION;
	made_for.version = fsr::SWAPCHAIN_VERSION;
	fsr::CreateSwapchain create;
	create.header.type = fsr::TYPE_CREATE_SWAPCHAIN;
	create.header.next = &made_for.header;
	create.physical_device = fg.physical_device;
	create.device = fg.device;
	create.swapchain = &fg.swapchain;
	create.info = *(const VkSwapchainCreateInfoKHR *)p_info;
	create.game = _framegen_queue(p_game);
	create.game.submit = (fsr::Submit)p_submit;
	create.present = _framegen_queue(p_free[chosen[0]]);
	create.acquire = _framegen_queue(p_free[chosen[1]]);
	if (chosen[2] >= 0) {
		create.compute = _framegen_queue(p_free[chosen[2]]);
	}
	uint32_t result = fg.create(&fg.swapchain_context, &create.header, nullptr);
	if (result != 0 || !fg.swapchain) {
		fg.swapchain = VK_NULL_HANDLE;
		fg.swapchain_context = nullptr;
		_framegen_stop_for_good(vformat("the swapchain of AMD doesn't start (code %d)", (int)result));
		return false;
	}
	fg.functions = fsr::QuerySwapchainFunctions();
	fg.functions.header.type = fsr::TYPE_QUERY_SWAPCHAIN_FUNCTIONS;
	result = fg.query(&fg.swapchain_context, &fg.functions.header);
	// Without these it can't even be removed again.
	CRASH_COND_MSG(result != 0 || !fg.functions.destroy || !fg.functions.get_images || !fg.functions.acquire || !fg.functions.present, "The FSR library gives a swapchain without its functions.");
	fg.swapchain_format = create.info.imageFormat;
	fg.swapchain_size = { create.info.imageExtent.width, create.info.imageExtent.height };
	fg.prepared = fg.prepared_before = false;
	*(VkSwapchainKHR *)r_swapchain = fg.swapchain;
	_framegen_tell(vformat("ready, %d x %d", fg.swapchain_size.width, fg.swapchain_size.height));
	return true;
}

void BcFramegen::swapchain_free(void *p_device) {
	if (!fg.swapchain) {
		return;
	}
	_framegen_free_context();
	fg.destroy(&fg.swapchain_context, nullptr);
	fg.functions.destroy((VkDevice)p_device, fg.swapchain, nullptr, (void *)fg.swapchain);
	fg.swapchain = VK_NULL_HANDLE;
	fg.swapchain_context = nullptr;
	fg.running = false;
}

int32_t BcFramegen::get_images(void *p_device, uint64_t p_swapchain, uint32_t *r_count, void *r_images) {
	return fg.functions.get_images((VkDevice)p_device, (VkSwapchainKHR)p_swapchain, r_count, (VkImage *)r_images);
}

int32_t BcFramegen::acquire(void *p_device, uint64_t p_swapchain, void *p_semaphore, uint32_t *r_index) {
	return fg.functions.acquire((VkDevice)p_device, (VkSwapchainKHR)p_swapchain, UINT64_MAX, *(const VkSemaphore *)p_semaphore, VK_NULL_HANDLE, r_index);
}

static void _framegen_count_frames() {
	static uint64_t since = 0;
	static uint64_t count_then = 0;
	const uint64_t now = OS::get_singleton()->get_ticks_usec();
	const uint64_t count = fg.functions.count ? fg.functions.count(fg.swapchain) : 0;
	if (count < count_then || since == 0) { // Another swapchain.
		since = now;
		count_then = count;
	} else if (now - since >= 500000) {
		fg.presented_fps = (count - count_then) * 1000000.0 / (now - since);
		since = now;
		count_then = count;
	}
}

int32_t BcFramegen::present(void *p_queue, const void *p_present_info) {
	if (!fg.prepared) {
		// A menu, or a frame without a camera: only the real one.
		fg.frame++;
		if (fg.context && fg.prepared_before) {
			_framegen_configure(false, fsr::Resource(), fsr::Rect());
		}
	}
	if (fg.running != fg.prepared) {
		fg.running = fg.prepared;
		if (OS::get_singleton()->get_environment("BOULDERCAT_UPSCALER_LOG") == "1") {
			print_line(fg.prepared ? "BCFRAMEGEN on" : "BCFRAMEGEN waiting");
		}
	}
	fg.prepared_before = fg.prepared;
	fg.prepared = false;
	const VkResult result = fg.functions.present((VkQueue)p_queue, (const VkPresentInfoKHR *)p_present_info);
	_framegen_count_frames();
	return result;
}

bool BcFramegen::active() {
	return fg.swapchain && fg.choice && !fg.broken && !fg.pause_choice;
}

void BcFramegen::camera(const BcStreamline::Camera &p_camera, float p_delta_ms) {
	fg.view = p_camera;
	fg.delta_ms = p_delta_ms;
}

static bool _framegen_start_context(uint32_t p_hudless) {
	if (fg.context && fg.context_hudless == p_hudless) {
		return true;
	}
	_framegen_free_context();
	fsr::CreateVersion made_for;
	made_for.header.type = fsr::TYPE_CREATE_FRAMEGEN_VERSION;
	made_for.version = fsr::FRAMEGEN_VERSION;
	fsr::CreateVulkan vulkan;
	vulkan.header.type = fsr::TYPE_CREATE_VULKAN;
	vulkan.header.next = &made_for.header;
	vulkan.device = fg.device;
	vulkan.physical_device = fg.physical_device;
	vulkan.get_device_proc_addr = &fsr::device_function;
	fsr::CreateFramegenHudless hudless;
	hudless.header.type = fsr::TYPE_CREATE_FRAMEGEN_HUDLESS;
	hudless.header.next = &vulkan.header;
	hudless.format = p_hudless;
	fsr::CreateFramegen create;
	create.header.type = fsr::TYPE_CREATE_FRAMEGEN;
	create.header.next = p_hudless ? &hudless.header : &vulkan.header;
	create.flags = fsr::FRAMEGEN_FLAG_DEPTH_INVERTED | ((_framegen_trial() & 4) ? fsr::FRAMEGEN_FLAG_CHECK : 0u) | (fg.swapchain_format == VK_FORMAT_R16G16B16A16_SFLOAT ? fsr::FRAMEGEN_FLAG_HDR : 0u);
	create.out = fg.swapchain_size;
	create.max_in = fg.swapchain_size; // So that another scale needs no new context.
	create.format = fsr::format(fg.swapchain_format);
	const uint32_t result = fg.create(&fg.context, &create.header, nullptr);
	if (result != 0 || !fg.context) {
		fg.context = nullptr;
		_framegen_stop_for_good(vformat("frame generation of FSR doesn't start (code %d)", (int)result));
		return false;
	}
	fg.context_hudless = p_hudless;
	fsr::QueryProvider provider;
	provider.header.type = fsr::TYPE_QUERY_PROVIDER;
	const bool known = fg.query(&fg.context, &provider.header) == 0 && provider.name;
	_framegen_tell(vformat("frame generation %s, %d x %d", known ? provider.name : "of FSR", fg.swapchain_size.width, fg.swapchain_size.height));
	return true;
}

// 8 bits per color, 10 bits, or numbers with a point. The image without HUD has to be of the same kind as the screen.
static int _framegen_kind_of_format(uint32_t p_format) {
	return p_format == 4 ? 3 : (p_format == 17 ? 2 : (p_format >= 10 && p_format <= 15 ? 1 : 0));
}

void BcFramegen::textures(void *p_command_buffer, const BcStreamline::Texture &p_depth, const BcStreamline::Texture &p_motion, const BcStreamline::Texture &p_hudless, const BcStreamline::ScreenRegion &p_on_screen) {
	if (!active() || fg.prepared) {
		return;
	}
	// Its pixels have to lie exactly on those of the screen. Otherwise go without: then the HUD moves along with the world.
	const fsr::Resource without_hud = fsr::resource(p_hudless);
	const bool fits = p_on_screen.left == 0 && p_on_screen.top == 0 && _framegen_kind_of_format(without_hud.format) == _framegen_kind_of_format(fsr::format(fg.swapchain_format));
	if (!_framegen_start_context(fits ? without_hud.format : 0)) {
		return;
	}
	fg.frame++;
	fsr::Rect rect;
	rect.left = p_on_screen.left;
	rect.top = p_on_screen.top;
	rect.width = p_on_screen.width;
	rect.height = p_on_screen.height;
	uint32_t result = _framegen_configure(true, fits ? without_hud : fsr::Resource(), rect);
	if (result == 0) {
		fsr::PrepareFramegen p;
		p.header.type = fsr::TYPE_PREPARE_FRAMEGEN;
		p.frame = fg.frame;
		p.command_buffer = p_command_buffer;
		p.in = { p_depth.width, p_depth.height };
		p.jitter = { fg.view.jitter[0], fg.view.jitter[1] };
		p.motion_scale = { (float)p_motion.width, (float)p_motion.height };
		p.delta_ms = fg.delta_ms;
		p.reset = fg.view.reset || !fg.prepared_before;
		p.near_plane = fg.view.near_plane;
		p.far_plane = fg.view.far_plane;
		p.fov = fg.view.fov;
		p.depth = fsr::resource(p_depth);
		p.motion = fsr::resource(p_motion);
		for (int i = 0; i < 3; i++) {
			p.place[i] = fg.view.place[i];
			p.up[i] = fg.view.up[i];
			p.right[i] = fg.view.right[i];
			p.forward[i] = fg.view.forward[i];
		}
		result = fg.dispatch(&fg.context, &p.header);
	}
	if (result != 0) {
		_framegen_stop_for_good(vformat("frame generation of FSR refuses a frame (code %d)", (int)result));
		return;
	}
	fg.prepared = true;
}

#else // WINDOWS_ENABLED

bool BcFramegen::available() {
	return false;
}
void BcFramegen::set_enabled(bool p_enabled) {}
bool BcFramegen::is_enabled() {
	return false;
}
void BcFramegen::set_paused(bool p_paused) {}
bool BcFramegen::is_running() {
	return false;
}
double BcFramegen::get_presented_fps() {
	return 0.0;
}
const char *BcFramegen::get_message() {
	return "only on Windows";
}
uint32_t BcFramegen::queues_per_family(uint32_t p_vendor) {
	return 1;
}
bool BcFramegen::wants_swapchain(uint64_t p_surface) {
	return false;
}
bool BcFramegen::swapchain_create(void *p_physical_device, void *p_device, const void *p_info, const Queue &p_game, const Queue *p_free, uint32_t p_free_count, void *p_submit, void *r_swapchain) {
	return false;
}
void BcFramegen::swapchain_free(void *p_device) {}
int32_t BcFramegen::get_images(void *p_device, uint64_t p_swapchain, uint32_t *r_count, void *r_images) {
	return -1;
}
int32_t BcFramegen::acquire(void *p_device, uint64_t p_swapchain, void *p_semaphore, uint32_t *r_index) {
	return -1;
}
int32_t BcFramegen::present(void *p_queue, const void *p_present_info) {
	return -1;
}
bool BcFramegen::active() {
	return false;
}
void BcFramegen::camera(const BcStreamline::Camera &p_camera, float p_delta_ms) {}
void BcFramegen::textures(void *p_command_buffer, const BcStreamline::Texture &p_depth, const BcStreamline::Texture &p_motion, const BcStreamline::Texture &p_hudless, const BcStreamline::ScreenRegion &p_on_screen) {}

#endif // WINDOWS_ENABLED
