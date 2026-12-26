/**************************************************************************/
/*  bc_shader_status.h                                                    */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/object/class_db.h"
#include "core/object/object.h"

// For scripts: Engine.get_singleton("BouldercatShaders"). Doesn't exist in a regular Godot, so ask
// Engine.has_singleton("BouldercatShaders") first. What it does is described in bc_shader_crew.h.
class BouldercatShaders : public Object {
	GDCLASS(BouldercatShaders, Object);

protected:
	static void _bind_methods();

public:
	void set_loading(bool p_loading);
	bool is_cold() const;
	int get_pending() const;
	int get_pending_urgent() const;
	int get_built() const;
	double get_seconds_left() const;
};
