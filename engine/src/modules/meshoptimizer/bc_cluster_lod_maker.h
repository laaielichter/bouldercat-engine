/**************************************************************************/
/*  bc_cluster_lod_maker.h                                                */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "servers/rendering/renderer_rd/storage_rd/bc_cluster_lod.h"

// See BcClusterLod.
bool bc_make_cluster_lod(const BcClusterLod::Input &p_input, LocalVector<uint32_t> &r_indices, LocalVector<BcClusterLod::Cluster> &r_clusters);
