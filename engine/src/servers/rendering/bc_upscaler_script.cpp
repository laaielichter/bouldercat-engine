/**************************************************************************/
/*  bc_upscaler_script.cpp                                                */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_upscaler_script.h"

#include "drivers/vulkan/bc_upscaler.h"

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

void BouldercatUpscaler::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_kind"), &BouldercatUpscaler::get_kind);
	ClassDB::bind_method(D_METHOD("get_version"), &BouldercatUpscaler::get_version);
	ClassDB::bind_method(D_METHOD("set_mode", "mode"), &BouldercatUpscaler::set_mode);
	ClassDB::bind_method(D_METHOD("get_mode"), &BouldercatUpscaler::get_mode);
	ClassDB::bind_method(D_METHOD("set_scale", "scale"), &BouldercatUpscaler::set_scale);
	ClassDB::bind_method(D_METHOD("get_scale"), &BouldercatUpscaler::get_scale);
	ClassDB::bind_method(D_METHOD("get_message"), &BouldercatUpscaler::get_message);
}
