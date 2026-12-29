/**************************************************************************/
/*  bc_dlss.h                                                             */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/object/class_db.h"
#include "core/object/object.h"

// For scripts: Engine.get_singleton("BouldercatDLSS"). Doesn't exist in a regular Godot, so ask
// Engine.has_singleton("BouldercatDLSS") first.
class BouldercatDLSS : public Object {
	GDCLASS(BouldercatDLSS, Object);

	static BouldercatDLSS *singleton;

protected:
	static void _bind_methods();

public:
	static BouldercatDLSS *get_singleton() { return singleton; }

	bool can_dlss() const;
	bool can_framegen() const;
	bool can_reconstruct_rays() const;
	void set_ray_reconstruction(bool p_enabled);
	String get_rays_reason() const;
	bool can_reflex() const;
	int framegen_max() const;

	void set_mode(int p_mode);
	int get_mode_choice() const;
	int get_mode() const;
	void set_scale(float p_scale);
	float get_scale() const;
	void set_model(int p_model);
	int get_model() const;
	void set_framegen(int p_count);
	int get_framegen_choice() const;
	int get_framegen() const;
	void set_framegen_paused(bool p_pause);
	void set_reflex(int p_state);
	int get_reflex() const;
	void set_target_fps(int p_fps);
	int get_target_fps() const;
	double get_real_fps() const;
	double get_presented_fps() const;
	String get_message() const;
	String get_framegen_reason() const;

	BouldercatDLSS();
	~BouldercatDLSS();
};
