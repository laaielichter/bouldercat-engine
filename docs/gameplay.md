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
- `root_bone`, `left_foot` and `right_foot`: the names of the bones. `forward`: where the skeleton looks to at rest, usually `+z`.
- `on_the_spot`: the speed of clips in which the body stays above one point.
- `actions`: clips that are only played by `act("strike")`.

`look` lets it look elsewhere than it goes. When it answers too slowly, raise `quickness` or `turn_help`. `describe()` gives the
clip and `cost`: when that stays high, a clip for that movement is missing.

Characters with the same library share the table of moments. For 4,740 moments, 2.6 minutes of clips, making it took 0.3
seconds and looking in it 0.4 ms, on a 2.1 GHz server processor. It was tested with made up clips, not with recorded ones yet.
It doesn't put feet on stairs or slopes; add a `TwoBoneIK3D` for that.
