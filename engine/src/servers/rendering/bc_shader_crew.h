/**************************************************************************/
/*  bc_shader_crew.h                                                      */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include <atomic>
#include <cstdint>

// Own threads for building shaders (pipelines).
//
// Godot puts that work between all other work in the WorkerThreadPool, with priority. At a first start, a new driver or
// a new executable there are thousands of them of tenths of a second each. Everything a frame needs (physics,
// visibility), and also a shader that the frame is waiting for, then joins the back of the queue: a very low frame rate
// for tens of seconds.
//
// Here that work is on its own threads with less priority than the game. If the frame needs a shader nobody has started
// on yet, the waiting thread builds it itself; if someone is busy with it already, that thread gets normal priority.
//
// If a whole batch arrives at once, those threads move to the cores the game doesn't use, on a processor with two core
// groups (BcCores, switch "shader_cores").
//
// Behind the loading screen of a first start (set_loading, and the shaders turn out to build slowly) it's different:
// - nothing waits for a shader. What has none yet isn't drawn in that frame. That way they're all requested at once
// instead of one by one, and loading continues;
// - helper threads are added on the cores of the game, with the lowest priority.
// The loading screen should stay until get_pending() is zero. If the shaders simply come from the storage of the driver,
// nothing changes. Switch "shader_loading".
//
// Switch "shader_crew".
class BcShaderCrew {
	static void _wait(uint64_t p_serial, bool p_perform);
	static inline std::atomic<bool> loading = false;
	static inline std::atomic<bool> cold = false;
	static inline bool may_miss = false; // Only for the render thread.

public:
	// Whose job it is. The library (BcShaderLibrary) builds ahead what the game may need.
	enum Kind {
		FROM_GAME,
		FROM_LIBRARY,
		NO_SHADER, // Doesn't count for anything.
	};

	// In order. LATER only runs when there is nothing else to do, with a few threads.
	enum Queue {
		URGENT,
		PLAIN,
		LIST,
		LATER,
		QUEUE_MAX,
	};

	class Job {
	public:
		virtual void perform() = 0;
		virtual Kind kind() const { return FROM_GAME; }
		virtual ~Job() {}
	};

	static bool enabled();
	// Takes over the job and cleans it up when it's done. Returns a serial, never 0.
	static uint64_t set(Job *p_job, Queue p_queue, bool p_foreground = false);
	// Returns when the job is done.
	static void wait(uint64_t p_serial);
	// Not needed anymore: skips the job if nobody started on it yet, and otherwise waits until it's done.
	static void forget(uint64_t p_serial);
	// Throws away what is still in the queue and isn't of the game. Returns when nobody is working on those anymore.
	static void forget_list();
	// On exit, when no more jobs can come.
	static void stop();

	// The loading screen covers the image, or not anymore.
	static void set_loading(bool p_loading);
	// The shaders don't come from the storage of the driver but are really being built.
	static void set_cold(bool p_cold) { cold.store(p_cold, std::memory_order_relaxed); }
	static bool is_cold() { return cold.load(std::memory_order_relaxed); }
	static uint32_t get_pending(); // Including the library, as long as the loading screen waits for that.
	static uint32_t get_pending_urgent(); // Without these the frame has to wait.
	static uint32_t get_built();
	static double get_seconds_left(); // Estimate for everything that is pending now.

	// Around drawing a viewport that is drawn again each frame. An image that is only made once has to be complete at once.
	static void set_may_miss(bool p_may) { may_miss = p_may; }
	// Only for measuring, switch "fast_uber": build the provisional shaders (used until the real one is ready) without
	// optimization. Ready sooner, but slower for the GPU as long as they are in use.
	static inline thread_local bool fast_building = false;
	static bool fast_uber();

	static bool never_wait() { return may_miss && loading.load(std::memory_order_relaxed) && is_cold(); }
};
