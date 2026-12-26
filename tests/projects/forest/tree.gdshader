shader_type spatial;

#include "res://addons/bouldercat/instance_range.gdshaderinc"

uniform float bc_vertex_margin = 0.6;
uniform vec3 color : source_color = vec3(0.2, 0.4, 0.15);

void vertex() {
	if (bc_in_range(MODEL_MATRIX, MAIN_CAM_INV_VIEW_MATRIX)) {
		VERTEX.x += sin(TIME * 2.0 + NODE_POSITION_WORLD.x) * 0.5 * clamp(VERTEX.y * 0.2, 0.0, 1.0);
	} else {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	ALBEDO = color;
	ROUGHNESS = 0.9;
}
