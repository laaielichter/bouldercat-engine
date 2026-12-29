# Hidden objects

Godot leaves out what is off screen. What is on screen but behind something else, like a street behind a tall building,
still goes through the GPU with all of its triangles. Bouldercat Engine lets the GPU skip it. The image stays the same.

## What you have to do

Nothing, for objects whose shader moves no vertices. No occluders to place and nothing to bake.

A shader that does move vertices has to say how far, or its objects are always drawn. One of these is enough:

- `uniform float bc_vertex_margin`, a promise in meters. See `docs/engine/instance-culling.md`.
- A custom AABB on the instance (`custom_aabb`) that contains everything the shader does. A box that is too small makes
  things disappear.

## How it works

The GPU draws the depth of what was visible in the previous frame, and makes a coarse version of it with the farthest
point per tile. Every object, and every instance of a MultiMesh, has a box. If that box is behind the farthest point in
all tiles that it covers, the draw call gets a count of zero. Then the depth of the rest is drawn, so nothing appears a
frame late when the camera turns.

Heavy meshes are tested in parts: `docs/engine/clusters.md`.

## What stays out of it

- Meshes with a skeleton or blend shapes, particles, transparent objects, and meshes of fewer than 200 triangles.
- The shadow maps. `--gpu-profile` only counts what could be skipped there.
- Views with MSAA, XR, reflection probes and debug views.
- Everything outside Forward+ on Vulkan. Without a depth pass the objects are drawn as usual.

## Is it faster?

That depends on the scene. A view with much behind walls, hills or buildings gains, an open plain doesn't, and the test
itself costs some time on the GPU. So measure it in your game:

```sh
./bouldercat bench my_game --compare hidden
```

`--gpu-profile` prints how many objects and triangles were hidden, also by distance. The switches are `hidden` and
`hidden_depth`.
