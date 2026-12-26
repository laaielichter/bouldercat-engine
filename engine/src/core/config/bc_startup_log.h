/**************************************************************************/
/*  bc_startup_log.h                                                      */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

// Measures startup up to the first frame. Does nothing unless the environment variable BOULDERCAT_STARTUP_LOG=1 is set.
class BcStartup {
public:
	// Remembers the current time in ms since the process started. May be called from any thread, also very early. p_name
	// must be a static string. p_number is printed after it when it isn't zero.
	static void mark(const char *p_name, double p_number = 0.0);
	// The first frame is on screen: write everything to the log.
	static void ready();
};
