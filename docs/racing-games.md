# Racing games

`./bouldercat new my_game --template racing` is a race that is finished: three laps around an island against five rivals, from the
afternoon into the night. It has no model, picture or sound files: everything is made in scripts. It works with keys, a gamepad
and fingers, and on the web.

| File | What is in it |
|---|---|
| `track.gd` | the line of the road, and everything along it: kerbs, rails, trees, houses, lamps |
| `island.gd` | the ground, as a formula |
| `car.gd` | how a car drives. `car_look.gd` is only its looks |
| `driver.gd` | the rivals. They steer, brake and slide through the same four numbers as the player |
| `main.gd` | countdown, laps, places, time of day, and `agent_state()` |

## The track is a list of places

`LINE` in `track.gd` is the track: places on the map in meters, the first one is the start. The road goes through them in smooth
bends, and `BcRoad` lays it over the hills: see "Roads" in `docs/open-worlds.md`. After a change run `test`:

- `test_the_track_can_be_driven` finds bends sharper than 25 m, and road that comes nearer than 60 m to another part of itself.
- `test_a_lap_from_numbers_alone` drives a lap with what `agent_state()` gives, and says where it stopped.
- `test_rivals_drive_well` lets the rivals drive a lap, and counts their hits against the rails.

## Why there is no physics engine in it

`car.gd` moves a car by numbers. At 200 km/h a car goes nearly a meter in a frame, and wheels on springs over triangles then
shake, or fall through the ground. Here the road itself says how high it is, so a car can't leave it by accident, and
the same steering gives the same race every time. For a car that rolls over or drives through a world without
roads, use `VehicleBody3D`.

## How it drives

| Constant | What it does |
|---|---|
| `TURNS` | how wide a turn is at each speed. This decides most: with half of these numbers a car feels nervous, with double it feels like a truck |
| `TOP`, `PUSH`, `BRAKE` | the highest speed, and how fast it gets there and stops |
| `WHEEL` | how fast the wheels follow a key. At once feels hard; slower than 0.3 seconds feels late |
| `DRIFT_TURN` | how sharp a slide turns, steering out of it and into it. The lowest is above 0, so a slide can be made wide but never turns around |
| `BOOSTS` | how long a slide must last for each boost, and how long that boost lasts |
| `GRASS` | the part of the speed that is left next to the road |

What makes speed something you feel is in `view.gd`: the camera sees wider at high speed, stands further back, shakes a
little, and looks where the car goes and not where it points.

L, or Y on a gamepad, draws the race in another style: `docs/looks.md`. Set `style` of the node `Look` to begin with one, and take
the action `look` out when your game has made its choice.

## Rivals

`RIVALS` in `main.gd` has for each one how fast its car is and how much it dares in bends. `HELP` lets those far ahead of you
drive up to 5 percent slower, and those far behind as much faster, so there is always somebody near. Set it to 0 for an honest race.

A driver looks at the road ahead with `bend_at()`, drives as fast as it can still brake for each bend, takes the inside,
and goes around who is in the way. The same class can drive the car of the player, for example to film the game.

## For an agent that drives

`agent_state()` has everything a player sees, in numbers: the speed, the place on the road from -1 to 1, the angle to it, the
bends at 12 to 140 meters ahead, and the car in front. A driver of 15 lines gets around with it, as `inputs()` in the test does.
