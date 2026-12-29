# Shooters

`./bouldercat new my_game --template shooter` is a finished game in the first person: five waves of robots on the roofs of a
city above the clouds, from the evening into the night. It has three weapons, three kinds of robots, music, and no model, picture or
sound files: everything is made in scripts. It works with a mouse, only keys, a gamepad and fingers, and on the web.

| File | What is in it |
|---|---|
| `arena.gd` | the roofs, as a map of letters, and the ways over them |
| `player.gd` | running, jumping, dashing, looking around |
| `weapons.gd` | the numbers of each weapon, loading, and how it looks in your hands |
| `robot.gd` | what robots do, and how they look. `bolts.gd` is everything that flies slowly enough to dodge |
| `main.gd` | waves, what a shot hits, points, time of day, and `agent_state()` |
| `city.gd`, `effects.gd`, `sounds.gd`, `hud.gd` | only to look at and to listen to. `hud.gd` also reads mouse and fingers |

## The map is letters

`MAP` in `arena.gd` is the whole level, seen from above. Each letter is a square of 4 meters: `.` a floor, `1` and `2` higher
ones, `<`, `>`, `^` and `v` ramps, `#` a wall, `=` something low to hide behind, `o` a pillar that breaks. Walls, collisions, lights along the edges
and the ways of the robots follow from it. After a change run `test`: `test_every_place_can_be_reached` finds an entrance without
a way to you, and `test_it_can_be_won_from_numbers_alone` plays the first waves and the last one.

## How it feels

| Constant | What it does |
|---|---|
| `PUSH`, `PUSH_IN_AIR` in `player.gd` | on the ground you run at full speed in a tenth of a second. Slower feels like ice |
| `LATE`, `EARLY` | a jump still counts a moment after the edge, and a moment before landing |
| `JUMP`, `PAD` | how high. A jump reaches the low walls, a pad the highest floor |
| `TURN` | how fast a stick turns. Halfway it is a quarter of it, so you can aim |
| `TABLE` in `weapons.gd` | damage, time between shots, spread, and the distance from which a weapon gets weaker |
| `KINDS` in `robot.gd` | health, speed and damage. `aims` is the time in which you see a shot coming: less than 0.4 seconds is not fair |

Judge a weapon by the seconds it takes and not by its damage: `Weapons.time_to_kill("rifle", 75.0, 15.0)` is for a robot with 75 health at 15
meters. `test_how_long_a_robot_takes` keeps each weapon the best at something: the scatter gun near by, the rifle far away, the
rocket against the largest robots.

Aiming with a stick or a finger is harder than with a mouse. So the view turns slower when you nearly aim at a robot, and shots go a
little towards it: `help` in `main.gd`. With a mouse nothing helps. On a phone the weapon shoots by itself at what you aim at.

## Robots

A robot goes to a place from which it sees you, aims, shoots, and hides again. It finds both kinds of places with
`BcSearch` (`docs/gameplay.md`): `seen_from()` and `unseen_from()` your eyes. What keeps many robots fair is in `_may_shoot()`: only two of
them shoot at the same time, and four in the last wave. The others keep moving. Their shots fly slowly
enough to step aside, and `ahead` says how much they aim at where you will be.

L, or up on the cross of a gamepad, draws the game in another style: `docs/looks.md`.

## For an agent that plays

`agent_state()` gives for each robot how far to `turn` and to look `up` to aim at it, its distance, and whether you can see it; the same for
the shots that come at you and for what lies there to take; and `way`, how far to turn to walk to the nearest robot.
`tests/bot.gd` wins the game with these numbers alone. Its `quick` and `sloppy` make it a worse player, so it can also tell you how
hard a wave is. A stick can be pushed a little:

```sh
./bouldercat play my_game --steps '[{"frames": 60, "actions": {"look_right": 0.5, "move_forward": 1}}, {"frames": 30, "actions": ["fire"]}]'
```

Godot's physics gives the same game when the program starts again, but not always when `start()` begins a second one: the last
digits differ, and after some seconds that shows.
