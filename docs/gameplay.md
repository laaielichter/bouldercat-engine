# Breaking, abilities, behavior and movement

Building blocks that many games need. They are in `addons/bouldercat`, so a game made with `new` has them, and they work in
the official Godot too.

## Things that break

`BcBreakable` is a solid thing that breaks where it is hit. Pieces that lose their connection to the ground fall too, so a
tower comes down when its foot is gone.

```gdscript
extends Node3D


func _ready() -> void:
	var wall := BcBreakable.new()
	var box := BoxMesh.new()
	box.size = Vector3(6, 3, 0.4)
	wall.mesh = box
	wall.pieces = 40
	wall.position.y = 1.5
	add_child(wall)
	wall.broken.connect(func(loose: Array[RigidBody3D]) -> void: print(loose.size(), " pieces"))


func explode(wall: BcBreakable, place: Vector3) -> void:
	wall.hit(place, 1.2, 6.0) # Everything within 1.2 m, away at 6 m/s.
```

- The pieces are made on another thread when the thing enters the game, always the same with the same `break_seed`.
- `hit()` always breaks. How much something can take is up to the game, for example with `BcAbilities`.
- The mesh should be convex: a box, a cylinder, a rock. Another shape breaks as a rough shape around it, so build a house from
  several walls.
- `standing = false`: nothing holds it, so everything falls at the first hit, as with a vase.
- Loose pieces are a `RigidBody3D` each. They disappear after `pieces_stay` seconds; a few hundred at once is a lot.

## Values, effects and abilities

`BcAbilities` holds the values of a character, such as health and mana, what works on them, and what the character can do.

```gdscript
extends Node3D

var me := BcAbilities.new()


func _ready() -> void:
	me.values = {"health": 100.0, "max_health": 100.0, "mana": 50.0, "speed": 6.0}
	var poison := BcEffect.new()
	poison.duration = 5.0
	poison.period = 1.0
	poison.add = {"health": -4.0}
	var stun := BcEffect.new()
	stun.duration = 1.5
	stun.tags = ["state.stunned"]
	var bite := BcAbility.new()
	bite.name = "bite"
	bite.cost = {"mana": 10.0}
	bite.cooldown = 2.0
	bite.blocked_by = ["state.stunned"]
	bite.on_target = [poison, stun]
	me.abilities = [bite]
	add_child(me)


func attack(other: BcAbilities) -> void:
	if not me.use("bite", other):
		print(me.why_not("bite")) # "cooldown", "blocked", "not enough mana"
```

| | |
|---|---|
| `value(name)` | the value now, with everything that works on it: (own + added) x multiplied |
| `change(name, amount)` | changes it for good. A value with a `max_` partner stays between 0 and that |
| `apply(effect)`, `remove(id)` | `duration` 0 is at once, below 0 is until removed; `period` repeats it |
| `has_tag("state")` | also true with `state.stunned` |
| `use(name, target)`, `why_not(name)` | an ability, and why it isn't possible now |
| `describe()` | values, tags and abilities, for `agent_state()` |

`BcEffect` and `BcAbility` are resources, so they can be `.tres` files too. The signals `value_changed`, `tag_added` and `used`
are for what the player sees and hears.

## Behavior

`BcStateTree` decides what a character does. Below it stand `BcState` nodes, looked at from top to bottom in every physics
frame. The first one that is `wanted()` runs, so put what matters most on top. A state with states below it is a group.

```
Guard (CharacterBody3D)
  Mind (BcStateTree)
    Flee        wanted: health is low
    Fight       wanted: sees the player
      Shoot     next: Reload
      Reload
    Patrol      always wanted
```

A state extends `BcState` and has only the functions it needs:

```gdscript
extends BcState

var _time := 0.0


func wanted() -> bool:
	return actor.global_position.y < 100.0


func enter() -> void:
	_time = 0.0


func run(delta: float) -> int:
	_time += delta
	return DONE if _time > 2.0 else RUNNING


func leave() -> void:
	pass
```

- `actor` is the character: the parent of the tree.
- When a state is `DONE` it goes to `next`, wanted or not. Without `next` the tree chooses again.
- A state higher up that becomes wanted interrupts the lower ones. `leave()` always runs, so clean up there.
- `current()` gives the path, such as `Fight/Shoot`. Put it in `agent_state()`: then a test or an agent sees what it thinks.
- To let a neural network decide, see `docs/neural-networks.md`.

## Places to use, and finding a good one

`BcSpot` is a place that one character at a time can use: a seat, a lever, a bed. Put it where the feet go, with its -Z the
way to look, and give it a `kind`. A bench for three has three. As a state of `BcStateTree`:

```gdscript
extends BcState

var _seat: BcSpot


func wanted() -> bool:
	return _seat != null or BcSpot.nearest(&"sit", actor, 20.0) != null


func enter() -> void:
	_seat = BcSpot.nearest(&"sit", actor, 20.0)
	if _seat:
		_seat.claim(actor) # From now on nobody else goes there.


func run(delta: float) -> int:
	if not is_instance_valid(_seat) or _seat.user != actor:
		return DONE
	actor.global_position = actor.global_position.move_toward(_seat.global_position, 2.0 * delta)
	return RUNNING


func leave() -> void:
	if is_instance_valid(_seat):
		_seat.leave(actor)
	_seat = null
```

`claim()` gives false when someone else was first. When the character leaves the game, or the spot does, it is free again by
itself. `rest` keeps it empty for some seconds after use.

`BcSearch` finds the best place for something. First add places, then say what is better and what is allowed:

```gdscript
extends CharacterBody3D


func cover_from(player: Node3D) -> Vector3:
	var search := BcSearch.new(self)
	search.ring(global_position, 3.0, 15.0, 4, 16).on_ground()
	search.near(global_position).far(player.global_position, 0.5)
	search.room().unseen_from(player.global_position + Vector3.UP * 1.6)
	var found := search.best()
	if not found:
		print(search.why) # Such as {"places": 64, "on_ground": 10, "unseen_from": 54}
		return global_position
	return found.place
```

- Places: `add`, `ring`, `grid`, and `spots(kind)` for free spots; then `found.spot` is the one. `on_ground()` puts them on the
  ground and comes before what is better.
- Better: `near`, `far`, and `prefer` with a function of your own. The last number is how much it counts.
- Allowed: `within`, `seen_from`, `unseen_from`, `room` for a body that fits, `reachable` for a way over the navigation regions, and
  `only` with a function of your own.
- `why` tells how many places each rule refused. Look there first when nothing is found.
- `reachable()` refuses everything in the first frames of a scene, because Godot is still making the map of ways.
  It does so on other threads; in a test, turn that off with `NavigationServer3D.map_set_use_async_iterations(map, false)` and
  `region_set_use_async_iterations(region, false)`, or the result depends on how busy the computer is.
- Search when something changed or a few times each second, not in every frame. Measured on one core of a 2.1 GHz server
  processor: 4.6 ms for 441 places with `on_ground`, `near`, `room` and `unseen_from`.

## Characters that move naturally

`BcMotion` makes a character move with recorded clips, without a state machine. Ten times per second it looks for the moment in
all clips that fits best to how the body stands now and to where it has to go. This is called motion matching.

```gdscript
extends CharacterBody3D

@export var motion: BcMotion


func _physics_process(delta: float) -> void:
	var input := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	motion.wish = Vector3(input.x, 0, input.y) * 3.0 # Meters per second, in the world.
	velocity.x = motion.velocity.x
	velocity.z = motion.velocity.z
	velocity += get_gravity() * delta
	move_and_slide()
	rotation.y += motion.turn * delta
```

The clip moves the character, so the feet don't slide. What you give it:

- `skeleton` and `library`, an `AnimationLibrary` with standing, walking, running, starting, stopping and turning. The more clips,
  the better it obeys. Clips that don't loop need more than a second, because it compares where the body will be then.
- `root_bone`, `left_foot` and `right_foot`: the names of the bones. A foot is the ankle: the two bones above it have to be the
  leg. `forward`: where the skeleton looks to at rest, usually `+z`.
- `on_the_spot`: the speed of clips in which the body stays above one point.
- `actions`: clips that are only played by `act("strike")`.

`look` lets it look elsewhere than it goes. When it answers too slowly, raise `quickness` or `turn_help`. `describe()` gives the
clip and `cost`: when that stays high, a clip for that movement is missing.

It can't go faster than its clips. `hurry` lets them play up to 1.2 times as fast, no more, so look at `velocity` when you
wish for 4 m/s: people who are recorded in a small room run at 2. `plant_feet` bends the legs a little, so that a foot that
stands stays in its place while clips blend, turn and hurry.

### Recorded movements

`BcBvh` reads `.bvh` files, the format of most free recordings. Make clips of them once and keep those: that loads faster, and
an exported game has no `.bvh` files in it.

```gdscript
extends SceneTree
# Run with: <engine> --headless --path my_game -s res://make_clips.gd


func _init() -> void:
	var library := AnimationLibrary.new()
	# The frames to use. Recordings often begin and end with a pose with the arms wide, which you don't want.
	for part: Array in [["Neutral_ID", 655, 1555], ["Neutral_FW", 327, 7445], ["Neutral_FR", 357, 4227]]:
		var file := BcBvh.open("res://recorded/%s.bvh" % part[0])
		if file:
			library.add_animation(part[0], file.clip(part[1], part[2]))
	ResourceSaver.save(library, "res://people.res", ResourceSaver.FLAG_COMPRESS)
	quit()
```

`file.skeleton()` gives a `Skeleton3D` that fits these clips. For a model with other bones, retarget them. Files that are not in
centimeters need another `scale` in `open()`.

A good set to begin with is [100STYLE](https://zenodo.org/records/8127870): people who walk, run, step aside and go back in 100
styles, by Ian Mason, Sebastian Starke and Taku Komura, under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). With
that license you may use it in a game that is sold, as long as you name the makers and say what you changed. `Frame_Cuts.csv`
tells which frames to use. The ankles are called `LeftAnkle` and `RightAnkle`. It is not in this repository.

`BcMotion` was tested with the eight recordings of its style "Neutral", 11 minutes, through standing, walking, running, turning
around, stepping aside, going back and stopping, 51 seconds in all. Over the ground, toes that should stand slid 1.9 m, of
which 1.3 m is in the recordings themselves; without `plant_feet` that was 7.2 m. The character went 58 m.

Characters with the same library share the table of moments. For those 19,496 moments, making it took 1.2 seconds, once, so do
that while loading. Looking in it, ten times per second for each character, took 0.6 ms in the middle case and 4.5 ms at worst;
any other frame 0.1 ms. That was on one thread of a 2.3 GHz server processor. Characters don't all look in the same frame.
It doesn't put feet on stairs or slopes; add a `TwoBoneIK3D` for that.
