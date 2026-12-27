/**************************************************************************/
/*  bc_quit_wait.h                                                        */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/typedefs.h"

// Quitting safely while scripts are still running on other threads.
//
// When a game is closed while a script on a worker thread or a Thread is still building something, Godot deletes the scene
// that script is working on. The thread goes on with nodes that no longer exist, and the game ends with a crash.
//
// Here the main thread waits: after every node had its _exit_tree(), and before anything is deleted. If that takes longer
// than MOST_MS, the program stops at once without cleaning up, with the right exit code. The system takes back all memory
// anyway.
//
// Switch "quit_wait" (default on).
class BcQuitWait {
public:
	static constexpr uint32_t MOST_MS = 3000;

	static bool enabled();
	static void add(); // A script is going to run on another thread, or is in the queue for it.
	static void done();
	static uint32_t busy();
	[[noreturn]] static void stop_now(int p_code);
};
