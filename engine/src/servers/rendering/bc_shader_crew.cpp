/**************************************************************************/
/*  bc_shader_crew.cpp                                                    */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_shader_crew.h"

#include "core/config/bc_switch.h"
#include "core/object/worker_thread_pool.h"
#include "core/os/condition_variable.h"
#include "core/os/mutex.h"
#include "core/os/os.h"
#include "core/os/bc_cores.h"
#include "core/os/thread.h"
#include "core/string/print_string.h"
#include "core/templates/hash_map.h"
#include "core/templates/local_vector.h"
#include "core/templates/self_list.h"
#include "core/variant/variant.h"
#include "servers/rendering/bc_shader_library.h"

#ifdef WINDOWS_ENABLED
#include <windows.h>
#endif

namespace {

struct Work {
	BcShaderCrew::Job *job = nullptr;
	uint64_t serial = 0;
	BcShaderCrew::Queue queue = BcShaderCrew::PLAIN;
	BcShaderCrew::Kind kind = BcShaderCrew::FROM_GAME;
	int thread = -1; // Who is working on it; -1 if it's still in the queue.
	SelfList<Work> in_queue;
	Work() :
			in_queue(this) {}
};

struct ThreadInfo {
	Thread thread;
	int serial = 0;
	bool helper = false; // Only takes part behind the loading screen of a first start.
#ifdef WINDOWS_ENABLED
	HANDLE handle = nullptr;
#endif
};

BinaryMutex mutex;
ConditionVariable there_is_work;
ConditionVariable there_is_helper_work;
ConditionVariable something_is_ready;
HashMap<uint64_t, Work *> open_work; // In the queue or being handled. Done is out.
SelfList<Work>::List rows[BcShaderCrew::QUEUE_MAX];
uint32_t in_queue = 0;
uint32_t open_urgent = 0;
uint32_t pending_later = 0;
uint32_t open_game = 0;
uint32_t open_list = 0; // Without what may come later.
int busy_later = 0;
uint32_t built = 0;
int64_t average_us = 0; // Build time per shader, of the last few dozen.
int64_t average_short_us = 0; // Same, but a single outlier doesn't weigh heavily.
bool batch = false; // There are so many that the other cores may take part.
LocalVector<ThreadInfo *> crew;
uint32_t fixed_threads = 0; // The rest of the crew are helper threads.
int other_cores = 0;
uint64_t next = 1;
bool stopping = false;
bool loading_screen = false;
bool cold = false;
uint64_t only_list_us = 0; // Since when the loading screen only waits for the library.

constexpr int LATER_THREADS = 4; // During play, on cores the game doesn't use.
constexpr double LIST_MAX_S = 90.0; // The loading screen may wait this long for the library; the rest continues after that.

void with_priority(ThreadInfo *p_thread, bool p_priority) {
#ifdef WINDOWS_ENABLED
	if (p_thread->handle) {
		SetThreadPriority(p_thread->handle, p_priority ? THREAD_PRIORITY_NORMAL : (p_thread->helper ? THREAD_PRIORITY_LOWEST : THREAD_PRIORITY_BELOW_NORMAL));
	}
#endif
}

Work *grab() {
	for (int i = 0; i < BcShaderCrew::QUEUE_MAX; i++) {
		if (!rows[i].first() || (i == BcShaderCrew::LATER && busy_later >= LATER_THREADS && !stopping)) {
			continue;
		}
		Work *work = rows[i].first()->self();
		rows[i].remove(&work->in_queue);
		in_queue--;
		if (i == BcShaderCrew::LATER) {
			busy_later++;
		}
		return work;
	}
	return nullptr;
}

// How long the loading screen may still wait for the library.
double list_still_s() {
	if (!loading_screen) {
		return 0.0;
	}
	if (open_game > 0) {
		only_list_us = 0;
		return LIST_MAX_S;
	}
	const uint64_t now = OS::get_singleton()->get_ticks_usec();
	if (only_list_us == 0) {
		only_list_us = now;
	}
	return MAX(0.0, LIST_MAX_S - (now - only_list_us) / 1000000.0);
}

bool helper_may() {
	return loading_screen && cold;
}

void thread_does(void *p_self);

void start_thread(bool p_helper) {
	ThreadInfo *thread = memnew(ThreadInfo);
	thread->serial = crew.size();
	thread->helper = p_helper;
	crew.push_back(thread);
	thread->thread.start(thread_does, thread);
}

void helper_add() {
	if (!helper_may() || crew.is_empty() || stopping) {
		return;
	}
	if (crew.size() == fixed_threads) {
		// Only if the fixed threads are on other cores than the game, otherwise they get in each other's way.
		static const String fixed = OS::get_singleton()->get_environment("BOULDERCAT_SHADER_HELPERS"); // For testing.
		const int count = fixed.is_empty() ? (other_cores > 0 ? int(fixed_threads) - 1 : 0) : fixed.to_int();
		for (int i = 0; i < count; i++) {
			start_thread(true);
		}
		print_line(vformat("BCSHADERS first start: %d helper threads added behind the loading screen", count));
	}
	there_is_helper_work.notify_all();
}

// From the storage of the driver a shader costs a few milliseconds, building half a second to a whole one.
void count_up(int64_t p_us) {
	built++;
	average_us += (p_us - average_us) / 16;
	average_short_us += (MIN(p_us, int64_t(400000)) - average_short_us) / 16;
	const bool now = average_short_us > (cold ? 20000 : 60000);
	if (now != cold) {
		cold = now;
		BcShaderCrew::set_cold(now);
		helper_add();
	}
}

void build(Work *p_work, MutexLock<BinaryMutex> &p_lock) {
	p_lock.temp_unlock();
	const uint64_t begin = OS::get_singleton()->get_ticks_usec();
	p_work->job->perform();
	const uint64_t duration = OS::get_singleton()->get_ticks_usec() - begin;
	memdelete(p_work->job);
	p_lock.temp_relock();
	if (p_work->kind != BcShaderCrew::NO_SHADER) {
		count_up(duration);
	}
}

void ready(Work *p_work) {
	open_work.erase(p_work->serial);
	if (p_work->queue == BcShaderCrew::URGENT && p_work->kind == BcShaderCrew::FROM_GAME) {
		open_urgent--;
	}
	if (p_work->queue == BcShaderCrew::LATER) {
		pending_later--;
		if (p_work->thread >= 0) {
			busy_later--;
		}
	} else if (p_work->kind == BcShaderCrew::FROM_GAME) {
		open_game--;
	} else if (p_work->kind == BcShaderCrew::FROM_LIBRARY) {
		open_list--;
	}
	memdelete(p_work);
	if (batch && open_work.is_empty()) {
		batch = false;
		BcCores::shader_cores_open(false);
	}
	something_is_ready.notify_all();
}

void thread_does(void *p_self) {
	ThreadInfo *self = static_cast<ThreadInfo *>(p_self);
	Thread::set_name(vformat("Shaders %d", self->serial));
	if (!self->helper) {
		BcCores::to_background_cores(true); // Only if that switch is on.
		BcCores::shader_cores_thread();
	}

	MutexLock lock(mutex);
#ifdef WINDOWS_ENABLED
	DuplicateHandle(GetCurrentProcess(), GetCurrentThread(), GetCurrentProcess(), &self->handle, 0, FALSE, DUPLICATE_SAME_ACCESS);
#endif
	with_priority(self, false);
	while (true) {
		Work *work = self->helper && !helper_may() ? nullptr : grab();
		if (!work) {
			if (stopping) {
				return;
			}
			(self->helper ? there_is_helper_work : there_is_work).wait(lock);
			continue;
		}
		work->thread = self->serial;

		build(work, lock);
		with_priority(self, false);
		ready(work);
	}
}

} // namespace

bool BcShaderCrew::enabled() {
	static const bool state = BcSwitch("shader_crew", true).enabled() && WorkerThreadPool::get_singleton()->get_thread_count() > 1;
	return state;
}

uint64_t BcShaderCrew::set(Job *p_job, Queue p_queue, bool p_foreground) {
	Work *work = memnew(Work);
	work->job = p_job;
	work->queue = p_queue;
	work->kind = p_job->kind();

	MutexLock lock(mutex);
	if (crew.is_empty()) {
		stopping = false;
		// One core stays free for the main thread.
		const int count = MAX(1, WorkerThreadPool::get_singleton()->get_thread_count() - 1);
		other_cores = BcCores::shader_cores_begin();
		for (int i = 0; i < count; i++) {
			start_thread(false);
		}
		fixed_threads = count;
		print_line(vformat("BCSHADERS own threads: %d, other cores: %d", count, other_cores));
	}
	work->serial = next++;
	open_work.insert(work->serial, work);
	if (p_foreground) {
		rows[p_queue].add(&work->in_queue);
	} else {
		rows[p_queue].add_last(&work->in_queue);
	}
	in_queue++;
	if (p_queue == URGENT && work->kind == FROM_GAME) {
		open_urgent++;
	}
	if (p_queue == LATER) {
		pending_later++;
	} else if (work->kind == FROM_GAME) {
		open_game++;
	} else if (work->kind == FROM_LIBRARY) {
		open_list++;
	}
	if (!batch && in_queue > fixed_threads) {
		batch = true;
		BcCores::shader_cores_open(true);
	}
	there_is_work.notify_one();
	if (helper_may()) {
		there_is_helper_work.notify_one();
	}
	return work->serial;
}

void BcShaderCrew::wait(uint64_t p_serial) {
	_wait(p_serial, true);
}

void BcShaderCrew::forget(uint64_t p_serial) {
	_wait(p_serial, false);
}

void BcShaderCrew::_wait(uint64_t p_serial, bool p_perform) {
	MutexLock lock(mutex);
	Work **found = open_work.getptr(p_serial);
	if (!found) {
		return; // Done already.
	}
	Work *work = *found;
	if (work->in_queue.in_list()) {
		// Nobody started yet: doing it here is faster than waiting for a free thread.
		rows[work->queue].remove(&work->in_queue);
		in_queue--;
		if (p_perform) {
			build(work, lock);
		} else {
			memdelete(work->job);
		}
		ready(work);
		return;
	}
	if (work->thread >= 0) {
		with_priority(crew[work->thread], true);
	}
	while (open_work.has(p_serial)) {
		something_is_ready.wait(lock);
	}
}

void BcShaderCrew::forget_list() {
	LocalVector<Job *> gone;
	{
		MutexLock lock(mutex);
		for (SelfList<Work>::List &queue : rows) {
			SelfList<Work> *upcoming = nullptr;
			for (SelfList<Work> *e = queue.first(); e; e = upcoming) {
				upcoming = e->next();
				Work *work = e->self();
				if (work->kind == FROM_GAME) {
					continue;
				}
				queue.remove(e);
				in_queue--;
				gone.push_back(work->job);
				ready(work);
			}
		}
	}
	for (Job *job : gone) {
		memdelete(job);
	}
	MutexLock lock(mutex);
	while (open_work.size() > open_game) {
		something_is_ready.wait(lock);
	}
}

void BcShaderCrew::stop() {
	{
		MutexLock lock(mutex);
		stopping = true;
		there_is_work.notify_all();
		there_is_helper_work.notify_all();
	}
	for (ThreadInfo *thread : crew) {
		thread->thread.wait_to_finish();
#ifdef WINDOWS_ENABLED
		if (thread->handle) {
			CloseHandle(thread->handle);
		}
#endif
		memdelete(thread);
	}
	crew.clear();
	fixed_threads = 0;
}

void BcShaderCrew::set_loading(bool p_loading) {
	static BcSwitch setting("shader_loading", true);
	const bool now = p_loading && enabled() && setting.enabled();
	if (loading.load(std::memory_order_relaxed) == now) {
		return;
	}
	loading.store(now, std::memory_order_relaxed);
	{
		MutexLock lock(mutex);
		loading_screen = now;
		only_list_us = 0;
		helper_add();
	}
	BcShaderLibrary::loading(now);
}

uint32_t BcShaderCrew::get_pending() {
	const uint32_t comes = BcShaderLibrary::still_to_come();
	MutexLock lock(mutex);
	return open_game + (list_still_s() > 0.0 ? open_list + comes : 0);
}

uint32_t BcShaderCrew::get_pending_urgent() {
	MutexLock lock(mutex);
	return open_urgent;
}

uint32_t BcShaderCrew::get_built() {
	MutexLock lock(mutex);
	return built;
}

double BcShaderCrew::get_seconds_left() {
	const uint32_t comes = BcShaderLibrary::still_to_come();
	MutexLock lock(mutex);
	const uint32_t threads = helper_may() ? crew.size() : fixed_threads;
	const double per_piece = threads ? (average_us / 1000000.0) / threads : 0.0;
	return open_game * per_piece + MIN((open_list + comes) * per_piece, list_still_s());
}

bool BcShaderCrew::fast_uber() {
	static const bool state = BcSwitch("fast_uber", false).enabled();
	return state;
}
