/**************************************************************************/
/*  bc_shader_library.h                                                   */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "servers/rendering/rendering_device.h"

// Remembers which shaders the game ever needed, so that they can all be built behind the loading screen after a new
// driver or a new executable.
//
// Without this, the game only asks for a shader when the object is loaded. While loading that is fine, but the first
// time you reach another area dozens have to be built at that moment, which can make the game stutter for seconds.
//
// The library holds the recipe of each pipeline: the shader code of the material, the layout of the vertices and of the
// target, and a few settings. That's small (a few MB for everything), and it stays valid when the driver or the
// executable changes. The driver keeps the built shaders themselves.
//
// - record() writes down what was built. The library is in the folder of the player; a library that comes with the game
// (bouldercat_shaders.bin next to the executable) counts too.
// - Next to the shaders of the driver is what was ever built with this executable and this driver. Because of that a
// normal start costs nothing.
// - Behind the loading screen the provisional shaders are built first, because the image has to wait for those. The fast
// versions follow during play, with the lowest priority.
//
// Switch "shader_library". Without BcShaderCrew this does nothing. The log (BOULDERCAT_SHADER_LOG=1) also works when
// this is off.
class BcShaderLibrary {
public:
	enum Kind {
		KIND_WORLD,
		KIND_PARTICLES,
		KIND_MAX,
	};

	static constexpr int NUMBERS = 9;

	struct Recipe {
		RD::FramebufferFormatID framebuffer = RD::INVALID_ID;
		RD::VertexFormatID vertex = RD::INVALID_ID;
		uint32_t numbers[NUMBERS] = {}; // Meaning: only for the builder. The last one is 1 for a provisional shader.
	};

	// Who can build a kind of shader. make() and build() run on their own thread, gone() on the render thread.
	struct Builder {
		bool (*supported)(const String &p_code) = nullptr; // Do the global parameters this code uses exist yet?
		bool (*wants_prepared)(const uint32_t *p_numbers) = nullptr; // Does prepared() have to be done first for this recipe?
		void (*prepared)() = nullptr; // On the render thread.
		void *(*make)(const String &p_code, const String &p_path) = nullptr;
		void (*build)(void *p_shader, const Recipe &p_recipe) = nullptr;
		void (*gone)(void *p_shader) = nullptr;
	};

	static bool enabled();
	static bool is_from_library(); // This thread is building something from the library now, not for the game.
	static void set_builder(Kind p_kind, const Builder &p_builder);
	// r_serial: belongs to this shader code, starts at 0. Set to 0 again if the code changes.
	static void record(Kind p_kind, uint32_t &r_serial, const String &p_code, const String &p_path, const Recipe &p_recipe, uint64_t p_duration_us);

	static void loading(bool p_loading);
	static uint32_t still_to_come(); // Shaders from the library that aren't in the queue of BcShaderCrew yet.
	static void frame(); // Each frame, on the render thread.
	static void rem(); // Beginning of shutdown: after this the library builds nothing anymore.
	static void stop(); // On the render thread, as long as the builders still exist.

	// For the log (BOULDERCAT_SHADER_LOG=1): tells when the frame waited for a shader longer than 20 ms, and for which one.
	static bool logbook();
	static String describe(const String &p_code, const String &p_path); // Name for in the log.
	class WaitMeasurement {
		const String *code = nullptr;
		const String *path_ = nullptr;
		RID shader;
		uint64_t begin = 0;

		void _begin();
		void _finish() const;

	public:
		WaitMeasurement(const String *p_code, const String *p_path) :
				code(p_code), path_(p_path) {
			if (unlikely(logbook())) {
				_begin();
			}
		}
		WaitMeasurement(RID p_shader) :
				shader(p_shader) {
			if (unlikely(logbook())) {
				_begin();
			}
		}
		~WaitMeasurement() {
			if (unlikely(begin != 0)) {
				_finish();
			}
		}
	};
};
