/**************************************************************************/
/*  bc_rays_script.cpp                                                    */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_rays_script.h"

BouldercatRays::State BouldercatRays::state;

bool BouldercatRays::is_available() const {
	return state.ready;
}

void BouldercatRays::set_enabled(bool p_enabled) {
	state.on = p_enabled;
}

bool BouldercatRays::is_enabled() const {
	return state.ready && state.on;
}

int BouldercatRays::get_surface_count() const {
	return state.things;
}

String BouldercatRays::get_message() const {
	return state.message;
}

void BouldercatRays::_bind_methods() {
	ClassDB::bind_method(D_METHOD("is_available"), &BouldercatRays::is_available);
	ClassDB::bind_method(D_METHOD("set_enabled", "enabled"), &BouldercatRays::set_enabled);
	ClassDB::bind_method(D_METHOD("is_enabled"), &BouldercatRays::is_enabled);
	ClassDB::bind_method(D_METHOD("get_surface_count"), &BouldercatRays::get_surface_count);
	ClassDB::bind_method(D_METHOD("get_message"), &BouldercatRays::get_message);
}
