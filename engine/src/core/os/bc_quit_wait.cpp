/**************************************************************************/
/*  bc_quit_wait.cpp                                                      */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_quit_wait.h"

#include "core/config/bc_switch.h"
#include "core/templates/safe_refcount.h"

#include <cstdio>
#include <cstdlib>

#ifdef WINDOWS_ENABLED
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

static BcSwitch quit_wait_switch("quit_wait", true);
static SafeNumeric<uint32_t> running;

bool BcQuitWait::enabled() {
	return quit_wait_switch.enabled();
}

void BcQuitWait::add() {
	running.increment();
}

void BcQuitWait::done() {
	running.decrement();
}

uint32_t BcQuitWait::busy() {
	return running.get();
}

void BcQuitWait::stop_now(int p_code) {
	fflush(nullptr); // The log.
#ifdef WINDOWS_ENABLED
	// Not ExitProcess(): that first lets every dll clean up, while the other threads were stopped halfway through them.
	TerminateProcess(GetCurrentProcess(), UINT(p_code));
#endif
	_Exit(p_code);
}
