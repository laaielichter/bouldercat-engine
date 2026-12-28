// Moves the figures of a BcCrowd between two decisions of the script. Call bc_crowd() first in vertex().
// See docs/open-worlds.md.

// Seconds since the script last moved this group. BcCrowd sets it in every frame.
uniform float bc_age = 0.0;
// Bouldercat Engine leaves out figures that are off screen, when they can't be further away than this from their place.
uniform float bc_vertex_margin = 3.0;

// mesh_vertex and mesh_normal are VERTEX and NORMAL. custom is INSTANCE_CUSTOM: speed in x, y and z, and turning.
// to_world is MODEL_MATRIX, whose basis may only turn and scale evenly.
void bc_crowd(inout vec3 mesh_vertex, inout vec3 mesh_normal, vec4 custom, mat4 to_world) {
	float turn = custom.w * bc_age;
	mat3 turned = mat3(vec3(cos(turn), 0.0, -sin(turn)), vec3(0.0, 1.0, 0.0), vec3(sin(turn), 0.0, cos(turn)));
	mesh_vertex = turned * mesh_vertex + (custom.xyz * bc_age) * mat3(to_world) / max(dot(to_world[1].xyz, to_world[1].xyz), 0.0001);
	mesh_normal = turned * mesh_normal;
}

// The color of a figure, from COLOR.rgb. The Compatibility renderer works with colors as they are on the screen.
vec3 bc_crowd_color(vec3 color, bool output_is_srgb) {
	return output_is_srgb ? mix(color * 12.92, 1.055 * pow(color, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, color)) : color;
}

// How far a figure is in its walk, from 0 to 1 for two steps. color_a is COLOR.a, stride the length of two steps in meters.
float bc_crowd_walk(float color_a, vec4 custom, float stride) {
	return fract(color_a + length(custom.xz) * bc_age / stride);
}
