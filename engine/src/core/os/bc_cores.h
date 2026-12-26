/**************************************************************************/
/*  bc_cores.h                                                            */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include <cstdint>

// Puts the busy threads on the cores with the large L3 cache (AMD X3D processors with two core groups). On any other
// processor, and outside Windows, nothing happens.
//
// Switch "cores" (default on): the whole program on the cores with the large cache, at high priority.
//
// Switch "background_cores" (default off, measure first): the main thread, the render thread, the recording threads and
// all work a frame needs stay on the large cache. Background work (low priority tasks: loading, streaming, building
// shaders) goes to the other cores, with as many extra worker threads.
//
// Switch "shader_cores" (default on): only while a batch of shaders has to be built (first start after a new version or
// driver), the threads of BcShaderCrew may use the other cores, which would be idle otherwise. Everything else keeps the
// cores with the large cache, and once the queue is empty everything is as it was.
namespace BcCores {

enum Role {
	ROLE_MAIN,
	ROLE_RENDER,
	ROLE_RECORDING,
	ROLE_WORK,
};

#ifdef WINDOWS_ENABLED
void begin();
void role(Role p_role);
// Moves this worker thread to the background cores or back. Does nothing if it is there already.
void to_background_cores(bool p_background);
// Number of logical processors on the large cache; 0 if nothing was configured.
int count();
// Extra worker threads for background work.
int count_background_cores();
// For BcShaderCrew. Returns the number of cores that can be added; 0 if this processor isn't suited for it.
int shader_cores_begin();
// Puts this thread on those cores, for as long as they are open.
void shader_cores_thread();
void shader_cores_open(bool p_open);
#else
inline void begin() {}
inline void role(Role p_role) {}
inline void to_background_cores(bool p_background) {}
inline int count() { return 0; }
inline int count_background_cores() { return 0; }
inline int shader_cores_begin() { return 0; }
inline void shader_cores_thread() {}
inline void shader_cores_open(bool p_open) {}
#endif

} // namespace BcCores
