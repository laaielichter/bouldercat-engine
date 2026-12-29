/**************************************************************************/
/*  bc_dlss.cpp                                                           */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_dlss.h"

#include "core/os/os.h"
#include "drivers/vulkan/bc_streamline.h"
#include "servers/display/display_server.h"

BouldercatDLSS *BouldercatDLSS::singleton = nullptr;

bool BouldercatDLSS::can_dlss() const {
	return BcStreamline::can_dlss();
}

bool BouldercatDLSS::can_framegen() const {
	return BcStreamline::can_framegen();
}

bool BouldercatDLSS::can_reconstruct_rays() const {
	return BcStreamline::can_reconstruct_rays();
}

void BouldercatDLSS::set_ray_reconstruction(bool p_enabled) {
	BcStreamline::set_ray_reconstruction(p_enabled);
}

String BouldercatDLSS::get_rays_reason() const {
	return String::utf8(BcStreamline::get_rays_reason());
}

bool BouldercatDLSS::can_reflex() const {
	return BcStreamline::can_reflex();
}

int BouldercatDLSS::framegen_max() const {
	return BcStreamline::framegen_max();
}

void BouldercatDLSS::set_mode(int p_mode) {
	BcStreamline::set_mode(p_mode);
}

int BouldercatDLSS::get_mode_choice() const {
	return BcStreamline::get_mode_choice();
}

int BouldercatDLSS::get_mode() const {
	return BcStreamline::get_mode();
}

void BouldercatDLSS::set_scale(float p_scale) {
	BcStreamline::set_scale(p_scale);
}

float BouldercatDLSS::get_scale() const {
	return BcStreamline::get_scale();
}

void BouldercatDLSS::set_model(int p_model) {
	BcStreamline::set_model(p_model);
}

int BouldercatDLSS::get_model() const {
	return BcStreamline::get_model();
}

void BouldercatDLSS::set_framegen(int p_count) {
	BcStreamline::set_framegen(p_count);
}

int BouldercatDLSS::get_framegen_choice() const {
	return BcStreamline::get_framegen_choice();
}

int BouldercatDLSS::get_framegen() const {
	return BcStreamline::get_framegen();
}

void BouldercatDLSS::set_framegen_paused(bool p_pause) {
	BcStreamline::set_framegen_paused(p_pause);
}

void BouldercatDLSS::set_reflex(int p_state) {
	BcStreamline::set_reflex(p_state);
}

int BouldercatDLSS::get_reflex() const {
	return BcStreamline::get_reflex();
}

void BouldercatDLSS::set_target_fps(int p_fps) {
	BcStreamline::set_target_fps(p_fps);
}

int BouldercatDLSS::get_target_fps() const {
	return BcStreamline::get_target_fps();
}

double BouldercatDLSS::get_real_fps() const {
	return BcStreamline::get_real_fps();
}

double BouldercatDLSS::get_presented_fps() const {
	return BcStreamline::get_presented_fps();
}

String BouldercatDLSS::get_message() const {
	return String::utf8(BcStreamline::get_message());
}

String BouldercatDLSS::get_framegen_reason() const {
	return String::utf8(BcStreamline::get_framegen_reason());
}

void BouldercatDLSS::_bind_methods() {
	ClassDB::bind_method(D_METHOD("can_dlss"), &BouldercatDLSS::can_dlss);
	ClassDB::bind_method(D_METHOD("can_framegen"), &BouldercatDLSS::can_framegen);
	ClassDB::bind_method(D_METHOD("can_reconstruct_rays"), &BouldercatDLSS::can_reconstruct_rays);
	ClassDB::bind_method(D_METHOD("set_ray_reconstruction", "enabled"), &BouldercatDLSS::set_ray_reconstruction);
	ClassDB::bind_method(D_METHOD("get_rays_reason"), &BouldercatDLSS::get_rays_reason);
	ClassDB::bind_method(D_METHOD("can_reflex"), &BouldercatDLSS::can_reflex);
	ClassDB::bind_method(D_METHOD("framegen_max"), &BouldercatDLSS::framegen_max);
	ClassDB::bind_method(D_METHOD("set_mode", "mode"), &BouldercatDLSS::set_mode);
	ClassDB::bind_method(D_METHOD("get_mode_choice"), &BouldercatDLSS::get_mode_choice);
	ClassDB::bind_method(D_METHOD("get_mode"), &BouldercatDLSS::get_mode);
	ClassDB::bind_method(D_METHOD("set_scale", "scale"), &BouldercatDLSS::set_scale);
	ClassDB::bind_method(D_METHOD("get_scale"), &BouldercatDLSS::get_scale);
	ClassDB::bind_method(D_METHOD("set_model", "model"), &BouldercatDLSS::set_model);
	ClassDB::bind_method(D_METHOD("get_model"), &BouldercatDLSS::get_model);
	ClassDB::bind_method(D_METHOD("set_framegen", "count"), &BouldercatDLSS::set_framegen);
	ClassDB::bind_method(D_METHOD("get_framegen_choice"), &BouldercatDLSS::get_framegen_choice);
	ClassDB::bind_method(D_METHOD("get_framegen"), &BouldercatDLSS::get_framegen);
	ClassDB::bind_method(D_METHOD("set_framegen_paused", "paused"), &BouldercatDLSS::set_framegen_paused);
	ClassDB::bind_method(D_METHOD("set_reflex", "mode"), &BouldercatDLSS::set_reflex);
	ClassDB::bind_method(D_METHOD("get_reflex"), &BouldercatDLSS::get_reflex);
	ClassDB::bind_method(D_METHOD("set_target_fps", "fps"), &BouldercatDLSS::set_target_fps);
	ClassDB::bind_method(D_METHOD("get_target_fps"), &BouldercatDLSS::get_target_fps);
	ClassDB::bind_method(D_METHOD("get_real_fps"), &BouldercatDLSS::get_real_fps);
	ClassDB::bind_method(D_METHOD("get_presented_fps"), &BouldercatDLSS::get_presented_fps);
	ClassDB::bind_method(D_METHOD("get_message"), &BouldercatDLSS::get_message);
	ClassDB::bind_method(D_METHOD("get_framegen_reason"), &BouldercatDLSS::get_framegen_reason);
}

BouldercatDLSS::BouldercatDLSS() {
	singleton = this;

	// The limit at which variable refresh still works: 224 for a 240 Hz screen, 138 for 144 Hz.
	int target = OS::get_singleton()->get_environment("BOULDERCAT_TARGET_FPS").to_int();
	if (target <= 0 && DisplayServer::get_singleton()) {
		const double hz = DisplayServer::get_singleton()->screen_get_refresh_rate(DisplayServerEnums::SCREEN_OF_MAIN_WINDOW);
		target = hz >= 40.0 ? (int)Math::round(hz - hz * hz / 3600.0) : 0;
	}
	BcStreamline::set_target_fps(target);
}

BouldercatDLSS::~BouldercatDLSS() {
	singleton = nullptr;
}
