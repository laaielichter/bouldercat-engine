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
	void apply_settings(); // rendering/upscaling/... of the project, at the start.

	String get_kind() const; // "dlss", "fsr", "xess" or "" if none of them runs.
	String get_version() const;
	void set_mode(int p_mode);
	int get_mode() const;
	void set_scale(float p_scale);
	float get_scale() const;
	String get_message() const;

	// A made-up frame between every two real ones, for cards that use FSR. DLSS has its own: BouldercatDLSS.
	bool can_generate_frames() const;
	void set_generate_frames(bool p_enabled);
	bool is_generating_frames() const;
	void set_frames_paused(bool p_paused);
	double get_presented_fps() const;
	String get_frames_message() const;

	// Shorter time between the mouse and the picture: Reflex on NVIDIA, Anti-Lag 2 on AMD.
	String get_low_latency_kind() const; // "reflex", "anti_lag", or "" if this card has none.
	void set_low_latency(bool p_enabled);
	bool is_low_latency() const;
};
