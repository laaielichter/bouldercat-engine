/**************************************************************************/
/*  bc_upscaler_script.h                                                  */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/object/class_db.h"
#include "core/object/object.h"

// For scripts: Engine.get_singleton("BouldercatUpscaler"). One place for DLSS, FSR and XeSS together. Doesn't exist in a
// regular Godot, so ask Engine.has_singleton("BouldercatUpscaler") first.
class BouldercatUpscaler : public Object {
	GDCLASS(BouldercatUpscaler, Object);

protected:
	static void _bind_methods();

public:
	String get_kind() const; // "dlss", "fsr", "xess" or "" if none of them runs.
	String get_version() const;
	void set_mode(int p_mode);
	int get_mode() const;
	void set_scale(float p_scale);
	float get_scale() const;
	String get_message() const;
};
