/**************************************************************************/
/*  bc_cluster_lod.h                                                      */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/math/vector3.h"
#include "core/templates/local_vector.h"

// Makes a range from fine to coarse of a mesh, from which the GPU can choose per place, like Nanite in Unreal.
//
// The mesh is split into clusters of at most 128 triangles. About sixteen neighbors together are made again with half as many
// triangles and split into clusters again, and so on until one cluster is left. The edge around those sixteen stays in place.
// Each step has an error in meters and a sphere. A cluster is drawn if its own error is small enough on screen and that of its
// coarser successor isn't. All clusters of a step use exactly the same numbers, so they switch together and never leave a
// hole. Sphere and error grow with each step, so of each piece of the mesh exactly one version is drawn. An open edge in a side
// of the mesh stays in place too, because another mesh often joins there.
//
// No vertices are added: the coarse versions also point to vertices of the mesh itself.
//
// The method is that of "Nanite: A Deep Dive" (Brian Karis, 2021) and of clusterlod by Arseny Kapoulkine (meshoptimizer, MIT).
class BcClusterLod {
public:
	enum {
		MAX_TRIANGLES = 128,
		MAX_ATTRIBUTES = 32,
	};

	struct Sphere {
		float middle[3];
		float radius;
		float error; // In the measures of the mesh. INFINITY: it ends here, there is no coarser version.
	};

	struct Cluster {
		uint32_t first = 0; // Place in the list of indices.
		uint32_t points = 0;
		uint32_t layer = 0; // 0 is the mesh itself.
		Sphere own = {}; // Of the step that this cluster came from. In layer 0 the error is 0.
		Sphere parent = {}; // Of the step that replaces this cluster.
	};

	struct Input {
		const Vector3 *points = nullptr;
		uint32_t vertices = 0;
		// Per vertex what else belongs to it (normal, place on the texture), already multiplied by its weight: a difference of 1
		// counts as a deviation as large as the piece of the mesh it is on.
		const float *attributes = nullptr;
		uint32_t per_vertex = 0;
		// Which attributes are a place on the texture. Those count by how many meters the texture shifts.
		uint32_t texture = 0;
		// Which attributes make a seam if they differ at the same place. Nothing is joined across a seam.
		uint32_t seams = 0;
		const uint32_t *indices = nullptr;
		uint32_t triangles = 0;
	};

	// Layer by layer, and within a layer neighbors together. Returns false if no coarser version can be made.
	// The module meshoptimizer brings the library this needs, so that module makes it and puts it here. Null without the module.
	typedef bool (*MakeFunc)(const Input &p_input, LocalVector<uint32_t> &r_indices, LocalVector<Cluster> &r_clusters);
	static inline MakeFunc make = nullptr;
};
