/**************************************************************************/
/*  bc_memory.h                                                           */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include <cstdint>
#include <cstdlib>

// Faster memory management: mimalloc (Microsoft, MIT) instead of the default allocator of the system.
//
// The choice is made at the very first allocation and never changes after that, because memory has to go back to whoever
// handed it out. Turn it off with BOULDERCAT_MEMORY=0 in the environment.

#ifdef BC_MIMALLOC_ENABLED

#include "thirdparty/mimalloc/include/mimalloc.h"

namespace BcMemory {
extern uint8_t choice; // 0 = not chosen yet, 1 = system, 2 = mimalloc.
void choose();

inline bool fast() {
	if (unlikely(choice == 0)) {
		choose();
	}
	return choice == 2;
}
inline void *request(size_t p_bytes) { return likely(fast()) ? mi_malloc(p_bytes) : malloc(p_bytes); }
inline void *request_clear(size_t p_bytes) { return likely(fast()) ? mi_calloc(1, p_bytes) : calloc(1, p_bytes); }
inline void *enlarged(void *p_place, size_t p_bytes) { return likely(fast()) ? mi_realloc(p_place, p_bytes) : realloc(p_place, p_bytes); }
inline void give_back(void *p_place) { likely(fast()) ? mi_free(p_place) : free(p_place); }
} // namespace BcMemory

#else

namespace BcMemory {
inline void *request(size_t p_bytes) { return malloc(p_bytes); }
inline void *request_clear(size_t p_bytes) { return calloc(1, p_bytes); }
inline void *enlarged(void *p_place, size_t p_bytes) { return realloc(p_place, p_bytes); }
inline void give_back(void *p_place) { free(p_place); }
} // namespace BcMemory

#endif
