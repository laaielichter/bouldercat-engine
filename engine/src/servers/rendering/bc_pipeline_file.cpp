/**************************************************************************/
/*  bc_pipeline_file.cpp                                                  */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_pipeline_file.h"

#include "core/config/engine.h"
#include "core/config/project_settings.h"
#include "core/config/bc_switch.h"
#include "core/config/bc_startup_log.h"
#include "core/io/dir_access.h"
#include "core/io/file_access.h"
#include "core/os/os.h"
#include "core/os/thread.h"
#include "core/templates/hashfuncs.h"

static Thread thread;
static String path_;
static uint64_t header = 0;
static Vector<uint8_t> data;

static const uint8_t *checksum_begin = nullptr;
static uint64_t checksum_length = 0;
static uint32_t checksum_number = 0;

static void _read(void *) {
	BcStartup::mark("pipeline file: reading starts");
	Ref<FileAccess> f = FileAccess::open(path_, FileAccess::READ);
	if (f.is_null()) {
		return;
	}
	const uint64_t length = f->get_length();
	if (length <= header || length - header > INT32_MAX || data.resize_uninitialized(length) != OK) {
		data.clear();
		return;
	}
	uint8_t *w = data.ptrw();
	if (f->get_buffer(w, header) != header) {
		data.clear();
		return;
	}
	// Read in pieces and hash them right away: they're still in the cache of the processor then, and one large read doesn't
	// hold up the main thread when it needs memory. The outcome is that of hash_murmur3_buffer over everything.
	const uint64_t piece = 1 << 20;
	const uint8_t *begin = w + header;
	const uint64_t rest = length - header;
	uint32_t number = HASH_MURMUR3_SEED;
	for (uint64_t place = 0; place < rest; place += piece) {
		const uint64_t n = MIN(piece, rest - place);
		if (f->get_buffer(w + header + place, n) != n) {
			data.clear();
			return;
		}
		const uint8_t *from_value = begin + place;
		for (uint64_t i = 0; i + 4 <= n; i += 4) {
			uint32_t word;
			memcpy(&word, from_value + i, 4);
			number = hash_murmur3_one_32(word, number);
		}
	}
	uint32_t tail = 0;
	for (uint64_t i = rest & 3; i > 0; i--) {
		tail = (tail << 8) | begin[(rest & ~uint64_t(3)) + i - 1];
	}
	if (rest & 3) {
		number ^= hash_rotl32(tail * 0xcc9e2d51, 15) * 0x1b873593;
	}
	checksum_begin = begin;
	checksum_length = rest;
	checksum_number = hash_fmix32(number ^ uint32_t(rest));
	BcStartup::mark("pipeline file: read and checked, MB", length / 1048576.0);
}

bool BcPipelineFile::needed(const String &p_gpu) {
	// NVIDIA keeps every built shader itself. With a folder of our own (see os_windows.cpp) that is enough. In a game with a
	// pipeline file of 1.3 GB, starting without it loaded 6 s faster with 2.7 GB less memory.
	const bool nvidia = p_gpu.containsn("nvidia") || p_gpu.containsn("geforce");
	const bool own_folder = !OS::get_singleton()->get_environment("__GL_SHADER_DISK_CACHE_PATH").is_empty();
	return BcSwitch("pipeline_file", !(nvidia && own_folder)).enabled();
}

bool BcPipelineFile::enabled() {
	static BcSwitch setting("pipeline_file_async", true);
	return setting.enabled();
}

void BcPipelineFile::begin(uint64_t p_header) {
	if (!enabled() || thread.is_started() || !path_.is_empty() || Engine::get_singleton()->is_editor_hint() || !GLOBAL_GET("rendering/rendering_device/pipeline_cache/enable")) {
		return;
	}
	// The name ends with that of the GPU, which isn't known yet here. The newest file is the most likely one; if it turns
	// out to be another, the engine simply reads the right one after all.
	const String folder = "user://vulkan";
	const String begin_name = "pipelines." + OS::get_singleton()->get_current_rendering_method() + ".";
	Ref<DirAccess> d = DirAccess::open(folder);
	if (d.is_null()) {
		return;
	}
	uint64_t newest = 0;
	for (const String &name : d->get_files()) {
		if (!name.begins_with(begin_name) || !name.ends_with(".cache") || name.ends_with(".editor.cache")) {
			continue;
		}
		const uint64_t time = FileAccess::get_modified_time(folder.path_join(name));
		if (path_.is_empty() || time > newest) {
			newest = time;
			path_ = folder.path_join(name);
		}
	}
	if (path_.is_empty()) {
		return;
	}
	if (!needed(path_.get_file())) {
		path_ = String();
		return;
	}
	header = p_header;
	thread.start(_read, nullptr);
}

bool BcPipelineFile::take(const String &p_path, Vector<uint8_t> &r_data) {
	if (thread.is_started()) {
		thread.wait_to_finish();
		BcStartup::mark("pipeline file: main thread has it");
	}
	if (p_path != path_ || data.is_empty()) {
		data.clear();
		return false;
	}
	r_data = data;
	data.clear();
	return true;
}

bool BcPipelineFile::checksum(const uint8_t *p_begin, uint64_t p_length, uint32_t &r_checksum) {
	if (!checksum_begin || p_begin != checksum_begin || p_length != checksum_length) {
		return false;
	}
	checksum_begin = nullptr; // After that something else can be at this address.
	r_checksum = checksum_number;
	return true;
}

void BcPipelineFile::generous_on() {
	if (thread.is_started()) {
		thread.wait_to_finish();
	}
	data.clear();
}
