/**************************************************************************/
/*  bc_switch.h                                                           */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/string/ustring.h"

// On/off switch for one of the things this engine adds to Godot, so that each can be compared or turned off by itself.
// The complete list, with descriptions, is in engine/features.json.
//
// The first of these that says something counts:
// 1. environment variable BOULDERCAT_<NAME>, "1" or "0";
// 2. a line "name=on" or "name=off" in bouldercat.cfg, next to the executable;
// 3. p_default_value.
//
// With BOULDERCAT_LIVE=1, refresh() looks at the environment variable again each frame. A program that measures can then
// alternate within one run, by calling OS.set_environment().
class BcSwitch {
	const char *name = nullptr;
	bool default_value = true;
	bool loaded_once = false;
	bool state = false;

	void _read();

public:
	bool enabled() {
		if (!loaded_once) {
			_read();
		}
		return state;
	}
	void refresh();

	BcSwitch(const char *p_name, bool p_default_value) :
			name(p_name), default_value(p_default_value) {}
};
