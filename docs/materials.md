# Materials

A game of plain colors looks unfinished, and you have nobody who draws. `texture` makes walls, floors and ground: pictures that go
on without a seam, and the material that the engine needs to use them. Without the internet, in a few seconds each.

```sh
./bouldercat texture my_game                                            # all kinds
./bouldercat texture my_game textures/wall --make brick
./bouldercat texture my_game textures/wall --make brick --color '#c9b28a' --seed 2
./bouldercat texture my_game tiles/ground --make dirt --pixels 32       # a tile for a 2D game with large points
```

What comes out is yours: no license, no name to mention.

![A small house with a garden, made of boxes, cylinders and balls with these materials](../site/img/materials.webp)

![All 28 kinds next to each other](../site/img/materials-all.webp)

The kinds are, for the ground: `grass`, `dirt`, `mud`, `sand`, `gravel`, `rock`, `snow`, `ice`, `moss`, `leaves`, `lava`, `asphalt`; for
buildings: `brick`, `stone_wall`, `cobblestone`, `tiles`, `marble`, `concrete`, `plaster`, `roof`; and `wood`, `planks`, `bark`,
`metal`, `rust`, `plates`, `fabric`, `leather`.

**Look at `data.picture`.** It shows the material in light, two by two times, so that you see what repeats. When one spot catches the
eye each time, try another `--seed`.

## In 3D

`textures/wall --make brick` gives `textures/wall.tres`, a material, and its pictures: the color, `_normal` with the bumps, `_surface`
with the shadows in the gaps, how rough it is and what is metal, and for lava `_glow`. Give it to a mesh,
or in a script with `load()` to its `material_override`:

```sh
./bouldercat scene my_game main.tscn --edit '[{"node": "Wall", "set": {"material_override": "res://textures/wall.tres"}}]'
```

- It has the size of the real thing: a brick is 22 cm wide, whatever the size of the wall. `meters` in the answer is how wide the
  picture is in the game. For larger bricks lower `uv1_scale` in the `.tres`.
- It needs no UV map. It fits on a box, a sphere, `CSGShape3D` and a model of your own.
- It lies still in the world, so walls next to each other fit. On something that moves the bricks would swim, and on a roof that
  leans over they would be cut: pass `--moves` for those, and the pictures stick to the thing itself.
- `--size 1024` is sharper close by, and takes four times as long and as much memory. 512 is enough for most.

## In 2D

`--pixels 32` gives one picture of 32 by 32 points with 8 colors, with light from above on the left, and no material. `--pixels` can be
8, 16, 32 or 64, and `--colors` 2 to 32. It shows a smaller piece of the same, so that a stone is still a stone. Use it in a
`TileSet`, or on a `TextureRect` or `Sprite2D` with `texture_repeat = 2`. For sharp points put this in `project.godot`:

```ini
[rendering]

textures/canvas_textures/default_texture_filter=0
```

Without `--pixels` the pictures work in 2D as well, as a smooth background: use the first one.

## A material of your own

`recipe` in the answer is what the material was made of. Change it and give it back, as text or as a file. This is a floor of green
tiles with moss between them. Write it to `floor.json`, and make it with `./bouldercat texture my_game textures/floor --recipe floor.json`:

```json
{"meters": 2, "layers": [
  {"cells": 32, "colors": ["#2f3d14", "#5a6e20"], "rough": 1.0, "raise": 0.004},
  {"shape": "bricks", "cells": [8, 8], "shift": 0, "gap": 0.015, "round": 0.01, "colors": ["#2c5f52", "#4a8f7a"], "contrast": 0.2, "vary": 0.8, "raise": 0.008, "rough": 0.3},
  {"cells": 16, "apart": true, "shade": 0.1, "raise": 0.001}]}
```

`meters` is how wide the picture is, and all lengths are in meters. The first layer lies at the bottom, and each next one goes over it.

| `shape` | What it is | Its own fields |
|---|---|---|
| `noise` | clouds, the default | `cells`, `octaves` (5: how much finer it gets), `gain` (0.5: how strong the fine part is) |
| `ridges` | sharp lines between clouds | the same |
| `cells` | stones that touch each other | `cells`, `jitter` (0 in rows, 1 anywhere), `gap`, `round` (how far the edge is curved) |
| `cracks` | the lines between such stones | `cells`, `jitter`, `gap` (how wide), `soft` |
| `bricks` | rectangles in rows | `cells`, `shift` (0.5: each row by a half), `uneven` (0 to 1), `gap`, `round`, `tilt`, `upright` |
| `spots` | pebbles, holes, rivets | `count`, or `cells` for rows; `width`, `bumpy` (0 is round), `flat` (0 to 1) |
| `blades` | grass, straw, scratches | `count`, `length`, `width`, `curl`, `angles` in degrees |
| `waves` | ripples, the grain of wood | `count`, `sharp`, `upright` |
| `weave`, `steps`, `plain` | cloth; rows that lie over each other; the same everywhere | `cells`; `count`; none |

`cells` is how many there are across the picture, as one number or as `[across, down]`; for `noise`, `ridges` and `weave` it becomes a
number that fits without a seam. `cells`, `cracks`, `bricks` and `waves` can be bent with `bend` and `bend_cells`.

Every layer can have:

| Field | What it does |
|---|---|
| `colors` | from its lowest to its highest part, one or more |
| `contrast`, `vary` | how much of the range of colors is used within a piece, and how much the pieces differ from each other |
| `shade` | no color of its own: makes what is below it darker and lighter by this share |
| `raise` | how high it is, for the bumps. Below 0 it goes down |
| `rough`, `metal`, `glow` | 0 is a mirror and 1 is dull, or `[lowest, highest]`; 1 for bare metal; a color that gives light |
| `amount` | 0 to 1, how much of it covers what is below it |
| `apart` | each brick or plank of the last layer with pieces gets another part of it |
| `where` | only in some places: `{"noise": 4, "from": 0.5, "to": 0.6}` in patches, `{"low": 0.3}` or `{"high": 0.3}` in the lowest or highest part, `{"each": 0.2}` on one of five pieces, `{"rim": 0.05}` this near to the edge of a piece |

## Pictures from somewhere else

Godot makes a picture ready for 3D when somebody looks at it in the editor. You have no editor, so a picture of your own stays as it
is, and far away it flickers. `check` warns with `texture_flickers`, and says which lines to write in the `.import` file. Materials
made here have them.

For the ground of an open world, with several of these that go over into each other, use `--ground`: `docs/open-worlds.md`.

This makes surfaces, and no things. For the shape of a tree or a rock look at `BcScatter` in `docs/open-worlds.md`, and for a style
over the whole game at `docs/looks.md`.
