/**************************************************************************/
/*  bc_recording.h                                                        */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/os/mutex.h"
#include "core/os/semaphore.h"
#include "core/os/thread.h"
#include "core/templates/local_vector.h"
#include "core/templates/safe_refcount.h"

#include <atomic>

// A small crew of threads that records draw commands.
//
// Deliberately not the WorkerThreadPool: the game fills that one, and then drawing would wait for the game. Whoever
// needs a task and sees that nobody has picked it up yet does it itself. So nothing can get stuck.
class BcRecordingCrew {
public:
	struct Task {
		enum State : uint32_t {
			STATE_READY,
			STATE_WAIT,
			STATE_BUSY,
		};

		std::atomic<uint32_t> state = STATE_READY;

		virtual void perform() = 0;
		virtual ~Task() {}
	};

private:
	Mutex mutex;
	Semaphore semaphore;
	LocalVector<Task *> queue;
	uint32_t queue_begin = 0;
	LocalVector<Thread *> threads;
	SafeFlag stop;

	static void _thread(void *p_crew);
	static bool _grab(Task *p_task);

public:
	void begin(uint32_t p_count);
	void finish();
	bool spinning() const { return !threads.is_empty(); }

	void give(Task *p_task);
	// After this call the task is certainly done.
	static void wait(Task *p_task);

	~BcRecordingCrew() { finish(); }
};
