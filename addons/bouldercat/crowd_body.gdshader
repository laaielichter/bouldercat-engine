shader_type spatial;
// The look of a BcCrowd in which the figures wear a model with a skeleton. BcCrowdBody wrote the movements of all bones
// into "poses": a row for each moment, and three points for each bone. CUSTOM0 has the bones of a vertex, CUSTOM1 how much
// it follows each of them.

#include "res://addons/bouldercat/crowd.gdshaderinc"

uniform sampler2D poses : filter_nearest, repeat_disable;
uniform sampler2DArray albedo_textures : source_color, filter_linear_mipmap, repeat_enable;
uniform float roughness : hint_range(0.0, 1.0) = 0.9;
// For up to four clips, from slow to fast.
uniform int clips = 1;
uniform vec4 clip_first; // The first row.
uniform vec4 clip_steps; // How many rows there are after it.
uniform vec4 clip_speed; // In m/s.
uniform vec4 clip_stride; // How many meters a figure goes in it.
uniform float stand_phase = 0.0; // How far a clip without speed is. It goes on by itself.

varying vec3 tint;
varying flat float layer;

void add_moment(int row, float share, vec4 bones, vec4 weights, inout vec4 x, inout vec4 y, inout vec4 z) {
	for (int i = 0; i < 4; i++) {
		float part = weights[i] * share;
		if (part > 0.0) {
			int bone = int(bones[i] + 0.5) * 3;
			x += texelFetch(poses, ivec2(bone, row), 0) * part;
			y += texelFetch(poses, ivec2(bone + 1, row), 0) * part;
			z += texelFetch(poses, ivec2(bone + 2, row), 0) * part;
		}
	}
}

void add_clip(int clip, float walk, float share, vec4 bones, vec4 weights, inout vec4 x, inout vec4 y, inout vec4 z) {
	float phase = clip_speed[clip] > 0.0 ? walk : fract(stand_phase + walk);
	float at = phase * clip_steps[clip];
	int row = int(clip_first[clip]) + int(at);
	add_moment(row, share * (1.0 - fract(at)), bones, weights, x, y, z);
	add_moment(row + 1, share * fract(at), bones, weights, x, y, z);
}

void vertex() {
	float speed = length(INSTANCE_CUSTOM.xz);
	int slow = 0;
	for (int i = 1; i < clips; i++) {
		slow = speed > clip_speed[i] ? i : slow;
	}
	int fast = min(slow + 1, clips - 1);
	float mixed = fast > slow ? clamp((speed - clip_speed[slow]) / (clip_speed[fast] - clip_speed[slow]), 0.0, 1.0) : 0.0;
	float walk = bc_crowd_walk(COLOR.a, INSTANCE_CUSTOM, mix(clip_stride[slow], clip_stride[fast], mixed));
	vec4 x = vec4(0.0);
	vec4 y = vec4(0.0);
	vec4 z = vec4(0.0);
	add_clip(slow, walk, 1.0 - mixed, CUSTOM0, CUSTOM1, x, y, z);
	if (mixed > 0.0) {
		add_clip(fast, walk, mixed, CUSTOM0, CUSTOM1, x, y, z);
	}
	vec4 at = vec4(VERTEX, 1.0);
	VERTEX = vec3(dot(x, at), dot(y, at), dot(z, at));
	NORMAL = normalize(vec3(dot(x.xyz, NORMAL), dot(y.xyz, NORMAL), dot(z.xyz, NORMAL)));
	tint = bc_crowd_color(COLOR.rgb, OUTPUT_IS_SRGB);
	layer = UV2.x;
	bc_crowd(VERTEX, NORMAL, INSTANCE_CUSTOM, MODEL_MATRIX);
}

void fragment() {
	ALBEDO = tint * texture(albedo_textures, vec3(UV, layer)).rgb;
	ROUGHNESS = roughness;
}
