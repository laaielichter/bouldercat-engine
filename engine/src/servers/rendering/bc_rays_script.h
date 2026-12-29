/**************************************************************************/
/*  bc_rays_script.h                                                      */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/object/class_db.h"
#include "core/object/object.h"

// For scripts: Engine.get_singleton("BouldercatRays"). Ray tracing with the hardware of the graphics card. Doesn't exist
// in a regular Godot, so ask Engine.has_singleton("BouldercatRays") first.
class BouldercatRays : public Object {
	GDCLASS(BouldercatRays, Object);

protected:
	static void _bind_methods();

public:
	// Shared with the renderer, see bc_rays.h.
	struct State {
		bool ready = false; // The card can do it and the project asked for it at the start.
		bool on = true;
		uint32_t things = 0; // Surfaces that rays can hit, last frame.
		uint32_t left_out = 0;
		String message = "Ray tracing needs the Forward+ renderer with Vulkan."; // Until the renderer has looked.
	};
	static State state;

	bool is_available() const;
	void set_enabled(bool p_enabled);
	bool is_enabled() const;
	int get_surface_count() const;
	String get_message() const;
};
