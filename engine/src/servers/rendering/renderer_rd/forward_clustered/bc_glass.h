/**************************************************************************/
/*  bc_glass.h                                                            */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/string/string_name.h"
#include "core/templates/hash_map.h"
#include "core/math/aabb.h"
#include "core/templates/local_vector.h"
#include "core/templates/paged_array.h"
#include "core/variant/variant.h"

// Plain see-through surfaces, such as windows.
//
// A standard material multiplies its opacity by the alpha of its color and then only lowers it further. So when that alpha
// is low, it is known in advance that none of its pixels is solid enough for the depth pass or for the extra pass that
// writes the motion of lettering. Both would run the whole shader for each pixel, only to throw the pixel away.
//
// When such a material has no textures either, its look changes slowly from pixel to pixel. Close to the camera, where it
// fills a large part of the screen, one color for each block of 2x2 pixels is enough. Its edges stay sharp: the GPU still
// tests coverage and depth for each pixel. The same goes for a shader of the game itself without textures or patterns, like
// curved glass that is only darker at its edges.
class BcGlass {
public:
	// What the text of a shader says. Read once for each shader.
	struct Rule {
		bool coverage_known = false; // The opacity is never higher than the alpha of the uniform "albedo".
		bool uniform_look = false; // Apart from textures, nothing in it changes quickly from pixel to pixel.
		bool custom_glass = false; // A shader of the game itself that only looks at the normal and the viewing direction.

		void read(const String &p_code);
	};

	// What that means for one material. Read again each time one of its values changes.
	struct State {
		float highest_coverage = 1.0f;
		bool even_surface = false;

		void read(const Rule &p_rule, const HashMap<StringName, Variant> &p_parameters);
	};

	static constexpr float LETTERING_COVERAGE = 0.5f; // Same as in the motion part of scene_forward_clustered.glsl.
	static constexpr float DEPTH_COVERAGE = 0.99f; // Same as opaque_prepass_threshold of the depth pass.
	static constexpr float MARGIN = 0.004f; // One step of an 8 bit color.
	static constexpr float COARSE_DISTANCE = 8.0f; // Meters between the camera and the box around the surface.

	static constexpr float LARGEST_PANE = 24.0f; // Meters. Something larger is no window.

	// The lamps close enough to the camera to shine on such a surface. A lamp leaves a small, sharp highlight on glass, and
	// there the blocks would show. Collected once for each frame, and only when there is glass to ask it for.
	class Lamps {
		struct Lamp {
			Vector3 place;
			float range = 0.0f;
		};
		LocalVector<Lamp> lamps;
		bool collected = false;

	public:
		void new_frame();
		bool shines_on(const AABB &p_surface, const PagedArray<RID> *p_lamps, const Vector3 &p_camera);
	};

	static bool skip(); // Switch "glass_skip": leave out the passes that would throw every pixel away.
	static bool coarse(); // Switch "glass_coarse": one color for each 2x2 pixels.
	static void refresh();
};
