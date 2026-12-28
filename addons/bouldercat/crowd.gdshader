shader_type spatial;
// The usual look of a BcCrowd: one color for each figure, and legs and arms that swing. UV2 of the mesh tells what swings.
// x: 0 against the walk, 0.5 not at all, 1 with it. y: 0 around the hip, 1 around the shoulder, 0.5 skin.

#include "res://addons/bouldercat/crowd.gdshaderinc"

uniform sampler2D albedo_texture : source_color, hint_default_white;
uniform float roughness : hint_range(0.0, 1.0) = 0.9;
uniform float hip = 0.85;
uniform float shoulder = 1.4;
uniform float swing : hint_range(0.0, 1.5) = 0.6;
uniform bool uses_limbs = true; // Off for a mesh without such a UV2.
uniform vec3 skin : source_color = vec3(0.72, 0.52, 0.4);
uniform float stride = 1.5;

varying vec3 tint;

void vertex() {
	float walk = sin(bc_crowd_walk(COLOR.a, INSTANCE_CUSTOM, stride) * TAU) * min(length(INSTANCE_CUSTOM.xz), 1.0);
	float side = uses_limbs ? UV2.x * 2.0 - 1.0 : 0.0;
	float pivot = UV2.y > 0.75 ? shoulder : hip;
	float angle = side * walk * swing;
	vec3 arm = VERTEX - vec3(0.0, pivot, 0.0);
	if (abs(side) > 0.01) {
		VERTEX = vec3(VERTEX.x, pivot + arm.y * cos(angle) - arm.z * sin(angle), arm.y * sin(angle) + arm.z * cos(angle));
	}
	VERTEX.y += abs(walk) * 0.03;
	tint = uses_limbs && abs(UV2.y - 0.5) < 0.1 ? skin : bc_crowd_color(COLOR.rgb, OUTPUT_IS_SRGB);
	bc_crowd(VERTEX, NORMAL, INSTANCE_CUSTOM, MODEL_MATRIX);
}

void fragment() {
	ALBEDO = tint * texture(albedo_texture, UV).rgb;
	ROUGHNESS = roughness;
}
