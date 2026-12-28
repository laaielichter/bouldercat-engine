/**************************************************************************/
/*  main_thread_wait.h                                                    */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/typedefs.h"

class Callable;
class CommandQueueMT;
template <typename T>
class Vector;

// Waiting on the main thread without hanging the game.
//
// RenderingServer (without its own thread) and the physics servers leave the commands of other threads in a queue that only the main
// thread empties. A task that reads something back, such as surface_get_arrays(), waits for that. If the main thread was waiting for that
// same task, or for one that is behind it, both waited forever: no CPU use and no message.
//
// The waits that scripts can start on the main thread go through here. It empties those queues while it waits. That is what every call
// from the main thread to such a server already does, so it is no new moment for those commands to run.
//
// ResourceLoader has the same problem: a load on another thread lets the main thread connect the signals between the resources, and waits
// for that. That goes through call_on_main_thread().
//
// Not for waits inside the engine: a server may be halfway through something there.
class MainThreadWait {
	static void _wait(bool (*p_is_ready)(void *), void *p_userdata);
	static void _process_calls();
	static bool _process_pending();

public:
	// Queues that the main thread empties. Only call these on the main thread.
	static void add_queue(CommandQueueMT *p_queue);
	static void remove_queue(CommandQueueMT *p_queue);

	// Should the calling thread wait with wait_until()? If not, a normal wait is right.
	static bool is_needed();

	// Something changed that the main thread may be waiting for. For any thread, after the change is visible to others.
	static void notify();

	// For a loop that waits for another thread by itself: does what is waiting for the main thread now. Does nothing on other threads.
	// The functions that scripts use in such a loop call this too: is_task_completed(), is_alive(), try_wait(), try_lock(), delay_usec() and
	// load_threaded_get_status(), when what they ask about isn't ready.
	static void process_pending();

	// Lets the main thread do these calls, in its message queue or earlier if it waits here, and waits until that is done. Not for the main thread.
	static void call_on_main_thread(const Vector<Callable> &p_calls);

	// Waits until p_is_ready() returns true. Only if is_needed(). Whatever makes it true has to be followed by notify().
	template <typename F>
	static void wait_until(F p_is_ready) {
		_wait([](void *p_userdata) -> bool { return (*static_cast<F *>(p_userdata))(); }, &p_is_ready);
	}
};
