/**************************************************************************/
/*  bc_clusters_script.cpp                                                  */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_clusters_script.h"

BouldercatClusters::State BouldercatClusters::state;

bool BouldercatClusters::is_enabled() const {
	return state.on;
}

int BouldercatClusters::get_mesh_count() const {
	return state.meshes;
}

int BouldercatClusters::get_detail_count() const {
	return state.meshes_detail;
}

String BouldercatClusters::get_message() const {
	return state.message;
}

void BouldercatClusters::_bind_methods() {
	ClassDB::bind_method(D_METHOD("is_enabled"), &BouldercatClusters::is_enabled);
	ClassDB::bind_method(D_METHOD("get_mesh_count"), &BouldercatClusters::get_mesh_count);
	ClassDB::bind_method(D_METHOD("get_detail_count"), &BouldercatClusters::get_detail_count);
	ClassDB::bind_method(D_METHOD("get_message"), &BouldercatClusters::get_message);
}
