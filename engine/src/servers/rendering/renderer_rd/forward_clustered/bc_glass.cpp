/**************************************************************************/
/*  bc_glass.cpp                                                          */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_glass.h"

#include "core/config/bc_switch.h"
#include "core/math/color.h"
#include "core/math/vector4.h"
#include "servers/rendering/renderer_rd/storage_rd/light_storage.h"
#include "servers/rendering/rendering_device.h"

static BcSwitch switch_skip("glass_skip", true);
static BcSwitch switch_coarse("glass_coarse", true);

bool BcGlass::skip() {
	return switch_skip.enabled();
}

bool BcGlass::coarse() {
	static const bool supported = RD::get_singleton()->has_feature(RD::SUPPORTS_COARSE_SHADING);
	return supported && switch_coarse.enabled();
}

void BcGlass::refresh() {
	switch_skip.refresh();
	switch_coarse.refresh();
}

// True when every ALPHA in the code is one of the two forms the standard material uses, and the first one is there.
static bool _opacity_only_from_color(const String &p_code) {
	bool out_color = false;
	int place = 0;
	while ((place = p_code.find("ALPHA", place)) >= 0) {
		const String rest = p_code.substr(place + 5, 32);
		if (rest.begins_with(" *= albedo.a * albedo_tex.a;")) {
			out_color = true;
		} else if (!rest.begins_with(" *= clamp(")) {
			return false; // Also ALPHA_SCISSOR_THRESHOLD and the like.
		}
		place += 5;
	}
	return out_color;
}

void BcGlass::Lamps::new_frame() {
	collected = false;
}

bool BcGlass::Lamps::shines_on(const AABB &p_surface, const PagedArray<RID> *p_lamps, const Vector3 &p_camera) {
	if (!collected) {
		collected = true;
		lamps.clear();
		RendererRD::LightStorage *storage = RendererRD::LightStorage::get_singleton();
		for (uint64_t i = 0; p_lamps != nullptr && i < p_lamps->size(); i++) {
			const RID lamp = (*p_lamps)[i];
			const RID basis = storage->light_instance_get_base_light(lamp);
			const float range = storage->light_get_param(basis, RSE::LIGHT_PARAM_RANGE);
			const Vector3 place = storage->light_instance_get_base_transform(lamp).origin;
			const float far_plane = range + COARSE_DISTANCE + 2.0f * LARGEST_PANE;
			if (place.distance_squared_to(p_camera) < far_plane * far_plane && storage->light_get_param(basis, RSE::LIGHT_PARAM_ENERGY) != 0.0f && storage->light_get_param(basis, RSE::LIGHT_PARAM_SPECULAR) != 0.0f) {
				lamps.push_back({ place, range });
			}
		}
	}
	for (const Lamp &lamp : lamps) {
		const Vector3 closest = lamp.place.clamp(p_surface.position, p_surface.position + p_surface.size);
		if (closest.distance_squared_to(lamp.place) < lamp.range * lamp.range) {
			return true;
		}
	}
	return false;
}

// True when the code sees nothing that can differ much between two neighboring pixels: no textures, coordinates or patterns.
static bool _is_smooth(const String &p_code) {
	static const char *const CHANGES_QUICKLY[] = {
		"discard", "COLOR", "FRAGCOORD", "TIME", "UV", "UV2", "SCREEN_UV", "POINT_COORD", "DEPTH", "VERTEX", "VERTEX_ID", "INSTANCE_ID", "INSTANCE_CUSTOM",
		"varying", "step", "fract", "floor", "ceil", "round", "trunc", "mod", "sign", "sin", "cos", "tan", "dFdx", "dFdy", "fwidth",
		"NORMAL_MAP", "ALPHA_SCISSOR_THRESHOLD", "ALPHA_HASH_SCALE", "EMISSION", "unshaded", "blend_add", "blend_sub", "blend_mul", "depth_test_disabled", "stencil_mode"
	};
	// The vertex part may move the surface as it likes. Global and instance uniforms are the same for all pixels of a draw call.
	const int vertex_begin = p_code.find("void vertex(");
	const int length = p_code.length();
	int i = 0;
	while (i < length) {
		if (i == vertex_begin) {
			int depth = 0;
			for (; i < length; i++) {
				if (p_code[i] == '{') {
					depth++;
				} else if (p_code[i] == '}' && --depth == 0) {
					break;
				}
			}
			continue;
		}
		if (!is_ascii_identifier_char(p_code[i])) {
			i++;
			continue;
		}
		const int begin = i;
		while (i < length && is_ascii_identifier_char(p_code[i])) {
			i++;
		}
		const String word = p_code.substr(begin, i - begin);
		if (word.begins_with("sampler") || word.begins_with("texture")) {
			return false;
		}
		for (const char *otherwise : CHANGES_QUICKLY) {
			if (word == otherwise) {
				return false;
			}
		}
	}
	return p_code.contains("ALPHA");
}

void BcGlass::Rule::read(const String &p_code) {
	*this = Rule();
	custom_glass = _is_smooth(p_code);
	if (!p_code.contains("uniform vec4 albedo") || !_opacity_only_from_color(p_code)) {
		return;
	}
	// The colors of a mesh or MultiMesh can be higher than one, and lettering from a distance field changes the alpha itself.
	if (p_code.contains("albedo_tex *=") || p_code.contains("albedo_tex.a =") || p_code.contains("albedo_tex =\t") || p_code.contains("stencil_mode")) {
		return;
	}
	coverage_known = true;
	uniform_look = !p_code.contains("discard") && !p_code.contains("hint_screen_texture") && !p_code.contains("hint_depth_texture") && !p_code.contains("hint_normal_roughness_texture") && !p_code.contains("COLOR") && !p_code.contains("blend_add") && !p_code.contains("blend_sub") && !p_code.contains("blend_mul") && !p_code.contains("depth_test_disabled");
}

void BcGlass::State::read(const Rule &p_rule, const HashMap<StringName, Variant> &p_parameters) {
	*this = State();
	even_surface = p_rule.custom_glass;
	if (!p_rule.coverage_known) {
		return;
	}
	const Variant *color = p_parameters.getptr(SNAME("albedo"));
	if (color == nullptr) {
		return;
	}
	if (color->get_type() == Variant::COLOR) {
		highest_coverage = Color(*color).a;
	} else if (color->get_type() == Variant::VECTOR4) {
		highest_coverage = Vector4(*color).w;
	} else {
		return;
	}
	if (!p_rule.uniform_look || highest_coverage >= LETTERING_COVERAGE - MARGIN) {
		return;
	}
	for (const KeyValue<StringName, Variant> &E : p_parameters) {
		if (E.value.get_type() == Variant::OBJECT || E.value.get_type() == Variant::ARRAY || (E.value.get_type() == Variant::RID && RID(E.value).is_valid())) {
			return; // A texture.
		}
	}
	even_surface = true;
}
