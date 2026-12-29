/**************************************************************************/
/*  bc_clusters.h                                                         */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/math/aabb.h"
#include "core/templates/local_vector.h"
#include "core/templates/rid.h"
#include "core/variant/variant.h"
#include "servers/rendering/renderer_rd/storage_rd/bc_cluster_lod.h"

// Splits the triangles of a heavy mesh into small clusters that are close together, each with its own box. BcHidden then tests
// per cluster whether it can be seen, instead of per mesh. For solid meshes it also makes coarser versions of the clusters, see
// BcClusterLod, and BcHidden chooses per cluster the coarsest one that looks the same.
//
// The vertices don't change: there is only a second list of indices. The first time a mesh qualifies, it's read back from the
// GPU and split on a worker thread. Until that is ready the mesh is drawn as usual. See docs/engine/clusters.md.
class BcClusters {
public:
	enum { MAX_TRIANGLES = 128 };
	enum { MIN_TRIANGLES = 2000 }; // Of a whole mesh. Anything lighter isn't worth it.
	enum { MIN_DETAIL = 500 }; // And if coarser versions can be made too.
	enum { PER_BLOCK = 64 }; // Clusters, see BcHidden::Piece.

	// The same as in bc_clusters.glsl.
	struct Box {
		float middle[3];
		uint32_t first; // Place in the list of indices.
		float half[3];
		uint32_t points;
	};
	// Of each box too, see BcClusterLod::Cluster.
	struct Spheres {
		BcClusterLod::Sphere own;
		BcClusterLod::Sphere parent;
	};

	// Of each PER_BLOCK clusters, to leave out a whole piece at once.
	struct Block {
		float own_error; // The smallest.
		float own_reach; // The farthest, from the middle of the mesh.
		float parent_error; // The largest.
		float parent_reach;
	};

	// Ready to draw.
	struct Shape {
		uint32_t first = 0; // Box in the buffer with all boxes.
		uint32_t count = 0; // Of the mesh itself.
		uint32_t count_detail = 0; // Including all coarser versions, or 0 if there are none.
		Vector3 middle;
		LocalVector<Block> blocks;
		RID indices; // Index array.
		RID indices_depth; // For the depth pass, if that uses a shape of its own.
	};

	// Where the mesh itself is.
	struct Source {
		RID points;
		RID indices;
		uint32_t vertices = 0;
		uint32_t triangles = 0;
		bool compressed = false; // Places as 16 bits within the box.
		AABB box;
		// Only for detail: the rest of what each vertex has.
		uint64_t format = 0;
		Vector4 uv_scale;
		uint32_t bytes_points = 0;
		RID attributes;
		uint32_t bytes_attributes = 0;
	};

	// Of one surface of a mesh.
	struct Model;
	struct Slot {
		Model *model = nullptr;
		uint64_t first_asked = 0; // A mesh that is made again all the time never gets this old.
	};

	// Only from the render thread. Returns nullptr while it isn't ready, or if this mesh can't.
	static const Shape *request(Slot &r_slot, const Source &p_color, const Source *p_depth, bool p_detail);
	static void remove(Slot &r_slot); // The mesh changed or doesn't exist anymore.
	static RID all_boxes();
	static RID all_spheres(); // At the same place as the box.
	static void finish();

	static uint32_t count_models(); // Split and ready.
	static uint32_t count_detail(); // Of which with coarser versions.
	static uint32_t count_refused(); // Didn't fit in the video memory that is meant for this.
	static uint64_t video_memory(); // In bytes.

	// p_points: per vertex. Returns the new order of the triangles.
	static void split(const Vector3 *p_points, const uint32_t *p_indices, uint32_t p_triangles, LocalVector<uint32_t> &r_order, LocalVector<Box> &r_boxes);
};
