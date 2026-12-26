/**************************************************************************/
/*  bc_shader_library.cpp                                                 */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_shader_library.h"

#include "core/config/bc_switch.h"
#include "core/io/compression.h"
#include "core/io/dir_access.h"
#include "core/io/file_access.h"
#include "core/io/stream_peer.h"
#include "core/os/mutex.h"
#include "core/os/os.h"
#include "core/os/thread.h"
#include "core/os/time.h"
#include "core/string/print_string.h"
#include "core/templates/hash_map.h"
#include "core/templates/hash_set.h"
#include "core/templates/local_vector.h"
#include "core/variant/variant.h"
#include "servers/rendering/bc_shader_crew.h"

#include <atomic>

namespace {

constexpr uint32_t MARK = 0x4c534342; // BCSL
constexpr uint32_t VERSION = 1; // Increase when the numbers in a recipe start to mean something else.
constexpr uint32_t NONE = UINT32_MAX;
constexpr uint32_t DAYS = 45; // Not used for this long: remove.
constexpr uint64_t KEEP_US = 20000000;
constexpr uint64_t SLOW_US = 100000; // From the storage of the driver a shader costs a few milliseconds at most.
// A single slow shader says nothing: a busy processor or a driver that waits for its storage gives a few of them, on all
// threads at once. Only when there are enough of them, at different moments, and they don't disappear among the fast
// ones, the storage of the driver is empty.
constexpr uint32_t MISSED = 12;
constexpr uint32_t WAVES = 3;
constexpr uint32_t PART = 10; // One in this many.

struct Shader {
	uint64_t hash = 0;
	uint8_t kind = 0;
	uint32_t length = 0; // Of the code, for compressing.
	Vector<uint8_t> code; // Compressed: all code together is tens of MB.
	String path_;
};

struct Target {
	uint64_t hash = 0;
	Vector<RD::AttachmentFormat> layers;
	Vector<RD::FramebufferPass> rounds;
	uint32_t eyes = 1;
};

struct VertexFormat {
	uint64_t hash = 0;
	Vector<RD::VertexAttribute> fields;
};

struct Rule {
	uint32_t shader = 0;
	uint32_t target = NONE;
	uint32_t vertices = NONE;
	uint32_t numbers[BcShaderLibrary::NUMBERS] = {};
	uint32_t day = 0;
	bool own = false; // Used here, so not only from the library that came with the game.

	bool provisional() const { return numbers[BcShaderLibrary::NUMBERS - 1] || target == NONE; }
};

Mutex mutex;
BcShaderLibrary::Builder builders[BcShaderLibrary::KIND_MAX];
LocalVector<Shader> shaders;
LocalVector<Target> targets;
LocalVector<VertexFormat> vertex_formats;
HashMap<uint64_t, uint32_t> shader_on_hash;
HashMap<uint64_t, uint32_t> target_on_hash;
HashMap<uint64_t, uint32_t> vertices_on_hash;
HashMap<int64_t, uint32_t> target_on_number; // Serials of RenderingDevice, only valid in this run.
HashMap<int64_t, uint32_t> vertices_on_number;
HashMap<uint64_t, Rule> lines;
HashSet<uint64_t> built; // With this executable and this driver, also in earlier runs.
HashSet<uint64_t> now_built; // In this run.
bool loaded_once = false;
bool changed = false;
bool writes = false;
uint64_t written_us = 0;
uint32_t checked = 0; // Requested behind the loading screen, and built before with this executable and driver.
uint32_t missed = 0; // Slow ones among those.
uint32_t waves = 0;
uint64_t wave_us = 0; // When the first of this wave was ready.
bool everything_reset = false;
bool loads = false;
uint32_t from_library = 0; // For the log.
uint32_t later_requested = 0; // By the game, of what was already built from the library in this run.
uint64_t later_requested_us = 0;

std::atomic<uint32_t> to_come = 0;
std::atomic<uint32_t> busy = 0; // Jobs of the library that aren't done yet.
std::atomic<bool> stopping = false;
std::atomic<bool> before_render_thread = false; // There is something for frame().
std::atomic<bool> save = false;
thread_local bool not_in_list = false;
thread_local int wait_depth = 0;

struct Gone {
	uint8_t kind = 0;
	void *shader = nullptr;
};
LocalVector<Gone> gone_to_todo;

// A material from the library, with what has to be built of it.
struct Task {
	uint32_t shader = 0;
	uint32_t day = 0; // The newest.
	LocalVector<uint64_t> hashes;
	bool operator<(const Task &p_other) const { return day > p_other.day; }
};

// [0] behind the loading screen, [1] during play.
LocalVector<Task> tasks[2]; // The first one is at the back.
LocalVector<Task> deferred[2]; // Waits for a global parameter that the game still has to create.
uint32_t walkers[2] = {};
bool walkers_start = false;
bool wants_prepared = false;

uint32_t today() {
	return uint32_t(Time::get_singleton()->get_unix_time_from_system() / 86400.0);
}

uint64_t mix(uint64_t p_a, uint64_t p_b) {
	uint64_t h = (p_a ^ (p_b + 0x9e3779b97f4a7c15ULL + (p_a << 6) + (p_a >> 2))) * 0xff51afd7ed558ccdULL;
	return h ^ (h >> 33);
}

uint64_t hash_target(const Target &p_target) {
	uint64_t h = mix(p_target.eyes, p_target.layers.size());
	for (const RD::AttachmentFormat &layer : p_target.layers) {
		h = mix(mix(h, layer.format), (uint64_t(layer.samples) << 32) | layer.usage_flags);
	}
	for (const RD::FramebufferPass &round : p_target.rounds) {
		for (const Vector<int32_t> *list : { &round.color_attachments, &round.input_attachments, &round.resolve_attachments, &round.preserve_attachments }) {
			h = mix(h, list->size());
			for (int32_t a : *list) {
				h = mix(h, uint32_t(a));
			}
		}
		h = mix(mix(h, uint32_t(round.depth_attachment)), uint32_t(round.depth_resolve_attachment));
	}
	return h;
}

uint64_t hash_vertices(const VertexFormat &p_vertices) {
	uint64_t h = p_vertices.fields.size();
	for (const RD::VertexAttribute &field : p_vertices.fields) {
		h = mix(mix(mix(h, (uint64_t(field.binding) << 32) | field.location), (uint64_t(field.offset) << 32) | field.stride), (uint64_t(field.format) << 32) | field.frequency);
	}
	return h;
}

uint64_t hash_rule(const Rule &p_rule) {
	uint64_t h = shaders[p_rule.shader].hash;
	h = mix(h, p_rule.target == NONE ? 0 : targets[p_rule.target].hash);
	h = mix(h, p_rule.vertices == NONE ? 0 : vertex_formats[p_rule.vertices].hash);
	for (uint32_t number : p_rule.numbers) {
		h = mix(h, number);
	}
	return h;
}

uint64_t hash_shader(uint8_t p_kind, const String &p_code) {
	return mix(p_code.hash64(), (uint64_t(p_kind) << 32) | uint32_t(p_code.length()));
}

Shader grab_in(uint8_t p_kind, uint64_t p_hash, const String &p_code, const String &p_path) {
	const CharString text = p_code.utf8();
	Shader shader;
	shader.hash = p_hash;
	shader.kind = p_kind;
	shader.path_ = p_path;
	shader.length = text.length();
	shader.code.resize(Compression::get_max_compressed_buffer_size(shader.length, Compression::MODE_ZSTD));
	const int64_t size = Compression::compress(shader.code.ptrw(), (const uint8_t *)text.get_data(), shader.length, Compression::MODE_ZSTD);
	shader.code.resize(MAX(int64_t(0), size));
	return shader;
}

String grab_out(const Shader &p_shader) {
	Vector<uint8_t> text;
	text.resize(p_shader.length);
	if (Compression::decompress(text.ptrw(), p_shader.length, p_shader.code.ptr(), p_shader.code.size(), Compression::MODE_ZSTD) != int64_t(p_shader.length)) {
		return String();
	}
	return String::utf8((const char *)text.ptr(), p_shader.length);
}

uint32_t find_shader(const Shader &p_shader) {
	const uint32_t *found = shader_on_hash.getptr(p_shader.hash);
	if (found) {
		return *found;
	}
	shader_on_hash.insert(p_shader.hash, shaders.size());
	shaders.push_back(p_shader);
	return shaders.size() - 1;
}

uint32_t find_target(Target &p_target) {
	p_target.hash = hash_target(p_target);
	const uint32_t *found = target_on_hash.getptr(p_target.hash);
	if (found) {
		return *found;
	}
	target_on_hash.insert(p_target.hash, targets.size());
	targets.push_back(p_target);
	return targets.size() - 1;
}

uint32_t find_vertices(VertexFormat &p_vertices) {
	p_vertices.hash = hash_vertices(p_vertices);
	const uint32_t *found = vertices_on_hash.getptr(p_vertices.hash);
	if (found) {
		return *found;
	}
	vertices_on_hash.insert(p_vertices.hash, vertex_formats.size());
	vertex_formats.push_back(p_vertices);
	return vertex_formats.size() - 1;
}

// ----- Files -----

String list_own() {
	const String folder = OS::get_singleton()->get_environment("BOULDERCAT_SHADER_LIBRARY_DIR"); // For testing.
	return (folder.is_empty() ? OS::get_singleton()->get_user_data_dir() : folder).path_join("bouldercat_shaders.bin");
}

String list_game() {
	return OS::get_singleton()->get_executable_path().get_base_dir().path_join("bouldercat_shaders.bin");
}

// Next to the shaders of the driver: if someone removes those, this goes along.
String built_path() {
	String folder = OS::get_singleton()->get_environment("BOULDERCAT_SHADER_LIBRARY_DIR");
	if (folder.is_empty()) {
		folder = OS::get_singleton()->get_environment("__GL_SHADER_DISK_CACHE_PATH");
	}
	return (folder.is_empty() ? OS::get_singleton()->get_user_data_dir() : folder).path_join("bouldercat_built.bin");
}

// If the executable or the driver changes, the driver builds everything again.
uint64_t built_mark() {
	static uint64_t mark = 0;
	if (mark == 0) {
		const String exe = OS::get_singleton()->get_executable_path();
		uint64_t h = RD::get_singleton()->get_device_pipeline_cache_uuid().hash64();
		h = mix(h, FileAccess::get_modified_time(exe));
		h = mix(h, FileAccess::get_size(exe));
		mark = h | 1;
	}
	return mark;
}

void keep(const String &p_path, const Vector<uint8_t> &p_content) {
	{
		Ref<FileAccess> f = FileAccess::open(p_path + ".new", FileAccess::WRITE);
		if (f.is_null()) {
			return; // A folder that isn't writable. Go on without then.
		}
		f->store_32(MARK);
		f->store_32(VERSION);
		f->store_32(p_content.size());
		f->store_32(hash_murmur3_buffer(p_content.ptr(), p_content.size()));
		f->store_buffer(p_content.ptr(), p_content.size());
		if (f->get_error() != OK) {
			return;
		}
	}
	// First everything under another name, so that an interrupted start leaves no half file behind.
	DirAccess::rename_absolute(p_path + ".new", p_path);
}

Ref<StreamPeerBuffer> read(const String &p_path) {
	Ref<FileAccess> f = FileAccess::open(p_path, FileAccess::READ);
	if (f.is_null() || f->get_length() < 16 || f->get_32() != MARK || f->get_32() != VERSION) {
		return Ref<StreamPeerBuffer>();
	}
	const uint32_t size = f->get_32();
	const uint32_t checksum = f->get_32();
	if (size != f->get_length() - 16) {
		return Ref<StreamPeerBuffer>();
	}
	const Vector<uint8_t> content = f->get_buffer(size);
	if (content.size() != int64_t(size) || hash_murmur3_buffer(content.ptr(), size) != checksum) {
		return Ref<StreamPeerBuffer>();
	}
	Ref<StreamPeerBuffer> s;
	s.instantiate();
	s->set_data_array(content);
	return s;
}

void set_short_list(const Ref<StreamPeerBuffer> &s, const Vector<int32_t> &p_list) {
	s->put_u32(p_list.size());
	for (int32_t a : p_list) {
		s->put_32(a);
	}
}

Vector<int32_t> take_short_list(const Ref<StreamPeerBuffer> &s) {
	Vector<int32_t> list;
	for (uint32_t i = s->get_u32(); i > 0; i--) {
		list.push_back(s->get_32());
	}
	return list;
}

// What has to be written, put aside so that nobody has to wait for the writing.
struct Copy {
	LocalVector<Shader> shaders;
	LocalVector<Target> targets;
	LocalVector<VertexFormat> vertex_formats;
	LocalVector<Rule> lines;
	LocalVector<uint64_t> built;
};

Vector<uint8_t> make_list(const Copy &k) {
	Ref<StreamPeerBuffer> s;
	s.instantiate();
	s->put_u32(k.targets.size());
	for (const Target &target : k.targets) {
		s->put_u32(target.eyes);
		s->put_u32(target.layers.size());
		for (const RD::AttachmentFormat &layer : target.layers) {
			s->put_u32(layer.format);
			s->put_u32(layer.samples);
			s->put_u32(layer.usage_flags);
		}
		s->put_u32(target.rounds.size());
		for (const RD::FramebufferPass &round : target.rounds) {
			set_short_list(s, round.color_attachments);
			set_short_list(s, round.input_attachments);
			set_short_list(s, round.resolve_attachments);
			set_short_list(s, round.preserve_attachments);
			s->put_32(round.depth_attachment);
			s->put_32(round.depth_resolve_attachment);
		}
	}
	s->put_u32(k.vertex_formats.size());
	for (const VertexFormat &vertices : k.vertex_formats) {
		s->put_u32(vertices.fields.size());
		for (const RD::VertexAttribute &field : vertices.fields) {
			s->put_u32(field.binding);
			s->put_u32(field.location);
			s->put_u32(field.offset);
			s->put_u32(field.format);
			s->put_u32(field.stride);
			s->put_u32(field.frequency);
		}
	}

	// Only shaders that still have a line belonging to them.
	LocalVector<uint32_t> serials;
	serials.resize(k.shaders.size());
	for (uint32_t &serial : serials) {
		serial = NONE;
	}
	LocalVector<uint32_t> used;
	for (const Rule &rule : k.lines) {
		if (serials[rule.shader] == NONE) {
			serials[rule.shader] = used.size();
			used.push_back(rule.shader);
		}
	}
	s->put_u32(used.size());
	for (uint32_t serial : used) {
		const Shader &shader = k.shaders[serial];
		s->put_u8(shader.kind);
		s->put_u64(shader.hash);
		s->put_utf8_string(shader.path_);
		s->put_u32(shader.length);
		s->put_u32(shader.code.size());
		s->put_data(shader.code.ptr(), shader.code.size());
	}
	s->put_u32(k.lines.size());
	for (const Rule &rule : k.lines) {
		s->put_u32(serials[rule.shader]);
		s->put_u32(rule.target);
		s->put_u32(rule.vertices);
		for (uint32_t number : rule.numbers) {
			s->put_u32(number);
		}
		s->put_u32(rule.day);
	}
	return s->get_data_array();
}

// The content was verified already (see read), so this is what make_list wrote.
void read_list(const Ref<StreamPeerBuffer> &s, bool p_own) {
	LocalVector<uint32_t> target_numbers, vertices_numbers, shader_numbers;
	for (uint32_t i = s->get_u32(); i > 0; i--) {
		Target target;
		target.eyes = s->get_u32();
		for (uint32_t j = s->get_u32(); j > 0; j--) {
			RD::AttachmentFormat layer;
			layer.format = RD::DataFormat(s->get_u32());
			layer.samples = RD::TextureSamples(s->get_u32());
			layer.usage_flags = s->get_u32();
			target.layers.push_back(layer);
		}
		for (uint32_t j = s->get_u32(); j > 0; j--) {
			RD::FramebufferPass round;
			round.color_attachments = take_short_list(s);
			round.input_attachments = take_short_list(s);
			round.resolve_attachments = take_short_list(s);
			round.preserve_attachments = take_short_list(s);
			round.depth_attachment = s->get_32();
			round.depth_resolve_attachment = s->get_32();
			target.rounds.push_back(round);
		}
		target_numbers.push_back(find_target(target));
	}
	for (uint32_t i = s->get_u32(); i > 0; i--) {
		VertexFormat vertices;
		for (uint32_t j = s->get_u32(); j > 0; j--) {
			RD::VertexAttribute field;
			field.binding = s->get_u32();
			field.location = s->get_u32();
			field.offset = s->get_u32();
			field.format = RD::DataFormat(s->get_u32());
			field.stride = s->get_u32();
			field.frequency = RD::VertexFrequency(s->get_u32());
			vertices.fields.push_back(field);
		}
		vertices_numbers.push_back(find_vertices(vertices));
	}
	for (uint32_t i = s->get_u32(); i > 0; i--) {
		Shader shader;
		shader.kind = s->get_u8();
		shader.hash = s->get_u64();
		shader.path_ = s->get_utf8_string();
		shader.length = s->get_u32();
		const uint32_t size = s->get_u32();
		shader.code.resize(size);
		s->get_data(shader.code.ptrw(), size);
		shader_numbers.push_back(find_shader(shader));
	}
	const uint32_t day = today();
	for (uint32_t i = s->get_u32(); i > 0; i--) {
		Rule rule;
		const uint32_t shader = s->get_u32();
		const uint32_t target = s->get_u32();
		const uint32_t vertices = s->get_u32();
		for (uint32_t &number : rule.numbers) {
			number = s->get_u32();
		}
		rule.day = s->get_u32();
		if (p_own && rule.day + DAYS < day) {
			continue;
		}
		rule.shader = shader_numbers[shader];
		rule.target = target == NONE ? NONE : target_numbers[target];
		rule.vertices = vertices == NONE ? NONE : vertices_numbers[vertices];
		rule.own = p_own;
		const uint64_t hash = hash_rule(rule);
		Rule *existing = lines.getptr(hash);
		if (!existing) {
			lines.insert(hash, rule);
		} else if (p_own && !existing->own) {
			existing->own = true;
			existing->day = MAX(existing->day, rule.day);
		}
	}
}

void read_everything() {
	loaded_once = true;
	const uint64_t begin = OS::get_singleton()->get_ticks_usec();
	Ref<StreamPeerBuffer> own = read(list_own());
	if (own.is_valid()) {
		read_list(own, true);
	}
	Ref<StreamPeerBuffer> game = read(list_game());
	if (game.is_valid()) {
		read_list(game, false);
	}
	Ref<StreamPeerBuffer> s = read(built_path());
	if (s.is_valid() && s->get_u64() == built_mark()) {
		for (uint32_t i = s->get_u32(); i > 0; i--) {
			built.insert(s->get_u64());
		}
	}
	if (BcShaderLibrary::logbook()) {
		print_line(vformat("BCSHADERLIB read in %.1f ms: %d shaders of %d materials (own library %s, library of the game %s), %d already built with this executable and driver", (OS::get_singleton()->get_ticks_usec() - begin) / 1000.0, lines.size(), shaders.size(), own.is_valid() ? "yes" : "no", game.is_valid() ? "yes" : "no", built.size()));
	}
}

void write_everything() {
	Copy k;
	{
		MutexLock lock(mutex);
		if (!loaded_once) {
			read_everything(); // Otherwise what was there gets lost.
		}
		k.shaders = shaders;
		k.targets = targets;
		k.vertex_formats = vertex_formats;
		k.lines.reserve(lines.size());
		for (const KeyValue<uint64_t, Rule> &kv : lines) {
			if (kv.value.own) {
				k.lines.push_back(kv.value);
			}
		}
		k.built.reserve(built.size());
		for (uint64_t hash : built) {
			k.built.push_back(hash);
		}
		changed = false;
	}
	keep(list_own(), make_list(k));
	Ref<StreamPeerBuffer> s;
	s.instantiate();
	s->put_u64(built_mark());
	s->put_u32(k.built.size());
	for (uint64_t hash : k.built) {
		s->put_u64(hash);
	}
	keep(built_path(), s->get_data_array());
}

// ----- Jobs -----

struct Counts { // Counts until it's cleaned up, also if it never got its turn.
	Counts() { busy++; }
	~Counts() { busy--; }
};

class WriteJob : public BcShaderCrew::Job {
	Counts counts;

public:
	BcShaderCrew::Kind kind() const override { return BcShaderCrew::NO_SHADER; }
	void perform() override {
		if (!stopping) { // Otherwise stop() does it.
			write_everything();
		}
		MutexLock lock(mutex);
		writes = false;
		written_us = OS::get_singleton()->get_ticks_usec();
	}
};

struct SharedState {
	uint8_t kind = 0;
	void *shader = nullptr;
	std::atomic<uint32_t> still = 1;
};

void fade_begin(SharedState *p_shared) {
	if (--p_shared->still == 0) {
		MutexLock lock(mutex);
		gone_to_todo.push_back({ p_shared->kind, p_shared->shader });
		before_render_thread = true;
		memdelete(p_shared);
	}
}

class BuildJob : public BcShaderCrew::Job {
	Counts counts;
	SharedState *shared;
	uint64_t hash;
	BcShaderLibrary::Recipe recipe;

public:
	BcShaderCrew::Kind kind() const override { return BcShaderCrew::FROM_LIBRARY; }
	void perform() override {
		if (stopping) {
			return;
		}
		{
			MutexLock lock(mutex);
			if (now_built.has(hash)) {
				return; // The game was earlier.
			}
		}
		not_in_list = true;
		builders[shared->kind].build(shared->shader, recipe);
		not_in_list = false;
		MutexLock lock(mutex);
		from_library++;
		now_built.insert(hash);
		if (!built.has(hash)) {
			built.insert(hash);
			changed = true;
		}
	}
	BuildJob(SharedState *p_shared, uint64_t p_hash, const BcShaderLibrary::Recipe &p_recipe) :
			shared(p_shared), hash(p_hash), recipe(p_recipe) {
		shared->still++;
	}
	~BuildJob() override { fade_begin(shared); }
};

// Handles the materials one by one: prepares the shader code and puts the shaders that belong to it in front of the
// queue. Only a few run at the same time. That way there are never many materials in memory, and translating the code
// (after a change in the engine, in the WorkerThreadPool) doesn't hold up loading.
class Walker : public BcShaderCrew::Job {
	Counts counts;
	const int which;

	void _perform(const Task &p_task) const {
		Shader shader;
		LocalVector<uint64_t> todo;
		LocalVector<Rule> todo_lines;
		{
			MutexLock lock(mutex);
			shader = shaders[p_task.shader];
			for (uint64_t hash : p_task.hashes) {
				if (!now_built.has(hash)) {
					todo.push_back(hash);
					todo_lines.push_back(lines[hash]);
				}
			}
		}
		const String code = grab_out(shader);
		if (todo.is_empty() || code.is_empty()) {
			return;
		}
		const BcShaderLibrary::Builder &builder = builders[shader.kind];
		if (!builder.supported(code)) {
			MutexLock lock(mutex);
			deferred[which].push_back(p_task);
			before_render_thread = true;
			return;
		}
		not_in_list = true;
		void *made = builder.make(code, shader.path_);
		not_in_list = false;

		SharedState *shared = memnew(SharedState);
		shared->kind = shader.kind;
		shared->shader = made;
		for (uint32_t i = 0; i < todo.size(); i++) {
			const Rule &rule = todo_lines[i];
			BcShaderLibrary::Recipe recipe;
			memcpy(recipe.numbers, rule.numbers, sizeof(recipe.numbers));
			if (rule.target != NONE) {
				Target target;
				{
					MutexLock lock(mutex);
					target = targets[rule.target];
				}
				recipe.framebuffer = RD::get_singleton()->framebuffer_format_create_multipass(target.layers, target.rounds, target.eyes);
				if (recipe.framebuffer == RD::INVALID_ID) {
					continue;
				}
			}
			if (rule.vertices != NONE) {
				VertexFormat vertices;
				{
					MutexLock lock(mutex);
					vertices = vertex_formats[rule.vertices];
				}
				recipe.vertex = RD::get_singleton()->vertex_format_create(vertices.fields);
				if (recipe.vertex == RD::INVALID_ID) {
					continue;
				}
			}
			BcShaderCrew::set(memnew(BuildJob(shared, todo[i], recipe)), which ? BcShaderCrew::LATER : BcShaderCrew::LIST, true);
		}
		fade_begin(shared);
	}

public:
	BcShaderCrew::Kind kind() const override { return BcShaderCrew::NO_SHADER; }
	void perform() override {
		Task task;
		{
			MutexLock lock(mutex);
			if (stopping || tasks[which].is_empty()) {
				walkers[which]--;
				return;
			}
			task = tasks[which][tasks[which].size() - 1];
			tasks[which].resize(tasks[which].size() - 1);
		}
		_perform(task);
		if (which == 0) {
			to_come -= task.hashes.size();
		}
		BcShaderCrew::set(memnew(Walker(which)), which ? BcShaderCrew::LATER : BcShaderCrew::LIST);
	}
	Walker(int p_which) :
			which(p_which) {}
};

// What still has to be built: behind the loading screen what a frame has to wait for, after that the rest.
void set_ready(bool p_later) {
	LocalVector<Task> new_;
	uint32_t count = 0;
	MutexLock lock(mutex);
	if (!loaded_once) {
		read_everything();
	}
	HashMap<uint32_t, uint32_t> task_from;
	for (const KeyValue<uint64_t, Rule> &kv : lines) {
		const Rule &rule = kv.value;
		if (rule.provisional() == p_later || now_built.has(kv.key) || built.has(kv.key)) {
			continue;
		}
		const uint32_t *serial = task_from.getptr(rule.shader);
		if (!serial) {
			serial = &task_from.insert(rule.shader, new_.size())->value;
			new_.push_back(Task());
			new_[*serial].shader = rule.shader;
		}
		new_[*serial].day = MAX(new_[*serial].day, rule.day);
		new_[*serial].hashes.push_back(kv.key);
		count++;
		const BcShaderLibrary::Builder &builder = builders[shaders[rule.shader].kind];
		wants_prepared = wants_prepared || (builder.wants_prepared && builder.wants_prepared(rule.numbers));
	}
	if (count == 0) {
		return;
	}
	new_.sort();
	new_.invert(); // What was used last goes first, so it's at the back.
	if (!p_later) {
		to_come += count;
		for (const Task &task : tasks[0]) {
			to_come -= task.hashes.size();
		}
	}
	tasks[p_later] = new_; // What was left of a previous time is in here too.
	deferred[p_later].clear();
	walkers_start = true;
	before_render_thread = true;
	print_line(vformat("BCSHADERLIB %s: %d shaders of %d materials", p_later ? "during play, in the background" : "behind the loading screen", count, new_.size()));
}

class PrepareJob : public BcShaderCrew::Job {
	Counts counts;
	bool later;

public:
	BcShaderCrew::Kind kind() const override { return BcShaderCrew::NO_SHADER; }
	void perform() override {
		if (!stopping) {
			set_ready(later);
		}
	}
	PrepareJob(bool p_later) :
			later(p_later) {}
};

} // namespace

bool BcShaderLibrary::enabled() {
	static const bool state = BcShaderCrew::enabled() && BcSwitch("shader_library", true).enabled();
	return state;
}

bool BcShaderLibrary::logbook() {
	static const bool state = OS::get_singleton()->get_environment("BOULDERCAT_SHADER_LOG") == "1";
	return state;
}

void BcShaderLibrary::set_builder(Kind p_kind, const Builder &p_builder) {
	builders[p_kind] = p_builder;
	built_mark(); // On exit the name of the executable isn't known anymore.
}

void BcShaderLibrary::record(Kind p_kind, uint32_t &r_serial, const String &p_code, const String &p_path, const Recipe &p_recipe, uint64_t p_duration_us) {
	if (!enabled() || stopping || not_in_list) {
		return;
	}
	Shader new_;
	if (r_serial == 0) {
		const uint64_t hash = hash_shader(p_kind, p_code);
		mutex.lock();
		const uint32_t *found = shader_on_hash.getptr(hash);
		if (found) {
			r_serial = *found + 1;
		}
		mutex.unlock();
		if (r_serial == 0) {
			new_ = grab_in(p_kind, hash, p_code, p_path);
		}
	}
	bool reset = false;
	{
		MutexLock lock(mutex);
		if (stopping) {
			return;
		}
		Rule rule;
		if (p_recipe.framebuffer != RD::INVALID_ID) {
			const uint32_t *found = target_on_number.getptr(p_recipe.framebuffer);
			if (!found) {
				Target target;
				const bool good = RD::get_singleton()->bc_describe_target(p_recipe.framebuffer, target.layers, target.rounds, target.eyes);
				found = &target_on_number.insert(p_recipe.framebuffer, good ? find_target(target) : NONE)->value;
			}
			rule.target = *found;
			if (rule.target == NONE) {
				return; // Can't be recreated, such as a target without textures.
			}
		}
		if (p_recipe.vertex != RD::INVALID_ID) {
			const uint32_t *found = vertices_on_number.getptr(p_recipe.vertex);
			if (!found) {
				VertexFormat vertices;
				const bool good = RD::get_singleton()->bc_describe_vertices(p_recipe.vertex, vertices.fields);
				found = &vertices_on_number.insert(p_recipe.vertex, good ? find_vertices(vertices) : NONE)->value;
			}
			rule.vertices = *found;
			if (rule.vertices == NONE) {
				return;
			}
		}
		if (r_serial == 0) {
			r_serial = find_shader(new_) + 1;
		}
		rule.shader = r_serial - 1;
		memcpy(rule.numbers, p_recipe.numbers, sizeof(rule.numbers));
		rule.day = today();
		rule.own = true;

		const uint64_t hash = hash_rule(rule);
		if (now_built.has(hash)) {
			later_requested++;
			later_requested_us += p_duration_us;
		}
		Rule *existing = lines.getptr(hash);
		if (!existing) {
			lines.insert(hash, rule);
			changed = true;
		} else if (!existing->own || existing->day != rule.day) {
			existing->own = true;
			existing->day = rule.day;
			changed = true;
		}
		if (loads && !everything_reset && !now_built.has(hash) && built.has(hash)) {
			checked++;
			if (p_duration_us > SLOW_US) {
				missed++;
				const uint64_t now = OS::get_singleton()->get_ticks_usec();
				if (now - p_duration_us >= wave_us) { // Started after the previous one was done.
					waves++;
					wave_us = now;
				}
				if (missed >= MISSED && waves >= WAVES && missed * PART >= checked) {
					// The driver lost its storage. What was built in this run is still right.
					everything_reset = reset = true;
					built = now_built;
				}
			}
		}
		now_built.insert(hash);
		if (!built.has(hash)) {
			built.insert(hash);
			changed = true;
		}
		if (changed) {
			save.store(true, std::memory_order_relaxed);
		}
	}
	if (reset) {
		print_line(vformat("BCSHADERLIB the driver lost its storage: %d of %d shaders slow", missed, checked));
		BcShaderCrew::set(memnew(PrepareJob(false)), BcShaderCrew::URGENT);
	}
}

bool BcShaderLibrary::is_from_library() {
	return not_in_list;
}

void BcShaderLibrary::loading(bool p_loading) {
	if (!enabled() || stopping) {
		return;
	}
	{
		MutexLock lock(mutex);
		loads = p_loading;
	}
	BcShaderCrew::set(memnew(PrepareJob(!p_loading)), BcShaderCrew::URGENT);
}

uint32_t BcShaderLibrary::still_to_come() {
	return to_come;
}

void BcShaderLibrary::frame() {
	const bool writing = save.load(std::memory_order_relaxed);
	if (likely(!before_render_thread.load(std::memory_order_relaxed) && !writing)) {
		return;
	}
	static uint32_t counter = 0;
	static uint32_t postpone_rounds = 0;
	counter++;
	if (!mutex.try_lock()) {
		return; // Someone is reading the list. Next frame then.
	}
	LocalVector<Gone> gone;
	for (int i = 0; i < 2 && !gone_to_todo.is_empty(); i++) { // Dozens of shaders belong to it, so a few per frame.
		gone.push_back(gone_to_todo[gone_to_todo.size() - 1]);
		gone_to_todo.resize(gone_to_todo.size() - 1);
	}
	if (counter % 60 == 0 && !(deferred[0].is_empty() && deferred[1].is_empty())) {
		postpone_rounds++;
		for (int i = 0; i < 2; i++) {
			for (const Task &task : deferred[i]) {
				if (postpone_rounds < 200) { // After that the value won't come anymore.
					tasks[i].push_back(task);
					to_come += i == 0 ? task.hashes.size() : 0;
					walkers_start = true;
				}
			}
			deferred[i].clear();
		}
	}
	int start[2] = {};
	const bool prepare = walkers_start && wants_prepared;
	if (walkers_start) {
		for (int i = 0; i < 2; i++) {
			const uint32_t how_many = MIN(i ? 1u : 6u, tasks[i].size());
			if (how_many > walkers[i]) {
				start[i] = how_many - walkers[i];
				walkers[i] = how_many;
			}
		}
		walkers_start = wants_prepared = false;
	}
	const uint64_t now = OS::get_singleton()->get_ticks_usec();
	const bool now_writing = writing && !writes && !stopping && now - written_us > KEEP_US;
	if (now_writing) {
		writes = true;
		save.store(false, std::memory_order_relaxed);
	}
	before_render_thread = !(gone_to_todo.is_empty() && deferred[0].is_empty() && deferred[1].is_empty());
	mutex.unlock();

	for (const Gone &w : gone) {
		builders[w.kind].gone(w.shader);
	}
	if (prepare) {
		for (const Builder &builder : builders) {
			if (builder.prepared) {
				builder.prepared();
			}
		}
	}
	for (int i = 0; i < 2; i++) {
		for (int j = 0; j < start[i]; j++) {
			BcShaderCrew::set(memnew(Walker(i)), i ? BcShaderCrew::LATER : BcShaderCrew::LIST);
		}
	}
	if (now_writing) {
		BcShaderCrew::set(memnew(WriteJob), BcShaderCrew::LATER);
	}
}

void BcShaderLibrary::rem() {
	if (!RenderingDevice::get_singleton() || !enabled() || stopping) {
		return;
	}
	stopping = true;
	do {
		BcShaderCrew::forget_list(); // What is still busy may just have put something in the queue.
	} while (busy > 0);
}

void BcShaderLibrary::stop() {
	if (!enabled()) {
		return;
	}
	rem();
	for (const Gone &w : gone_to_todo) {
		builders[w.kind].gone(w.shader);
	}
	gone_to_todo.clear();
	if (changed) {
		write_everything();
	}
	if (logbook() && checked > 0) {
		print_line(vformat("BCSHADERLIB from the storage of the driver: %d shaders behind the loading screen, %d of them slow at %d moments", checked, missed, waves));
	}
	if (from_library > 0) {
		print_line(vformat("BCSHADERLIB end: %d shaders built from the library. The game asked for %d of them later, average %.1f ms", from_library, later_requested, later_requested ? later_requested_us / 1000.0 / later_requested : 0.0));
	}
	MutexLock lock(mutex);
	shaders.reset();
	targets.reset();
	vertex_formats.reset();
	lines.clear();
}

// ----- Log -----

String BcShaderLibrary::describe(const String &p_code, const String &p_path) {
	String text = p_path.is_empty() ? String("(material without a file)") : p_path;
	if (p_path.is_empty() || p_path.contains("::")) {
		// Then the settings and the textures say the most.
		int from_value = p_code.find("render_mode ");
		if (from_value >= 0) {
			from_value += 12;
			text += " " + p_code.substr(from_value, MIN(160, MAX(0, p_code.find_char(';', from_value) - from_value)));
		}
		from_value = 0;
		for (int textures = 0; textures < 6 && (from_value = p_code.find("uniform sampler2D ", from_value)) >= 0; textures++) {
			from_value += 18;
			int end = from_value;
			while (end < p_code.length() && is_ascii_identifier_char(p_code[end])) {
				end++;
			}
			text += (textures ? "+" : " | ") + p_code.substr(from_value, end - from_value);
		}
	}
	return text + vformat(" #%08x", p_code.hash());
}

void BcShaderLibrary::WaitMeasurement::_begin() {
	if (wait_depth++ == 0 && Thread::is_main_thread()) {
		begin = OS::get_singleton()->get_ticks_usec();
	} else {
		wait_depth--;
	}
}

void BcShaderLibrary::WaitMeasurement::_finish() const {
	wait_depth--;
	const uint64_t now = OS::get_singleton()->get_ticks_usec();
	if (now - begin > 20000) {
		print_line(vformat("BCSHADERWAIT t=%.1f the frame waited %.0f ms for %s", now / 1000000.0, (now - begin) / 1000.0, code && path_ ? BcShaderLibrary::describe(*code, *path_) : RD::get_singleton()->bc_shader_name(shader)));
	}
}
