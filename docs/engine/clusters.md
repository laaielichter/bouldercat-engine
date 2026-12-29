# Triangle clusters

A heavy mesh is mostly not worth drawing whole. Its back is turned away, a part is behind a wall, and far parts have
triangles smaller than a pixel. Bouldercat Engine splits such a mesh into groups of at most 128 triangles, and lets the
graphics card choose per group: skip it, or draw it as coarse as nobody can see. It is the idea of Nanite in Unreal Engine 5.

## What you have to do

Turn it on: `BOULDERCAT_CLUSTERS=1` in the environment, or a line `clusters=on` in `bouldercat.cfg` next to the engine. It is off
by default, because it never ran on a real graphics card. Then it works on every mesh of 2000 triangles or more that is drawn often enough, also on meshes that a script made.
Nothing is baked and no files are added. Until the groups of a mesh are ready, a few frames later, it is drawn as usual.

How coarse it may get follows `Viewport.mesh_lod_threshold`, the same setting as for Godot's own levels of detail. A lower
number is finer.

## How it works

1. The engine reads the triangles back from the graphics card, a little per frame, and splits them on another thread. It also
   makes coarser versions of neighboring groups together, so no holes appear between them.
2. Every frame the graphics card tests each group: is it on screen, turned toward the camera, and not behind something else?
   `docs/engine/hidden-objects.md` tells how it knows what is hidden.
3. Of the versions of a group it takes the coarsest one that stays within about 0.7 of the allowed number of pixels.
4. One draw call per mesh draws what is left.

## What stays out of it

- Meshes with a skeleton or blend shapes, and meshes that a script changes.
- Shaders that move vertices, unless they tell how far: `docs/engine/hidden-objects.md`.
- Shaders with `discard`, such as leaves, get no coarser versions. Their hidden groups are skipped.
- The shadow maps, views with MSAA, and XR.
- Everything outside Forward+ on Vulkan, and cards that can't take the number of draws from a buffer.
- Loading parts of a mesh from disk while playing. Nanite does that, this doesn't: the whole mesh is in memory, and the
  coarser versions take more, 128 MB at most.

## Is it faster?

It has not been measured on a real graphics card yet. In a test scene with heavy round objects 0.3 million triangles were
drawn, where it was 2.6 million, in software and without a claim about speed. A game with light meshes gains nothing. So measure yours:

```sh
./bouldercat bench my_game --compare clusters
BOULDERCAT_CLUSTERS=1 ./bouldercat bench my_game --compare cluster_detail
```

`--gpu-profile` prints how many triangles were left.

## If something looks wrong

Turn the switches off one by one: `cluster_detail` (one level of detail for the whole mesh again), `cluster_test` (nothing is
skipped, so a missing part that comes back was skipped wrongly), `clusters` (everything off).

- The picture is not exactly the same with `cluster_detail`: edges of round things can differ by a pixel, as with Godot's own
  levels of detail.
- On a graphics card in software, such as lavapipe in a container, the version we tried counts draws wrongly. There only
  `BOULDERCAT_CLUSTERS=1` turns clusters on, not `bouldercat.cfg`.
