/**************************************************************************/
/*  bc_upscaler_script.cpp                                                */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_upscaler_script.h"

#include "core/config/project_settings.h"
#include "drivers/vulkan/bc_framegen.h"
#ifdef VULKAN_ENABLED
#include "drivers/vulkan/bc_low_latency.h"
#endif
#include "drivers/vulkan/bc_streamline.h"
#include "drivers/vulkan/bc_upscaler.h"

// -1 is automatic: then nothing changes.
void BouldercatUpscaler::apply_settings() {
	const int mode = GLOBAL_GET("rendering/upscaling/mode");
	if (mode >= 0) {
		BcUpscaler::set_mode(mode);
	}
	const int frames = GLOBAL_GET("rendering/upscaling/extra_frames");
	if (frames >= 0) {
		BcStreamline::set_framegen(frames);
		BcFramegen::set_enabled(frames > 0);
	}
	BcStreamline::set_ray_reconstruction(GLOBAL_GET("rendering/upscaling/ray_reconstruction"));
	const int low_latency = GLOBAL_GET("rendering/upscaling/low_latency");
	if (low_latency >= 0) {
		set_low_latency(low_latency > 0);
		if (low_latency > 1) {
			BcStreamline::set_reflex(low_latency);
		}
	}
}

String BouldercatUpscaler::get_kind() const {
	switch (BcUpscaler::get_kind()) {
		case BcUpscaler::KIND_DLSS:
			return "dlss";
		case BcUpscaler::KIND_FSR:
			return "fsr";
		case BcUpscaler::KIND_XESS:
			return "xess";
		default:
			return "";
	}
}

String BouldercatUpscaler::get_version() const {
	return String::utf8(BcUpscaler::get_version());
}

void BouldercatUpscaler::set_mode(int p_mode) {
	BcUpscaler::set_mode(p_mode);
}

int BouldercatUpscaler::get_mode() const {
	return BcUpscaler::get_mode_choice();
}

void BouldercatUpscaler::set_scale(float p_scale) {
	BcUpscaler::set_scale(p_scale);
}

float BouldercatUpscaler::get_scale() const {
	return BcUpscaler::get_scale();
}

String BouldercatUpscaler::get_message() const {
	const String own = String::utf8(BcUpscaler::get_message());
	return own.is_empty() ? String::utf8(BcStreamline::get_message()) : own;
}

bool BouldercatUpscaler::can_generate_frames() const {
	return BcFramegen::available();
}

void BouldercatUpscaler::set_generate_frames(bool p_enabled) {
	BcFramegen::set_enabled(p_enabled);
}

bool BouldercatUpscaler::is_generating_frames() const {
	return BcFramegen::is_running();
}

void BouldercatUpscaler::set_frames_paused(bool p_paused) {
	BcFramegen::set_paused(p_paused);
}

double BouldercatUpscaler::get_presented_fps() const {
	return BcFramegen::get_presented_fps();
}

String BouldercatUpscaler::get_frames_message() const {
	return String::utf8(BcFramegen::get_message());
}

String BouldercatUpscaler::get_low_latency_kind() const {
	if (BcStreamline::can_reflex()) {
		return "reflex";
	}
#ifdef VULKAN_ENABLED
	if (BcLowLatency::available()) {
		return "anti_lag";
	}
#endif
	return "";
}

void BouldercatUpscaler::set_low_latency(bool p_enabled) {
	BcStreamline::set_reflex(p_enabled ? 1 : 0);
#ifdef VULKAN_ENABLED
	BcLowLatency::set_enabled(p_enabled);
#endif
}

bool BouldercatUpscaler::is_low_latency() const {
#ifdef VULKAN_ENABLED
	if (BcLowLatency::is_running()) {
		return true;
	}
#endif
	return BcStreamline::get_reflex() > 0;
}

void BouldercatUpscaler::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_low_latency_kind"), &BouldercatUpscaler::get_low_latency_kind);
	ClassDB::bind_method(D_METHOD("set_low_latency", "enabled"), &BouldercatUpscaler::set_low_latency);
	ClassDB::bind_method(D_METHOD("is_low_latency"), &BouldercatUpscaler::is_low_latency);
	ClassDB::bind_method(D_METHOD("get_kind"), &BouldercatUpscaler::get_kind);
	ClassDB::bind_method(D_METHOD("get_version"), &BouldercatUpscaler::get_version);
	ClassDB::bind_method(D_METHOD("set_mode", "mode"), &BouldercatUpscaler::set_mode);
	ClassDB::bind_method(D_METHOD("get_mode"), &BouldercatUpscaler::get_mode);
	ClassDB::bind_method(D_METHOD("set_scale", "scale"), &BouldercatUpscaler::set_scale);
	ClassDB::bind_method(D_METHOD("get_scale"), &BouldercatUpscaler::get_scale);
	ClassDB::bind_method(D_METHOD("get_message"), &BouldercatUpscaler::get_message);
	ClassDB::bind_method(D_METHOD("can_generate_frames"), &BouldercatUpscaler::can_generate_frames);
	ClassDB::bind_method(D_METHOD("set_generate_frames", "enabled"), &BouldercatUpscaler::set_generate_frames);
	ClassDB::bind_method(D_METHOD("is_generating_frames"), &BouldercatUpscaler::is_generating_frames);
	ClassDB::bind_method(D_METHOD("set_frames_paused", "paused"), &BouldercatUpscaler::set_frames_paused);
	ClassDB::bind_method(D_METHOD("get_presented_fps"), &BouldercatUpscaler::get_presented_fps);
	ClassDB::bind_method(D_METHOD("get_frames_message"), &BouldercatUpscaler::get_frames_message);
}
