# Platform games

A game from the side, with running and jumping. `./bouldercat new my_game --template platformer` is a small one that is finished:
a level, enemies, coins, lanterns to go on from, and a flag. It has no picture or sound files: everything is drawn and made in
scripts. It works with keys, a gamepad and fingers.

## The level is text

`MAP` in `level.gd` is the level. Each sign is one tile of 16 pixels:

| Sign | |
|---|---|
| `#` | ground |
| `=` | a platform: you jump on it from below, and fall through it with down |
| `^` | spikes |
| `o`, `e` | a coin, an enemy |
| `S`, `C`, `F` | the start, a lantern to go on from, the finish |
| `.` | nothing |

Every row is as long as the first. A running jump goes 3.5 tiles up and 7.4 tiles far, so a gap of 5 is comfortable, one of
7 is hard and one of 9 is impossible. After a change run `test`: `test_the_level_can_be_finished` plays the whole level, and says in which cell it
got stuck.

`agent_state()` gives the same signs around the player in `view`, with `@` for the player. That is enough to play without
pictures; the test does it.

## Why jumping feels good

These are constants in `player.gd`. A game without them feels as if it ignores the player.

| Constant | What it does | Without it |
|---|---|---|
| `LATE` | a jump still counts 0.1 s after walking off an edge | "I did press!" |
| `EARLY` | a jump pressed 0.1 s before the ground happens on the ground | jumps get lost when running |
| `JUMP_TIME` | a held button pushes for 0.2 s; a tap gives a jump of one tile | every jump is as high |
| `TOP` | half the gravity at the highest point, with the button held | no time to aim |
| `CORNER` | the head slips 7 pixels aside past a corner | jumps stop dead under a ledge |
| `FALL` | the highest speed down | falls too fast to steer |
| `JUMP_FORWARD` | a push in the direction of running | a jump feels slower than running |

`IN_AIR` is how well the player steers in the air. Change one constant at a time, and look at the height and distance of a jump
again: levels depend on them.

Things that also matter here:

- The ground is made of boxes as large as possible. With a box for each tile, characters trip over the seams.
- Spikes hurt a bit less wide than they are drawn. A near miss should be a miss.
- The camera looks ahead in the direction of running, and stops at the ends of the level.
- The body squashes on landing and stretches on jumping, with dust and a sound. That costs a few lines.

## Saving

The parts tell what has to be kept, so `BcSave.save_game("slot1")` and `BcSave.load_game("slot1")` in a menu are enough: the
coins, the enemies and the place of the player are as they were. Give a new kind of thing in the level a `save_state()` too,
as in `coin.gd`. See "Saving and loading a game" in `docs/gameplay.md`.

## Another look or size

`_draw()` of `level.gd`, `player.gd`, `enemy.gd` and `coin.gd` makes the pictures. To use images, put a `Sprite2D` or an
`AnimatedSprite2D` in the place of `Look` in `main.tscn`. The hills are `hills.gd`, three times with another color and distance.

For more levels, give `level.gd` an array of maps and a number, and load the scene again at the flag.
