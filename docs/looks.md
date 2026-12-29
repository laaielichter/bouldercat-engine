# One look for the whole game

Parts from different places rarely fit together: another light, other colors, more or less detail. `BcLook` draws the whole game in
one style, so that they do. It is one node, and works in 2D and 3D, in every renderer and on the web.

![The same moment of a race in nine looks](../site/img/looks.webp)

```gdscript
extends Node


func _ready() -> void:
	var look := BcLook.new()
	look.style = BcLook.Style.COMIC
	add_child(look)
```

Or in a scene: a `CanvasLayer` with the script `res://addons/bouldercat/look.gd`, `layer = 0` and `style = 4`.

| `style` | What it looks like |
|---|---|
| `NONE` | as the game is. A `palette` or `lines` still work |
| `FILM` | cool shadows, warm light, grain, and a little darker in the corners. Fits nearly every game |
| `NOIR` | black and white with hard contrast |
| `TOON` | light in a few steps, full colors, dark lines around things |
| `COMIC` | printed in dots of cyan, magenta and yellow |
| `INK` | drawn with a pen on paper, with a hint of color |
| `PAINT` | strokes of a brush. The most work for a graphics card: 65 looks at the picture for each pixel |
| `PIXEL` | large pixels and few colors |
| `CRT` | an old television: bent glass, lines, and light that runs out sideways |

![A platform game in the same nine looks](../site/img/looks-2d.webp)

| Property | What it does |
|---|---|
| `strength` | 0.5 mixes half of the style with the game as it is |
| `size` | of the dots, strokes, pixels and grain |
| `palette` | at most 32 colors, and nothing else is used |
| `lines` | how dark the lines around things are, from 0 to 1. Below 0 the style decides. In 3D they follow the shapes, in 2D the colors |
| `line_color`, `line_reach` | the color, and in 3D how many meters away they fade |

`look.next()` goes to the next style, for a key while you choose. The templates `racing` and `shooter` have it under L.

## What stays sharp

It goes over the game and under each `CanvasLayer` from 1 up. That is where texts and buttons belong. White text without an outline
can't be read on the paper of `INK`: give it an outline. Set `layer = 100` to draw texts and buttons in the style too.

## Few colors

A palette does more for a game than any effect. Take 8 to 16 colors: a dark one, a light one, two or three steps of each color in
between, and one bright color only for what the player has to see.

```gdscript
extends BcLook


func _ready() -> void:
	super()
	style = Style.PIXEL
	palette = PackedColorArray(["0d0d1a", "2b2f4a", "4b5c7a", "8fa6b8", "dfe6da", "f2c14e", "e07a3f", "b8402f", "5a1f2e", "2f5d3a",
		"6b9a4a", "b9cf7a"])
```

## Look at it

```sh
./bouldercat shot my_game --at 1,3,6 --describe
```

`--describe` still names every node, because it looks through the style. Check that the player stands out: in `NOIR` and `INK` only
light and dark are left. In a game that moves fast, `INK` and `COMIC` at `size = 1` can be tiring; `strength = 0.6` is calmer.
How much time a style costs differs per graphics card: measure it with `bench`, with and without.
