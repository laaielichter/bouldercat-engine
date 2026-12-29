/**************************************************************************/
/*  bc_streamline.cpp                                                     */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_streamline.h"

#if defined(WINDOWS_ENABLED) && __has_include("thirdparty/streamline/sl.h")

#include "core/config/bc_switch.h"
#include "core/config/bc_startup_log.h"
#include "core/os/mutex.h"
#include "core/io/file_access.h"
#include "core/os/os.h"
#include "core/string/print_string.h"
#include "core/string/ustring.h"
#include "core/templates/vector.h"

#include <atomic>
#include <cmath>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include "drivers/vulkan/godot_vulkan.h"

#include "thirdparty/streamline/sl.h"
#include "thirdparty/streamline/sl_consts.h"
#include "thirdparty/streamline/sl_dlss.h"
#include "thirdparty/streamline/sl_dlss_d.h"
#include "thirdparty/streamline/sl_dlss_g.h"
#include "thirdparty/streamline/sl_pcl.h"
#include "thirdparty/streamline/sl_reflex.h"

extern std::atomic<uint32_t> bc_paced_usec; // core/os/os.cpp

// Fixed identifier of the engine for NVIDIA's driver. Chosen at random, says nothing about the player.
static const char *PROJECT_ID = "d9579977-b9fc-4a58-9393-77fd26f7dbda";

static struct {
	PFun_slInit *slInit = nullptr;
	PFun_slShutdown *slShutdown = nullptr;
	PFun_slIsFeatureSupported *slIsFeatureSupported = nullptr;
	PFun_slEvaluateFeature *slEvaluateFeature = nullptr;
	PFun_slSetTagForFrame *slSetTagForFrame = nullptr;
	PFun_slSetConstants *slSetConstants = nullptr;
	PFun_slGetFeatureFunction *slGetFeatureFunction = nullptr;
	PFun_slGetNewFrameToken *slGetNewFrameToken = nullptr;
	PFN_vkGetInstanceProcAddr vkGetInstanceProcAddr = nullptr;
	PFN_vkGetDeviceProcAddr vkGetDeviceProcAddr = nullptr;

	PFun_slDLSSSetOptions *slDLSSSetOptions = nullptr;
	PFun_slDLSSGSetOptions *slDLSSGSetOptions = nullptr;
	PFun_slDLSSDSetOptions *slDLSSDSetOptions = nullptr;
	PFun_slDLSSGGetState *slDLSSGGetState = nullptr;
	PFun_slReflexSetOptions *slReflexSetOptions = nullptr;
	PFun_slReflexGetState *slReflexGetState = nullptr;
	PFun_slReflexSleep *slReflexSleep = nullptr;
	PFun_slPCLSetMarker *slPCLSetMarker = nullptr;
} f;

static const sl::ViewportHandle MAIN_VIEW(0);

static HMODULE dll = nullptr;
static void *image_device = nullptr; // VkDevice
static bool attempted = false;
static bool loaded = false; // slInit succeeded.
static bool with_framegen = false; // The plugin is loaded, so it sits in front of the swapchain.
static bool ok_dlss = false;
static bool ok_framegen = false;
static bool with_rays = false; // The files for Ray Reconstruction are there.
static bool ok_rays = false;
static std::atomic<bool> rays_choice{ false };
static std::atomic<bool> rays_broken{ false };
static std::atomic<uint64_t> rays_last{ 0 }; // When it last made a frame, in microseconds.
static bool ok_reflex = false;
static bool ok_pcl = false;
static int framegen_limit = 0;
static CharString message;

static std::atomic<int> mode_choice{ BcStreamline::MODE_AUTO };
static std::atomic<float> scale_choice{ 0.0f };
static std::atomic<float> project_scale{ 1.0f };
static std::atomic<int> model_choice{ 0 }; // sl::DLSSPreset, 0 = eDefault.
static std::atomic<int> framegen_choice{ -1 };
static std::atomic<bool> framegen_pause{ false };
static std::atomic<int> reflex_choice{ 1 };
static std::atomic<int> target_fps{ 0 };
static std::atomic<uint64_t> choice_counter{ 1 };
static std::atomic<bool> swapchain_changed{ false };
static std::atomic<int> dlss_errors{ 0 };
static std::atomic<bool> dlss_broken{ false };

static sl::FrameToken *main_token = nullptr;
static std::atomic<sl::FrameToken *> render_token{ nullptr };

static std::atomic<int> generated_frames{ 1 }; // What is chosen right now if Frame Generation is on.
static std::atomic<bool> camera_applied{ false };
static std::atomic<bool> textures_applied{ false };
static std::atomic<const char *> framegen_reason{ "no frame yet" }; // Why no frames are generated.
static std::atomic<bool> on_foreground{ true }; // NVIDIA generates no frames when the window isn't in the foreground.
static std::atomic<int> last_presented{ 0 };
static std::atomic<double> real_fps{ 0.0 };
static std::atomic<double> presented_fps{ 0.0 };
static std::atomic<uint64_t> presented_total{ 0 };
static uint32_t applied_limit = 0; // Only for the measurement line.
static std::atomic<double> gpu_ms{ 0.0 }; // See gpu_time().
static std::atomic<uint64_t> waited_total{ 0 }; // Microseconds, see waited().

// The early thread can't write to the log yet. load() adds those lines later.
static HANDLE early_thread = nullptr;
static std::atomic<bool> early_busy{ false };
static Mutex early_lock;
static Vector<String> early_lines;

static void _write(const String &p_rule) {
	if (early_busy) {
		MutexLock lock(early_lock);
		early_lines.push_back(p_rule);
		return;
	}
	print_line(p_rule);
}

static void _report(const String &p_text) {
	message = p_text.utf8();
	_write("BCDLSS " + p_text);
}

static void _sl_message(sl::LogType p_type, const char *p_text) {
	static std::atomic<int> count{ 0 };
	static const bool everything = OS::get_singleton()->get_environment("BOULDERCAT_DLSS_LOG") == "1";
	if (!everything && (p_type == sl::LogType::eInfo || count.fetch_add(1) >= 25)) {
		return;
	}
	_write(String("BCDLSS nvidia: ") + String::utf8(p_text).strip_edges());
}

static void _api_error(const sl::APIError &p_error) {
	static std::atomic<int> count{ 0 };
	if (count.fetch_add(1) < 10) {
		print_line(vformat("BCDLSS present error %d", (int)p_error.vkRes));
	}
}

template <typename T>
static bool _function(sl::Feature p_feature, const char *p_name, T *&r_function) {
	void *address = nullptr;
	if (f.slGetFeatureFunction(p_feature, p_name, address) != sl::Result::eOk || !address) {
		r_function = nullptr;
		return false;
	}
	r_function = reinterpret_cast<T *>(address);
	return true;
}

template <typename T>
static bool _from_dll(const char *p_name, T &r_function) {
	r_function = reinterpret_cast<T>((void *)GetProcAddress(dll, p_name));
	return r_function != nullptr;
}

// NVIDIA's files can't handle another card: they stop the whole program when the device is created.
static bool _has_nvidia() {
	if (OS::get_singleton()->get_environment("BOULDERCAT_DLSS_TRIAL").to_int() & 8) {
		return true; // Trial with a fake sl.interposer.dll.
	}
	DISPLAY_DEVICEW screen = {};
	screen.cb = sizeof(screen);
	for (DWORD i = 0; EnumDisplayDevicesW(nullptr, i, &screen, 0); i++) {
		if (String::utf16((const char16_t *)screen.DeviceID).to_upper().contains("VEN_10DE")) {
			return true;
		}
	}
	return false;
}

static void _load();

static DWORD WINAPI _early_load(LPVOID) {
	BcStartup::mark("NVIDIA: loading starts on its own thread");
	_load();
	BcStartup::mark("NVIDIA: loaded");
	return 0;
}

void BcStreamline::preload() {
	static BcSwitch setting("nvidia_preload", true);
	if (!setting.enabled() || early_thread) {
		return;
	}
	// Starts without a window or with another renderer don't need it.
	const String rule = String::utf16((const char16_t *)GetCommandLineW());
	for (const char *word : { "--headless", "--version", "--help", "--display-driver", "--rendering-driver", "--rendering-method" }) {
		if (rule.contains(word)) {
			return;
		}
	}
	early_busy = true;
	early_thread = CreateThread(nullptr, 0, _early_load, nullptr, 0, nullptr);
	if (!early_thread) {
		early_busy = false;
	}
}

// The thread asks OS for settings and folders, so OS has to stay until it is done.
void BcStreamline::end_preload() {
	if (early_thread) {
		WaitForSingleObject(early_thread, INFINITE);
		CloseHandle(early_thread);
		early_thread = nullptr;
	}
}

void BcStreamline::load() {
	if (attempted) {
		return;
	}
	attempted = true;

	if (!early_thread) {
		_load();
		return;
	}
	end_preload();
	early_busy = false;
	for (const String &rule : early_lines) {
		print_line(rule);
	}
	early_lines.clear();
}

static void _load() {
	static BcSwitch setting("dlss", true);
	static BcSwitch switch_fg("framegen", true);
	static BcSwitch switch_reflex("reflex", true);
	static BcSwitch switch_dlaa("dlaa", true); // Off: FSR 2 makes the image, Frame Generation and Reflex stay.
	static BcSwitch switch_quality("dlss_quality", false);
	static BcSwitch switch_model_m("dlss_model_m", false);
	static BcSwitch switch_model_l("dlss_model_l", false);
	if (!setting.enabled()) {
		return;
	}

	const String folder = OS::get_singleton()->get_executable_path().get_base_dir().path_join("dlss").replace_char('/', '\\');
	const Char16String folder_w = folder.utf16();
	const Char16String dll_w = (folder + "\\sl.interposer.dll").utf16();
	if (GetFileAttributesW((LPCWSTR)dll_w.get_data()) == INVALID_FILE_ATTRIBUTES) {
		return;
	}
	if (!_has_nvidia()) {
		_report("no NVIDIA GPU, continuing with FSR 2");
		return;
	}
	dll = LoadLibraryExW((LPCWSTR)dll_w.get_data(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
	if (!dll) {
		_report(vformat("sl.interposer.dll doesn't load (Windows error %d)", (int)GetLastError()));
		return;
	}

	bool complete = _from_dll("slInit", f.slInit);
	complete = _from_dll("slShutdown", f.slShutdown) && complete;
	complete = _from_dll("slIsFeatureSupported", f.slIsFeatureSupported) && complete;
	complete = _from_dll("slEvaluateFeature", f.slEvaluateFeature) && complete;
	complete = _from_dll("slSetTagForFrame", f.slSetTagForFrame) && complete;
	complete = _from_dll("slSetConstants", f.slSetConstants) && complete;
	complete = _from_dll("slGetFeatureFunction", f.slGetFeatureFunction) && complete;
	complete = _from_dll("slGetNewFrameToken", f.slGetNewFrameToken) && complete;
	complete = _from_dll("vkGetInstanceProcAddr", f.vkGetInstanceProcAddr) && complete;
	complete = _from_dll("vkGetDeviceProcAddr", f.vkGetDeviceProcAddr) && complete;
	if (!complete) {
		_report("sl.interposer.dll lacks functions, other version than this engine expects");
		return;
	}

	with_framegen = switch_fg.enabled();
	if (model_choice == 0) {
		model_choice = switch_model_l.enabled() ? (int)sl::DLSSPreset::ePresetL : (switch_model_m.enabled() ? (int)sl::DLSSPreset::ePresetM : 0);
	}
	if (!switch_reflex.enabled()) {
		reflex_choice = 0;
	}
	if (!switch_dlaa.enabled()) {
		mode_choice = BcStreamline::MODE_OFF;
	} else if (switch_quality.enabled()) {
		mode_choice = BcStreamline::MODE_QUALITY;
	}

	sl::Feature parts[5] = { sl::kFeatureDLSS, sl::kFeatureReflex, sl::kFeaturePCL };
	uint32_t parts_count = 3;
	if (with_framegen) {
		parts[parts_count++] = sl::kFeatureDLSS_G;
	}
	with_rays = FileAccess::exists(folder.path_join("sl.dlss_d.dll")) && FileAccess::exists(folder.path_join("nvngx_dlssd.dll"));
	if (with_rays) {
		parts[parts_count++] = sl::kFeatureDLSS_RR;
	}
	const wchar_t *folders[1] = { (const wchar_t *)folder_w.get_data() };
	const bool many_log = OS::get_singleton()->get_environment("BOULDERCAT_DLSS_LOG") == "1";

	sl::Preferences preferences;
	preferences.showConsole = false;
	preferences.logLevel = many_log ? sl::LogLevel::eVerbose : sl::LogLevel::eDefault;
	preferences.pathsToPlugins = folders;
	preferences.numPathsToPlugins = 1;
	preferences.logMessageCallback = &_sl_message;
	// No eAllowOTA and eLoadDownloadedPlugins: always run the DLLs from our own folder. NVIDIA's files do let the updater of
	// the driver check for a mandatory new version at each start; that can't be turned off.
	preferences.flags = sl::PreferenceFlags::eDisableCLStateTracking | sl::PreferenceFlags::eUseManualHooking | sl::PreferenceFlags::eUseFrameBasedResourceTagging;
	preferences.featuresToLoad = parts;
	preferences.numFeaturesToLoad = parts_count;
	preferences.engine = sl::EngineType::eCustom;
	preferences.engineVersion = "4.8";
	preferences.projectId = PROJECT_ID;
	preferences.renderAPI = sl::RenderAPI::eVulkan;

	const sl::Result result = f.slInit(preferences, sl::kSDKVersion);
	if (result != sl::Result::eOk) {
		_report(vformat("doesn't start (code %d)", (int)result));
		with_framegen = false;
		return;
	}
	loaded = true;
}

void *BcStreamline::hook(const char *p_name, void *p_original, void *p_instance, void *p_device) {
	if (!loaded) {
		return p_original;
	}
	void *address = nullptr;
	if (p_device) {
		if (p_device != image_device) {
			return p_original;
		}
		address = (void *)f.vkGetDeviceProcAddr((VkDevice)p_device, p_name);
	} else {
		address = (void *)f.vkGetInstanceProcAddr((VkInstance)p_instance, p_name);
	}
	return address ? address : p_original;
}

bool BcStreamline::is_loaded() {
	return loaded;
}

bool BcStreamline::matches_vendor(uint32_t p_vendor) {
	if (!loaded || image_device) {
		return true;
	}
	if (p_vendor == 0x10DE || (OS::get_singleton()->get_environment("BOULDERCAT_DLSS_TRIAL").to_int() & 8)) {
		return true;
	}
	// There is an NVIDIA card, but the program runs on another one. Everything goes around Streamline then.
	loaded = false;
	with_framegen = false;
	_report("the program doesn't run on the NVIDIA GPU, continuing with FSR 2");
	return false;
}

void BcStreamline::device_ready(void *p_physical_device, void *p_device) {
	if (!loaded || image_device) {
		return;
	}
	image_device = p_device;

	sl::AdapterInfo gpu;
	gpu.vkPhysicalDevice = p_physical_device;

	const sl::Result r_dlss = f.slIsFeatureSupported(sl::kFeatureDLSS, gpu);
	const sl::Result r_reflex = f.slIsFeatureSupported(sl::kFeatureReflex, gpu);
	const sl::Result r_pcl = f.slIsFeatureSupported(sl::kFeaturePCL, gpu);
	const sl::Result r_fg = with_framegen ? f.slIsFeatureSupported(sl::kFeatureDLSS_G, gpu) : sl::Result::eErrorFeatureMissing;

	ok_dlss = r_dlss == sl::Result::eOk && _function(sl::kFeatureDLSS, "slDLSSSetOptions", f.slDLSSSetOptions);
	const sl::Result r_rays = with_rays ? f.slIsFeatureSupported(sl::kFeatureDLSS_RR, gpu) : sl::Result::eErrorFeatureMissing;
	ok_rays = ok_dlss && r_rays == sl::Result::eOk && _function(sl::kFeatureDLSS_RR, "slDLSSDSetOptions", f.slDLSSDSetOptions);
	ok_reflex = r_reflex == sl::Result::eOk && _function(sl::kFeatureReflex, "slReflexSetOptions", f.slReflexSetOptions) && _function(sl::kFeatureReflex, "slReflexSleep", f.slReflexSleep);
	if (ok_reflex) {
		_function(sl::kFeatureReflex, "slReflexGetState", f.slReflexGetState);
	}
	ok_pcl = r_pcl == sl::Result::eOk && _function(sl::kFeaturePCL, "slPCLSetMarker", f.slPCLSetMarker);
	// Frame Generation doesn't work without Reflex and its timestamps.
	ok_framegen = r_fg == sl::Result::eOk && ok_reflex && ok_pcl && _function(sl::kFeatureDLSS_G, "slDLSSGSetOptions", f.slDLSSGSetOptions) && _function(sl::kFeatureDLSS_G, "slDLSSGGetState", f.slDLSSGGetState);

	if (ok_framegen) {
		sl::DLSSGState stands;
		framegen_limit = f.slDLSSGGetState(MAIN_VIEW, stands, nullptr) == sl::Result::eOk ? MAX(1, (int)stands.numFramesToGenerateMax) : 1;
	}

	_report(vformat("dlss %s (%d), framegen %s (%d, at most %dx), reflex %s (%d), ray reconstruction %s (%d)", ok_dlss ? "yes" : "no", (int)r_dlss, ok_framegen ? "yes" : "no", (int)r_fg, framegen_limit + 1, ok_reflex ? "yes" : "no", (int)r_reflex, ok_rays ? "yes" : "no", (int)r_rays));
}

void BcStreamline::shutdown(void *p_device) {
	if (!loaded || p_device != image_device) {
		return;
	}
	ok_dlss = ok_framegen = ok_reflex = ok_pcl = ok_rays = false;
	bc_paced_usec = 0;
	f.slShutdown();
	loaded = false;
}

bool BcStreamline::can_dlss() {
	return ok_dlss && !dlss_broken;
}

bool BcStreamline::can_reconstruct_rays() {
	return ok_rays && !rays_broken;
}

void BcStreamline::set_ray_reconstruction(bool p_enabled) {
	rays_choice = p_enabled;
}

bool BcStreamline::ray_reconstruction_active() {
	static BcSwitch ray_switch("ray_reconstruction", false);
	ray_switch.refresh();
	return (rays_choice || ray_switch.enabled()) && can_reconstruct_rays() && get_mode() != MODE_OFF;
}

const char *BcStreamline::get_rays_reason() {
	if (!can_dlss()) {
		return "DLSS doesn't work here.";
	}
	if (!with_rays) {
		return "sl.dlss_d.dll and nvngx_dlssd.dll are not in the folder dlss.";
	}
	if (!ok_rays) {
		return "This card or driver can't do it.";
	}
	if (rays_broken) {
		return "It gave an error, so the engine smooths the rays itself.";
	}
	if (!ray_reconstruction_active()) {
		return get_mode() == MODE_OFF ? "DLSS is off." : "It was not chosen.";
	}
	if (rays_last == 0 || OS::get_singleton()->get_ticks_usec() - rays_last > 1000000) {
		return "No rays are drawn, or MSAA is on.";
	}
	return "on";
}

bool BcStreamline::can_framegen() {
	return ok_framegen;
}

bool BcStreamline::can_reflex() {
	return ok_reflex;
}

int BcStreamline::framegen_max() {
	return ok_framegen ? framegen_limit : 0;
}

void BcStreamline::set_mode(int p_mode) {
	mode_choice = CLAMP(p_mode, (int)MODE_AUTO, (int)MODE_PERFORMANCE);
	choice_counter++;
}

int BcStreamline::get_mode_choice() {
	return mode_choice;
}

int BcStreamline::get_mode() {
	if (!can_dlss()) {
		return MODE_OFF;
	}
	const int choice = mode_choice;
	return choice == MODE_AUTO ? (int)MODE_DLAA : choice;
}

void BcStreamline::set_scale(float p_scale) {
	scale_choice = p_scale <= 0.0f ? 0.0f : CLAMP(p_scale, 0.34f, 1.0f);
	choice_counter++;
}

float BcStreamline::get_scale() {
	if (scale_choice > 0.0f) {
		return scale_choice;
	}
	switch (get_mode()) {
		case MODE_QUALITY:
			return 2.0f / 3.0f;
		case MODE_BALANCED:
			return 0.58f;
		case MODE_PERFORMANCE:
			return 0.5f;
		default:
			return mode_choice == MODE_AUTO ? (float)project_scale : 1.0f;
	}
}

void BcStreamline::set_project_scale(float p_scale) {
	project_scale = CLAMP(p_scale, 0.34f, 1.0f);
}

void BcStreamline::set_model(int p_model) {
	model_choice = p_model >= (int)sl::DLSSPreset::ePresetK && p_model <= (int)sl::DLSSPreset::ePresetM ? p_model : 0;
}

int BcStreamline::get_model() {
	return model_choice;
}

void BcStreamline::set_framegen(int p_count) {
	const bool was_without_vsync = wants_no_vsync();
	framegen_choice = CLAMP(p_count, -1, 5);
	if (was_without_vsync != wants_no_vsync()) {
		swapchain_changed = true;
	}
}

int BcStreamline::get_framegen_choice() {
	return framegen_choice;
}

int BcStreamline::get_framegen() {
	return last_presented;
}

void BcStreamline::set_framegen_paused(bool p_pause) {
	framegen_pause = p_pause;
}

void BcStreamline::set_reflex(int p_state) {
	reflex_choice = CLAMP(p_state, 0, 2);
}

int BcStreamline::get_reflex() {
	return ok_reflex ? (int)reflex_choice : 0;
}

void BcStreamline::set_target_fps(int p_fps) {
	target_fps = p_fps <= 0 ? 0 : CLAMP(p_fps, 30, 1000);
}

int BcStreamline::get_target_fps() {
	return target_fps;
}

double BcStreamline::get_real_fps() {
	return real_fps;
}

double BcStreamline::get_presented_fps() {
	return presented_fps;
}

uint64_t BcStreamline::get_choice_counter() {
	return choice_counter;
}

const char *BcStreamline::get_message() {
	return message.get_data() ? message.get_data() : "";
}

const char *BcStreamline::get_framegen_reason() {
	return ok_framegen ? (const char *)framegen_reason : "not available";
}

bool BcStreamline::wants_no_vsync() {
	return ok_framegen && framegen_choice != 0;
}

bool BcStreamline::swapchain_outdated() {
	return swapchain_changed.exchange(false);
}

static void _mark(sl::PCLMarker p_mark, sl::FrameToken *p_token) {
	if (ok_pcl && p_token) {
		f.slPCLSetMarker(p_mark, *p_token);
	}
}

// Chooses how many frames are generated in between. NVIDIA's own dynamic mode only exists for DirectX 12.
//
// As many as needed to fill the screen and no more: each extra generated frame lowers the number of real frames, and
// that decides how direct the controls feel. The calculation uses what the computer would reach without a limit, so
// without the time the processor waits for the limit, the GPU or the screen. Otherwise the limit lowers the real frame
// rate, a frame is added because of that, and the limit lowers it further.
static constexpr int AUTO_MOST = 3; // At most 4x by itself. More is only possible by hand: with so few real frames the mistakes become visible.
static constexpr double AUTO_MIN_REAL = 24.0; // Below this (loading, a long hitch) nothing is added.

// Between about 30% and 40% of the target as real frames, 3x used to be avoided because it would overshoot the target. Then 2x
// showed only 60 to 80% of what the screen can do, while 3x costs few real frames there: measured on one high-end card 65
// became 63, and at the limit 80 became 75. So now it goes to 3x as soon as 2x stays below AUTO_ADD of the target, and back only
// when 2x almost fills the screen. The space in between prevents going back and forth. For 4x the stricter rule remains: there
// the mistakes in the generated frames are easier to see.
static BcSwitch switch_fill("framegen_fill", true);
static constexpr double AUTO_ADD = 0.80;
static constexpr double AUTO_BACK = 0.90;

// What Frame Generation costs the GPU per real frame, in ms. Isn't part of the time the engine measures. Measured on one
// high-end card at 2560x1440: 3x 4.1 ms, 4x 5 to 7 ms. If that is wrong on another card, the check afterwards notices.
static double _framegen_ms(int p_between) {
	return p_between > 0 ? 2.3 + 0.9 * p_between : 0.0;
}

static void _choose_generated_frames(double p_real, double p_presented, double p_cpu_ms, double p_gpu_ms) {
	const int choice = framegen_choice;
	if (choice > 0) {
		generated_frames = MIN(choice, framegen_limit);
		return;
	}
	switch_fill.refresh();
	const bool fill = switch_fill.enabled();
	const int target = target_fps;
	if (target <= 0 || p_real <= 0.0) {
		generated_frames = 1;
		return;
	}

	// Everything in measurements of half a second. A swap doesn't cause a slow frame, so it may happen quickly.
	constexpr int WAIT_FIRST = 20;
	constexpr int WAIT_LONGEST = 240;
	static int fewer = 0; // Measurements in which fewer seemed better, and more.
	static int more = 0;
	static int quiet = 0; // Measurements to go before choosing again.
	static int wait = WAIT_FIRST; // Wait this long after a step back that gained nothing.
	static int since_error = WAIT_LONGEST;
	static int guess = 0;
	static int came_from = 0; // Just took a step back from this count, still to be checked.
	static double real_before = 0.0;
	const int now = generated_frames;
	since_error = MIN(since_error + 1, WAIT_LONGEST);
	if (last_presented != now || !on_foreground || p_presented < p_real * 1.5) {
		// Menu, loading screen, just swapped or a window in the background: this measurement says nothing about the world.
		fewer = more = guess = 0;
		came_from = 0;
		quiet = 2;
		return;
	}
	if (quiet > 0) {
		quiet--;
		return;
	}

	if (came_from > 0) {
		// Did the step back give more real frames? If not, those generated frames were free and they come back.
		// And is the screen still full enough with 2x? Otherwise one is added again right away, and it goes back and forth.
		const bool good = p_real >= real_before * 1.05 && (!fill || now > 1 || p_presented >= target * AUTO_ADD);
		const int back = came_from;
		came_from = 0;
		if (good) {
			wait = WAIT_FIRST;
		} else {
			wait = MIN(wait * 2, WAIT_LONGEST);
			since_error = 0;
			generated_frames = back;
			fewer = more = guess = 0;
			quiet = 2;
			return;
		}
	}

	const bool on_limit = p_presented >= target * 0.92;
	const int most = MIN(framegen_limit, AUTO_MOST);
	int wish = now;
	bool maybe = false;
	if (now > most) {
		wish = most;
	} else if (on_limit && p_cpu_ms > 0.1) {
		// The limit holds back the real frames. With fewer in between there will be more real ones, as long as the screen stays
		// full enough. Without switch_fill, and from 4x to 3x, 71% of the target is enough.
		for (int n = 1; n < now; n++) {
			const bool to_2x = fill && n == 1;
			const double needed = MAX(target * (to_2x ? AUTO_BACK : 0.71) / (n + 1), target * 1.07 / (now + 1));
			const double gpu = p_gpu_ms > 0.1 ? 1000.0 / (p_gpu_ms + _framegen_ms(n)) : needed * 0.9; // Without a measurement, only try.
			if (1000.0 / p_cpu_ms < needed) {
				continue;
			}
			if (gpu >= needed) {
				wish = n;
				break;
			}
			// If the limit keeps the GPU calm, it lowers its clock and looks slower than it is. Then try now and then.
			maybe = maybe || (n == now - 1 && gpu >= needed * (to_2x ? 0.88 : 0.8));
		}
	} else if (now < most && p_real >= AUTO_MIN_REAL && p_presented < target * AUTO_ADD && ((fill && now == 1) || p_real * (now + 2) < target * 0.92)) {
		// Far below the target. Only when the computer is busy, not when something else holds the frame rate.
		if (1000.0 / MAX(p_cpu_ms, p_gpu_ms + _framegen_ms(now)) < p_real * 1.4) {
			wish = now + 1;
		}
	}

	// A single outlier doesn't count, and doesn't reset everything either.
	fewer = wish < now ? fewer + 1 : MAX(fewer - 1, 0);
	more = wish > now ? more + 1 : MAX(more - 1, 0);
	guess = maybe && wish == now ? guess + 1 : 0;
	if (now <= most && since_error < wait) {
		fewer = guess = 0;
	}
	if (guess >= WAIT_FIRST) {
		wish = now - 1;
	} else if (fewer < 2 && more < 3) {
		return;
	} else if (wish == now) {
		return;
	}
	if (wish < now && now <= most) {
		came_from = now;
		real_before = p_real;
	}
	generated_frames = wish;
	fewer = more = guess = 0;
	quiet = 2;
}

void BcStreamline::waited(uint64_t p_usec) {
	waited_total += p_usec;
}

void BcStreamline::gpu_time(double p_ms) {
	const double outdated = gpu_ms;
	gpu_ms = outdated > 0.0 ? outdated * 0.9 + p_ms * 0.1 : p_ms;
}

void BcStreamline::begin_frame() {
	if (!ok_reflex && !ok_dlss) {
		return;
	}

	static uint64_t previous_measurement = 0;
	static uint64_t frames = 0;
	static uint64_t previous_presented = 0;
	static uint64_t previous_waited = 0;
	const uint64_t now = OS::get_singleton()->get_ticks_usec();
	frames++;
	if (previous_measurement == 0) {
		previous_measurement = now;
		frames = 0;
	} else if (now - previous_measurement >= 500000) {
		const double seconds = (now - previous_measurement) / 1000000.0;
		const uint64_t presented = presented_total;
		real_fps = frames / seconds;
		presented_fps = ok_framegen ? (presented - previous_presented) / seconds : (double)real_fps;
		const uint64_t waited_now = waited_total;
		const uint64_t wait_time = MIN(waited_now - previous_waited, now - previous_measurement);
		const double cpu_ms = frames > 0 ? (now - previous_measurement - wait_time) / 1000.0 / frames : 0.0;
		previous_waited = waited_now;
		previous_presented = presented;
		previous_measurement = now;
		frames = 0;

		if (ok_framegen || ok_reflex) {
			double work_ms = 0.0;
			double gpu_ms = 0.0;
			double latency = 0.0;
			if (f.slReflexGetState) {
				static sl::ReflexState stands; // Large, so not on the stack.
				if (f.slReflexGetState(stands) == sl::Result::eOk && stands.latencyReportAvailable) {
					int counted = 0;
					latency = 0.0;
					for (int i = sl::kReflexFrameReportCount - 24; i < sl::kReflexFrameReportCount; i++) {
						const sl::ReflexReport &r = stands.frameReport[i];
						if (r.gpuActiveRenderTimeUs == 0 || r.presentStartTime <= r.simStartTime) {
							continue;
						}
						const double cpu = (r.presentStartTime - r.simStartTime) / 1000.0;
						work_ms += MAX(cpu, r.gpuActiveRenderTimeUs / 1000.0);
						gpu_ms += r.gpuActiveRenderTimeUs / 1000.0;
						if (r.gpuRenderEndTime > r.simStartTime) {
							latency += (r.gpuRenderEndTime - r.simStartTime) / 1000.0;
						}
						counted++;
					}
					work_ms = counted > 0 ? work_ms / counted : 0.0;
					gpu_ms = counted > 0 ? gpu_ms / counted : 0.0;
					latency = counted > 0 ? latency / counted : 0.0;
				}
			}
			if (ok_framegen) {
				// Don't ask the engine: it thinks a window that was just created is in the foreground.
				DWORD from_who = 0;
				GetWindowThreadProcessId(GetForegroundWindow(), &from_who);
				on_foreground = from_who == GetCurrentProcessId();
				_choose_generated_frames(real_fps, presented_fps, cpu_ms, gpu_ms);
			}

			static const bool measurement = OS::get_singleton()->get_environment("BOULDERCAT_DLSS_MEASURE") == "1";
			static int count_up = 0;
			if (measurement && ++count_up >= 4) {
				count_up = 0;
				print_line(vformat("BCDLSS measure real %.1f presented %.1f between %d cpu %.2f ms card %.2f ms work %.2f ms gpu %.2f ms latency %.1f ms limit %d us framegen %s", (double)real_fps, (double)presented_fps, (int)last_presented, cpu_ms, (double)gpu_ms, work_ms, gpu_ms, latency, (int)applied_limit, (const char *)framegen_reason));
			}
		}
	}

	if (f.slGetNewFrameToken(main_token, nullptr) != sl::Result::eOk) {
		main_token = nullptr;
		return;
	}

	if (ok_reflex) {
		static int applied_state = -1;
		static uint32_t applied_limit_us = UINT32_MAX;
		// Frame Generation requires Reflex to be on.
		const int state = last_presented > 0 ? MAX(1, (int)reflex_choice) : (int)reflex_choice;
		const int target = target_fps;
		// The limit counts presented frames, also with Frame Generation. NVIDIA doesn't document that; measured: with 26785 us
		// and 6x there were 37 presented frames per second, so 6 real ones.
		const uint32_t limit = target > 0 ? uint32_t(1000000.0 / target) : 0;
		if (state != applied_state || limit != applied_limit_us) {
			sl::ReflexOptions options;
			options.mode = state == 0 ? sl::ReflexMode::eOff : (state == 1 ? sl::ReflexMode::eLowLatency : sl::ReflexMode::eLowLatencyWithBoost);
			options.frameLimitUs = limit;
			f.slReflexSetOptions(options);
			applied_state = state;
			applied_limit_us = limit;
			applied_limit = limit;
			bc_paced_usec = state > 0 ? limit : 0;
		}
		const uint64_t before_sleep = OS::get_singleton()->get_ticks_usec();
		f.slReflexSleep(*main_token);
		waited(OS::get_singleton()->get_ticks_usec() - before_sleep);
	}
	_mark(sl::PCLMarker::eSimulationStart, main_token);
}

void BcStreamline::end_simulation() {
	_mark(sl::PCLMarker::eSimulationEnd, main_token);
	render_token = main_token;
}

void BcStreamline::begin_rendering() {
	camera_applied = false;
	textures_applied = false;
	_mark(sl::PCLMarker::eRenderSubmitStart, render_token);
}

static void _matrix(const float *p_source, sl::float4x4 &r_target) {
	// Engine: columns one after the other and vectors to the right of the matrix. Streamline: rows one after the other and
	// vectors to the left. In memory that is exactly the same.
	for (int i = 0; i < 4; i++) {
		r_target.setRow(i, sl::float4(p_source[i * 4], p_source[i * 4 + 1], p_source[i * 4 + 2], p_source[i * 4 + 3]));
	}
}

void BcStreamline::camera(const Camera &p_camera) {
	sl::FrameToken *token = render_token;
	if (!token || camera_applied) {
		return;
	}
	sl::Constants c;
	_matrix(p_camera.view_to_clip, c.cameraViewToClip);
	_matrix(p_camera.clip_to_view, c.clipToCameraView);
	_matrix(p_camera.clip_to_previous, c.clipToPrevClip);
	_matrix(p_camera.previous_to_clip, c.prevClipToClip);
	c.jitterOffset = sl::float2(p_camera.jitter[0], p_camera.jitter[1]);
	c.mvecScale = sl::float2(1.0f, 1.0f); // Motion is already in fractions of the image.
	c.cameraPinholeOffset = sl::float2(0.0f, 0.0f);
	c.cameraPos = sl::float3(p_camera.place[0], p_camera.place[1], p_camera.place[2]);
	c.cameraUp = sl::float3(p_camera.up[0], p_camera.up[1], p_camera.up[2]);
	c.cameraRight = sl::float3(p_camera.right[0], p_camera.right[1], p_camera.right[2]);
	c.cameraFwd = sl::float3(p_camera.forward[0], p_camera.forward[1], p_camera.forward[2]);
	c.cameraNear = p_camera.near_plane;
	c.cameraFar = p_camera.far_plane;
	c.cameraFOV = p_camera.fov;
	c.cameraAspectRatio = p_camera.ratio;
	c.motionVectorsInvalidValue = -1.0f;
	c.depthInverted = sl::Boolean::eTrue;
	c.cameraMotionIncluded = sl::Boolean::eTrue;
	c.motionVectors3D = sl::Boolean::eFalse;
	c.motionVectorsJittered = sl::Boolean::eFalse;
	c.reset = p_camera.reset ? sl::Boolean::eTrue : sl::Boolean::eFalse;
	const sl::Result result = f.slSetConstants(c, *token, MAIN_VIEW);
	if (result == sl::Result::eOk) {
		camera_applied = true;
	} else {
		static bool reported = false;
		if (!reported) {
			reported = true;
			_report(vformat("camera data refused (code %d)", (int)result));
		}
	}
}

static sl::DLSSMode _mode_now() {
	const float scale = BcStreamline::get_scale();
	sl::DLSSMode mode = sl::DLSSMode::eDLAA;
	if (scale < 0.45f) {
		mode = sl::DLSSMode::eUltraPerformance;
	} else if (scale < 0.54f) {
		mode = sl::DLSSMode::eMaxPerformance;
	} else if (scale < 0.62f) {
		mode = sl::DLSSMode::eBalanced;
	} else if (scale < 0.99f) {
		mode = sl::DLSSMode::eMaxQuality;
	}
	return mode;
}

bool BcStreamline::dlss_configure(uint32_t p_out_width, uint32_t p_out_height) {
	if (get_mode() == MODE_OFF || !camera_applied) {
		return false;
	}

	const sl::DLSSMode mode = _mode_now();
	const sl::DLSSPreset model = (sl::DLSSPreset)(int)model_choice;

	static sl::DLSSMode applied = sl::DLSSMode::eOff;
	static sl::DLSSPreset applied_model = sl::DLSSPreset::eDefault;
	static uint32_t applied_width = 0;
	static uint32_t applied_height = 0;
	if (mode == applied && model == applied_model && p_out_width == applied_width && p_out_height == applied_height) {
		return true;
	}

	sl::DLSSOptions options;
	options.mode = mode;
	options.outputWidth = p_out_width;
	options.outputHeight = p_out_height;
	options.colorBuffersHDR = sl::Boolean::eTrue;
	options.useAutoExposure = sl::Boolean::eTrue;
	options.dlaaPreset = model;
	options.qualityPreset = model;
	options.balancedPreset = model;
	options.performancePreset = model;
	options.ultraPerformancePreset = model;
	const sl::Result result = f.slDLSSSetOptions(MAIN_VIEW, options);
	if (result != sl::Result::eOk) {
		dlss_broken = true;
		choice_counter++;
		_report(vformat("setting refused (code %d), continuing with FSR 2", (int)result));
		return false;
	}
	applied = mode;
	applied_model = model;
	applied_width = p_out_width;
	applied_height = p_out_height;
	const char *model_name = model == sl::DLSSPreset::ePresetK ? "K" : (model == sl::DLSSPreset::ePresetL ? "L" : (model == sl::DLSSPreset::ePresetM ? "M" : "chosen by NVIDIA"));
	_report(vformat("mode %d at %d x %d, model %s", (int)mode, p_out_width, p_out_height, model_name));
	return true;
}

static sl::Resource _source(const BcStreamline::Texture &p_texture) {
	sl::Resource r(sl::ResourceType::eTex2d, (void *)p_texture.image, nullptr, (void *)p_texture.view, p_texture.layout);
	r.width = p_texture.width;
	r.height = p_texture.height;
	r.nativeFormat = p_texture.format;
	r.mipLevels = 1;
	r.arrayLayers = 1;
	r.flags = 0;
	r.usage = p_texture.usage;
	return r;
}

bool BcStreamline::rays_execute(void *p_command_buffer, const Texture &p_color, const Texture &p_depth, const Texture &p_motion, const Texture &p_out, const RayGuides &p_guides) {
	sl::FrameToken *token = render_token;
	if (!token || rays_broken) {
		return false;
	}
	sl::DLSSDOptions options;
	options.mode = _mode_now();
	options.outputWidth = p_out.width;
	options.outputHeight = p_out.height;
	options.colorBuffersHDR = sl::Boolean::eTrue;
	options.normalRoughnessMode = sl::DLSSDNormalRoughnessMode::ePacked;
	memcpy(&options.worldToCameraView, p_guides.world_to_view, sizeof(p_guides.world_to_view));
	memcpy(&options.cameraViewToWorld, p_guides.view_to_world, sizeof(p_guides.view_to_world));
	sl::Result result = f.slDLSSDSetOptions(MAIN_VIEW, options);
	if (result == sl::Result::eOk) {
		sl::Resource color = _source(p_color);
		sl::Resource depth = _source(p_depth);
		sl::Resource motion = _source(p_motion);
		sl::Resource output = _source(p_out);
		sl::Resource albedo = _source(p_guides.albedo);
		sl::Resource specular = _source(p_guides.specular);
		sl::Resource normals = _source(p_guides.normals);
		sl::Resource distance = _source(p_guides.distance);
		const sl::Extent inside{ 0, 0, p_color.width, p_color.height };
		const sl::Extent outside{ 0, 0, p_out.width, p_out.height };
		const sl::ResourceTag t_color(&color, sl::kBufferTypeScalingInputColor, sl::eValidUntilPresent, &inside);
		const sl::ResourceTag t_depth(&depth, sl::kBufferTypeDepth, sl::eValidUntilPresent, &inside);
		const sl::ResourceTag t_motion(&motion, sl::kBufferTypeMotionVectors, sl::eValidUntilPresent, &inside);
		const sl::ResourceTag t_out(&output, sl::kBufferTypeScalingOutputColor, sl::eValidUntilPresent, &outside);
		const sl::ResourceTag t_albedo(&albedo, sl::kBufferTypeAlbedo, sl::eValidUntilPresent, &inside);
		const sl::ResourceTag t_specular(&specular, sl::kBufferTypeSpecularAlbedo, sl::eValidUntilPresent, &inside);
		const sl::ResourceTag t_normals(&normals, sl::kBufferTypeNormalRoughness, sl::eValidUntilPresent, &inside);
		const sl::ResourceTag t_distance(&distance, sl::kBufferTypeSpecularHitDistance, sl::eValidUntilPresent, &inside);
		const sl::BaseStructure *input[] = { &MAIN_VIEW, &t_color, &t_depth, &t_motion, &t_out, &t_albedo, &t_specular, &t_normals, &t_distance };
		result = f.slEvaluateFeature(sl::kFeatureDLSS_RR, *token, input, p_guides.distance.image ? 9 : 8, p_command_buffer);
	}
	if (result == sl::Result::eOk) {
		rays_last = OS::get_singleton()->get_ticks_usec();
		static bool reported = false;
		if (!reported) {
			reported = true;
			_report(vformat("ray reconstruction runs, mode %d", (int)options.mode));
		}
		return true;
	}
	rays_broken = true;
	_report(vformat("ray reconstruction stops (code %d), the engine smooths the rays itself", (int)result));
	return false;
}

void BcStreamline::dlss_execute(void *p_command_buffer, const Texture &p_color, const Texture &p_depth, const Texture &p_motion, const Texture &p_out) {
	sl::FrameToken *token = render_token;
	if (!token) {
		return;
	}
	sl::Resource color = _source(p_color);
	sl::Resource depth = _source(p_depth);
	sl::Resource motion = _source(p_motion);
	sl::Resource output = _source(p_out);
	const sl::Extent inside{ 0, 0, p_color.width, p_color.height };
	const sl::Extent outside{ 0, 0, p_out.width, p_out.height };
	const sl::ResourceTag t_color(&color, sl::kBufferTypeScalingInputColor, sl::eValidUntilPresent, &inside);
	const sl::ResourceTag t_depth(&depth, sl::kBufferTypeDepth, sl::eValidUntilPresent, &inside);
	const sl::ResourceTag t_motion(&motion, sl::kBufferTypeMotionVectors, sl::eValidUntilPresent, &inside);
	const sl::ResourceTag t_out(&output, sl::kBufferTypeScalingOutputColor, sl::eValidUntilPresent, &outside);

	const sl::BaseStructure *input[] = { &MAIN_VIEW, &t_color, &t_depth, &t_motion, &t_out };
	const sl::Result result = f.slEvaluateFeature(sl::kFeatureDLSS, *token, input, 5, p_command_buffer);
	if (result == sl::Result::eOk) {
		dlss_errors = 0;
		return;
	}
	if (dlss_errors.fetch_add(1) == 4) {
		dlss_broken = true;
		choice_counter++;
		_report(vformat("DLSS stops after 5 errors (code %d), continuing with FSR 2", (int)result));
	}
}

bool BcStreamline::framegen_active() {
	return ok_framegen && framegen_choice != 0 && !framegen_pause && camera_applied;
}

void BcStreamline::framegen_textures(void *p_command_buffer, const Texture &p_depth, const Texture &p_motion, const Texture &p_hudless, const Texture &p_hud_mask, const ScreenRegion &p_on_screen) {
	sl::FrameToken *token = render_token;
	if (!token) {
		return;
	}
	sl::Resource depth = _source(p_depth);
	sl::Resource motion = _source(p_motion);
	sl::Resource hudless = _source(p_hudless);
	sl::Resource mask = _source(p_hud_mask);
	const sl::Extent inside{ 0, 0, p_depth.width, p_depth.height };
	const sl::Extent outside{ 0, 0, p_hudless.width, p_hudless.height };
	const sl::Extent on_screen{ p_on_screen.top, p_on_screen.left, p_on_screen.width, p_on_screen.height };
	const sl::ResourceTag labels[] = {
		sl::ResourceTag(&depth, sl::kBufferTypeDepth, sl::eValidUntilPresent, &inside),
		sl::ResourceTag(&motion, sl::kBufferTypeMotionVectors, sl::eValidUntilPresent, &inside),
		sl::ResourceTag(&hudless, sl::kBufferTypeHUDLessColor, sl::eValidUntilPresent, &outside),
		sl::ResourceTag(&mask, sl::kBufferTypeUIAlpha, sl::eValidUntilPresent, &outside),
		sl::ResourceTag(nullptr, sl::kBufferTypeBackbuffer, sl::ResourceLifecycle{}, &on_screen),
	};
	// The last one only if the image doesn't fill the whole screen.
	const sl::Result result = f.slSetTagForFrame(*token, MAIN_VIEW, labels, p_on_screen.is_part ? 5 : 4, p_command_buffer);
	if (result == sl::Result::eOk) {
		textures_applied = true;
	} else {
		static bool reported = false;
		if (!reported) {
			reported = true;
			_report(vformat("images for Frame Generation refused (code %d)", (int)result));
		}
	}
}

// While loading there are separate long frames behind the loading screen. With Frame Generation, NVIDIA spreads its
// generated frames over the time of the last frames and makes the program wait for that, which can more than double
// loading time. So only turn it on once frames come steadily. First three frames with it, so that NVIDIA allocates its
// memory behind the loading screen.
static bool _is_loading(bool p_active, double p_ms) {
	static const bool enabled = BcSwitch("framegen_calm", true).enabled();
	constexpr int URGENT_FIRST = 3; // Frames with Frame Generation before the waiting starts.
	constexpr int CALM = 40; // This many consecutive frames below LONG_MS.
	constexpr double LONG_MS = 50.0;
	static int seen = 0;
	static int calm = 0;
	static int without_camera = 0;
	static double lang = 0.0;
	static bool ready = false;
	if (!enabled) {
		return false;
	}
	if (!p_active) {
		// Without a camera (a menu) it starts over. A pause doesn't count.
		without_camera = camera_applied ? 0 : without_camera + 1;
		if (without_camera > 30) {
			ready = false;
			calm = 0;
			lang = 0.0;
		}
		return false;
	}
	without_camera = 0;
	seen++;
	calm = p_ms < LONG_MS ? calm + 1 : 0;
	lang = lang * 0.97 + (p_ms > 100.0 ? 1.0 : 0.0);
	if (calm >= CALM) {
		ready = true;
		lang = 0.0;
	} else if (lang > 3.0) {
		ready = false; // Four long frames shortly after each other: a loading screen during play.
	}
	return !ready && seen > URGENT_FIRST;
}

void BcStreamline::before_present() {
	sl::FrameToken *token = render_token;
	if (ok_framegen) {
		static int applied = -1;
		int wants = framegen_active() && textures_applied ? (int)generated_frames : 0;

		static uint64_t previous = 0;
		const uint64_t now = OS::get_singleton()->get_ticks_usec();
		const double ms = previous > 0 ? (now - previous) / 1000.0 : 0.0;
		previous = now;
		const bool loading = _is_loading(wants > 0, ms);
		if (loading) {
			wants = 0;
		}

		const char *reason = wants > 0 ? (on_foreground ? "on" : "waiting, the window is not in the foreground") : (framegen_choice == 0 ? "not chosen" : (framegen_pause ? "paused" : (!camera_applied ? "no camera" : (!textures_applied ? "no images" : "loading"))));
		static int said = 0;
		if ((wants != applied || strcmp(reason, framegen_reason) != 0) && said < 60) {
			// Only at a swap. The limit is there in case it happens each frame.
			said++;
			_write(wants > 0 ? vformat("BCDLSS Frame Generation %dx%s", wants + 1, on_foreground ? "" : " waiting: the window is not in the foreground") : vformat("BCDLSS Frame Generation off: %s", reason));
		}
		framegen_reason = reason;
		if (wants != applied) {
			sl::DLSSGOptions options;
			options.mode = wants > 0 ? sl::DLSSGMode::eOn : sl::DLSSGMode::eOff;
			options.numFramesToGenerate = MAX(1, wants);
			options.flags = sl::DLSSGFlags::eRetainResourcesWhenOff;
			options.onErrorCallback = &_api_error;
			options.enableUserInterfaceRecomposition = (OS::get_singleton()->get_environment("BOULDERCAT_DLSS_TRIAL").to_int() & 64) ? sl::Boolean::eFalse : sl::Boolean::eTrue; // The HUD is processed separately from the world.
			const sl::Result result = f.slDLSSGSetOptions(MAIN_VIEW, options);
			if (result != sl::Result::eOk) {
				_report(vformat("Frame Generation %dx refused (code %d)", wants + 1, (int)result));
				ok_framegen = false;
				last_presented = 0;
				swapchain_changed = true;
			} else {
				last_presented = wants;
			}
			applied = wants;
		}
	}
	_mark(sl::PCLMarker::eRenderSubmitEnd, token);
	_mark(sl::PCLMarker::ePresentStart, token);
}

void BcStreamline::after_present() {
	_mark(sl::PCLMarker::ePresentEnd, render_token);
	if (!ok_framegen) {
		return;
	}
	sl::DLSSGState stands;
	if (f.slDLSSGGetState(MAIN_VIEW, stands, nullptr) == sl::Result::eOk) {
		presented_total += stands.numFramesActuallyPresented;
		static uint32_t reported_status = 0;
		if (last_presented > 0 && (uint32_t)stands.status != reported_status) {
			reported_status = (uint32_t)stands.status;
			_report(vformat("Frame Generation status %d", reported_status));
		}
	}
}

#else // Not Windows, or built without the Streamline headers.

void BcStreamline::preload() {}
void BcStreamline::end_preload() {}
void BcStreamline::waited(uint64_t p_usec) {}
void BcStreamline::gpu_time(double p_ms) {}
void BcStreamline::load() {}
void *BcStreamline::hook(const char *p_name, void *p_original, void *p_instance, void *p_device) {
	return p_original;
}
bool BcStreamline::is_loaded() {
	return false;
}
bool BcStreamline::matches_vendor(uint32_t p_vendor) {
	return true;
}
void BcStreamline::device_ready(void *p_physical_device, void *p_device) {}
void BcStreamline::shutdown(void *p_device) {}
bool BcStreamline::can_dlss() {
	return false;
}
bool BcStreamline::can_framegen() {
	return false;
}
bool BcStreamline::can_reflex() {
	return false;
}
int BcStreamline::framegen_max() {
	return 0;
}
void BcStreamline::set_mode(int p_mode) {}
int BcStreamline::get_mode_choice() {
	return MODE_AUTO;
}
int BcStreamline::get_mode() {
	return MODE_OFF;
}
bool BcStreamline::can_reconstruct_rays() {
	return false;
}
void BcStreamline::set_ray_reconstruction(bool p_enabled) {}
bool BcStreamline::ray_reconstruction_active() {
	return false;
}
const char *BcStreamline::get_rays_reason() {
	return "Only on Windows with an NVIDIA RTX card.";
}
bool BcStreamline::rays_execute(void *p_command_buffer, const Texture &p_color, const Texture &p_depth, const Texture &p_motion, const Texture &p_out, const RayGuides &p_guides) {
	return false;
}
void BcStreamline::set_scale(float p_scale) {}
void BcStreamline::set_project_scale(float p_scale) {}
float BcStreamline::get_scale() {
	return 1.0f;
}
void BcStreamline::set_model(int p_model) {}
int BcStreamline::get_model() {
	return 0;
}
void BcStreamline::set_framegen(int p_count) {}
int BcStreamline::get_framegen_choice() {
	return -1;
}
int BcStreamline::get_framegen() {
	return 0;
}
void BcStreamline::set_framegen_paused(bool p_pause) {}
void BcStreamline::set_reflex(int p_state) {}
int BcStreamline::get_reflex() {
	return 0;
}
void BcStreamline::set_target_fps(int p_fps) {}
int BcStreamline::get_target_fps() {
	return 0;
}
double BcStreamline::get_real_fps() {
	return 0.0;
}
double BcStreamline::get_presented_fps() {
	return 0.0;
}
uint64_t BcStreamline::get_choice_counter() {
	return 1;
}
const char *BcStreamline::get_framegen_reason() {
	return "not available";
}
const char *BcStreamline::get_message() {
	return "";
}
bool BcStreamline::wants_no_vsync() {
	return false;
}
bool BcStreamline::swapchain_outdated() {
	return false;
}
void BcStreamline::begin_frame() {}
void BcStreamline::end_simulation() {}
void BcStreamline::begin_rendering() {}
void BcStreamline::camera(const Camera &p_camera) {}
bool BcStreamline::dlss_configure(uint32_t p_out_width, uint32_t p_out_height) {
	return false;
}
void BcStreamline::dlss_execute(void *p_command_buffer, const Texture &p_color, const Texture &p_depth, const Texture &p_motion, const Texture &p_out) {}
bool BcStreamline::framegen_active() {
	return false;
}
void BcStreamline::framegen_textures(void *p_command_buffer, const Texture &p_depth, const Texture &p_motion, const Texture &p_hudless, const Texture &p_hud_mask, const ScreenRegion &p_on_screen) {}
void BcStreamline::before_present() {}
void BcStreamline::after_present() {}

#endif
