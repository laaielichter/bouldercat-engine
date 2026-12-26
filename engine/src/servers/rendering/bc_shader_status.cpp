/**************************************************************************/
/*  bc_shader_status.cpp                                                  */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_shader_status.h"

#include "servers/rendering/bc_shader_crew.h"

void BouldercatShaders::set_loading(bool p_loading) {
	BcShaderCrew::set_loading(p_loading);
}

bool BouldercatShaders::is_cold() const {
	return BcShaderCrew::is_cold();
}

int BouldercatShaders::get_pending() const {
	return BcShaderCrew::get_pending();
}

int BouldercatShaders::get_pending_urgent() const {
	return BcShaderCrew::get_pending_urgent();
}

int BouldercatShaders::get_built() const {
	return BcShaderCrew::get_built();
}

double BouldercatShaders::get_seconds_left() const {
	return BcShaderCrew::get_seconds_left();
}

void BouldercatShaders::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_loading", "loading"), &BouldercatShaders::set_loading);
	ClassDB::bind_method(D_METHOD("is_cold"), &BouldercatShaders::is_cold);
	ClassDB::bind_method(D_METHOD("get_pending"), &BouldercatShaders::get_pending);
	ClassDB::bind_method(D_METHOD("get_pending_urgent"), &BouldercatShaders::get_pending_urgent);
	ClassDB::bind_method(D_METHOD("get_built"), &BouldercatShaders::get_built);
	ClassDB::bind_method(D_METHOD("get_seconds_left"), &BouldercatShaders::get_seconds_left);
}
