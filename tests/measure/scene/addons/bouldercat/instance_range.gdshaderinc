// Shows an instance of a MultiMesh only between two distances from the main camera.
//
// Several shapes of the same thing (near, middle, far) can then share one list of places: each has its own MultiMesh and its
// own range. Bouldercat Engine reads these uniforms and doesn't send the GPU what falls outside. In the official Godot it
// looks the same, only without that saving. More in docs/engine/instance-culling.md.
//
// void vertex() {
//     if (!bc_in_range(MODEL_MATRIX, MAIN_CAM_INV_VIEW_MATRIX)) {
//         VERTEX = vec3(0.0); // Nothing after this may move it out of that point again.
//     }
// }

uniform float bc_range_begin = 0.0; // Meters.
uniform float bc_range_end = 100.0; // Meters.

bool bc_in_range(mat4 model_matrix, mat4 main_camera) {
	float far_away = distance(model_matrix[3].xyz, main_camera[3].xyz);
	return far_away >= bc_range_begin && far_away < bc_range_end;
}
