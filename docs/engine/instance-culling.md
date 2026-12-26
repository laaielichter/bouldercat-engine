# Instance culling

Godot draws a MultiMesh as a whole or not at all. Bouldercat Engine looks at each instance and sends only what can be seen.
The image stays the same.

## What you have to do

Usually nothing: when the shader moves no vertices, instances off screen are left out by themselves. A shader that does
move vertices, or that hides instances by distance, has to say so with ordinary uniforms:

| Uniform | The promise |
|---|---|
| `bc_vertex_margin` | `vertex()` moves no vertex further than this many meters |
| `bc_range_begin` | an instance draws nothing closer to the main camera than this |
| `bc_range_end` | an instance draws nothing further from the main camera than this |

Distance is from the origin of the instance to the main camera, in the shadow passes too. A promise that isn't true makes
things disappear. `global` and `instance` uniforms don't count.

## Trees in the wind

```gdshader
shader_type spatial;

uniform float bc_vertex_margin = 0.5;
uniform float strength : hint_range(0.0, 0.5) = 0.2;

void vertex() {
	VERTEX.x += sin(TIME + NODE_POSITION_WORLD.x) * strength * clamp(VERTEX.y, 0.0, 1.0);
}
```

## Near and far shapes from one list of places

Give each shape its own MultiMesh with the same places, and its own range. The near one gets 0 to 60, the far one 60 to
400. The helper is in the add-on that `new` puts in each project.

```gdshader
shader_type spatial;

#include "res://addons/bouldercat/instance_range.gdshaderinc"

void vertex() {
	if (!bc_in_range(MODEL_MATRIX, MAIN_CAM_INV_VIEW_MATRIX)) {
		VERTEX = vec3(0.0);
	}
}
```

In the official Godot this looks the same, but every instance is still computed.

## Checking

`--gpu-profile` prints how many triangles were left out, and why a group was drawn whole. The switches are
`instance_range` and `instance_frustum`. It needs Forward+ on Vulkan.
