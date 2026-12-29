/**************************************************************************/
/*  bc_clusters_script.h                                                    */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/object/class_db.h"
#include "core/object/object.h"

// For scripts: Engine.get_singleton("BouldercatClusters"). Tells whether heavy meshes are drawn in groups of triangles. Doesn't
// exist in a regular Godot, so ask Engine.has_singleton("BouldercatClusters") first. See docs/engine/clusters.md.
class BouldercatClusters : public Object {
	GDCLASS(BouldercatClusters, Object);

protected:
	static void _bind_methods();

public:
	// Shared with the renderer, see bc_hidden.cpp.
	struct State {
		bool on = false;
		uint32_t meshes = 0; // Split and ready.
		uint32_t meshes_detail = 0; // Of which with coarser versions.
		const char *message = "Triangle clusters need the Forward+ renderer with Vulkan."; // Until the renderer has looked.
	};
	static State state;

	bool is_enabled() const;
	int get_mesh_count() const;
	int get_detail_count() const;
	String get_message() const;
};
