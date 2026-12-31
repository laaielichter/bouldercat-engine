# Breaking, abilities, behavior, movement, conversations, cameras and saving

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
- Allowed: `within`, `seen_from`, `unseen_from`, `room` for a body that fits, `reachable` for a way over the navigation regions, which `BcPaths` makes in
  an open world, and `only` with a function of your own.
- `why` tells how many places each rule refused. Look there first when nothing is found.
- `reachable()` refuses everything in the first frames of a scene, because Godot is still making the map of ways.
  It does so on other threads; in a test, turn that off with `NavigationServer3D.map_set_use_async_iterations(map, false)` and
  `region_set_use_async_iterations(region, false)`, or the result depends on how busy the computer is.
- Search when something changed or a few times each second, not in every frame. Measured on one core of a 2.1 GHz server
  processor: 4.6 ms for 441 places with `on_ground`, `near`, `room` and `unseen_from`.

### The same in 2D

`BcSpot2D` and `BcSearch2D` have the same functions, for games seen from above and from the side. This robot looks for cover in a game from
above:

```gdscript
extends CharacterBody2D


func cover_from(player: Node2D) -> Vector2:
	var search := BcSearch2D.new(self).grid(global_position, 320.0).near(global_position)
	var found := search.room(12.0).unseen_from(player.global_position).best()
	return found.place if found else global_position
```

What differs:

- Distances are in points: the steps of `grid` are 32 at first, and `reachable()` ends at most 16 from the place.
- The way to look at a `BcSpot2D` is its x axis.
- From above, leave out `on_ground()`. `room(12.0)` is a circle with the place in the middle, and `eye_height` is 0.
- From the side, `on_ground()` only looks down, and drops places in a wall, so that each floor of a house can be found. Give
  `room(12.0, 48.0)` a height, then the body stands on the place, and set `eye_height`.
- For the ways of `reachable()` a `TileMapLayer` or `NavigationRegion2D` has to have navigation. They are for walking seen from above, not
  for jumping.

## Characters that move naturally

For most games clips named `idle`, `walk`, `run`, `jump` and `fall` are enough: `BcBody` plays the right one by itself, and
`./bouldercat model --make person` makes a body that has them. See "People and animals" in `docs/models.md`.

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

## Conversations

`BcTalk` reads a conversation from a text file and tells through signals what to show. The file is easy to write:

```talk
# Lines that begin with a # are for you.

== start
if visits(start) > 1
	Joe (tired): You again, {player_name}.
else
	Joe: Good morning, {player_name}!
	set met_joe = true
Joe: Shall I take you across? That is 5 gold.
* Here you are. [if gold >= 5]
	set gold -= 5
	event open_gate
	-> across
* How deep is the water? [once]
	Joe: Deeper than you are tall.
	-> start
* Goodbye. -> end

== across
The boat creaks.
: Joe says: "We are there."
-> end
```

| | |
|---|---|
| `== name` | a place. The first one is where it begins, unless `start()` names another |
| `Who (mood): text` | someone says something. The mood can be left out |
| `text` or `: text` | a text of nobody. With `:` when it has a `:` itself, or begins with a word of this table |
| `* text` | a choice, with what follows it below it. Behind it can be `[if ...]`, `[once]` and `-> name` |
| `-> name`, `-> end` | goes to a place, or ends |
| `if`, `elif`, `else` | with what belongs to it below it, as in GDScript |
| `set name = value` | also `+=` and `-=` |
| `event name 3, "sword"` | tells the game to do something: the signal `happened` |
| `{gold}` | a value in a text |

Conditions know numbers, texts, names, `visits(place)`, `+ - * / %`, comparisons, `and`, `or` and `not`. Nothing is run as code.

```gdscript
extends CanvasLayer
# With a Label "Text", a VBoxContainer "Choices" and a BcTalk "Talk".

@onready var talk: BcTalk = $Talk


func _ready() -> void:
	hide()
	talk.game = owner # Its script has the variables gold and player_name. It can be an autoload too.
	talk.said.connect(func(who: String, text: String, _mood: String) -> void:
		show()
		$Text.text = "%s: %s" % [who, text] if who else text
		clear())
	talk.asked.connect(func(choices: Array[String]) -> void:
		for i in choices.size():
			var button := Button.new()
			button.text = choices[i]
			button.pressed.connect(talk.choose.bind(i))
			$Choices.add_child(button))
	talk.happened.connect(func(what: String, with: Array) -> void: print(what, with))
	talk.ended.connect(hide)


func clear() -> void:
	for button in $Choices.get_children():
		button.queue_free()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_accept"):
		talk.next() # Does nothing while there are choices.
```

`talk.start("res://talks/joe.talk")` begins it.

- A name such as `gold` is a variable of the script of `talk.game`, when it has one by that name. All others are in
  `talk.values`, and count as 0, false or empty until they are set.
- Choices come together with the text before them. `current()` gives what is on the screen, for `agent_state()`.
- `check` finds a `->` that leads nowhere, lines that are never reached, an end without `-> end`, and names that nothing sets.
- To translate, use the texts as keys, with `{gold}` and all. `BcTalk.texts_in(file)` lists them.
- `BcSave` keeps the values, what was seen, and where the conversation is.

## Quests

`BcQuests` reads what the player has to do from a text file. The game tells what happens, and this counts, goes on to the next step and
gives what was promised.

```quests
== lost_cat: The lost cat
when met_joe
Joe misses his cat, {player_name}.
* Look around the mill: reach mill
then
There are tracks, down to the river.
* Catch fish: catch fish 3
* Find wood for a fire: have wood 5
* Save some gold [optional]: if gold >= 100
then
take wood 5
set gold += 10
event open_gate
```

| | |
|---|---|
| `== name: Title` | a quest |
| `when met_joe` | begins it by itself as soon as this is true. Without it: `begin("lost_cat")`, a line `begin lost_cat` in another quest, or `event begin_quest "lost_cat"` in a conversation |
| `fails if cat_gone` | ends it without a reward |
| `* text: catch fish 3` | a goal: `tell("catch", "fish")`, three times. Also `catch fish`, `catch 3` or just `catch` |
| `* text: have wood 5` | a goal: so many in the `BcInventory` |
| `* text: if gold >= 100` | a goal: this is true. Conditions are those of a conversation |
| `[optional]` | behind the text of a goal: the quest goes on without it |
| `then` | the next step comes when all goals above it are reached |
| `set`, `event`, `begin`, `give key 1`, `take key 1` | happens when the step begins. After the last `then` it is the reward |
| anything else, or `: text` | what the player reads. The step has its own |

```gdscript
extends CanvasLayer
# With a Label "Text" and a BcQuests "Quests". Its file, talk and inventory are set in the scene.

@onready var quests: BcQuests = $Quests


func _ready() -> void:
	for told: Signal in [quests.began, quests.went_on, quests.finished, quests.failed]:
		told.connect(func(_quest: String) -> void: show_all())
	quests.happened.connect(func(what: String, with: Array) -> void: print(what, with))


func show_all() -> void:
	$Text.text = ""
	for quest in quests.list():
		$Text.text += quest.title + "\n"
		for goal: Dictionary in quest.goals:
			$Text.text += "%s %s %d/%d\n" % ["+" if goal.done else "-", goal.text, goal.now, goal.of]


func _on_fish_caught() -> void:
	quests.tell("catch", "fish")


func _on_mill_body_entered(_body: Node3D) -> void:
	quests.tell("reach", "mill")
```

- With `talk` a conversation knows how far a quest is: `if quest_lost_cat == "done"`. It is `"open"`, `"done"` or `"failed"`. What a
  conversation tells with `event` counts for goals too.
- `about(quest)` is all there is to show, `list("done")` what is over, `state_of(quest)` one word. Put `list()` in `agent_state()`.
- `check` finds goals that can't be reached because no script, scene or conversation ever tells them, and quests that never begin.
- `BcSave` keeps it by itself. `texts_in(file)` gives all texts for a translation.

## A camera that follows

`BcCamera2D` and `BcCamera3D` are a `Camera2D` and `Camera3D` with a script. Put one below the character, and it follows it.

```
[ext_resource type="Script" path="res://addons/bouldercat/camera_3d.gd" id="3"]

[node name="Camera" type="Camera3D" parent="Player"]
script = ExtResource("3")
distance = 6.0
pitch = -15.0
```

| | |
|---|---|
| `smooth` | about so many seconds it stays behind. 0 turns it off |
| `ahead` | it looks where the character will be in so many seconds. Good for fast games: more than `smooth` |
| `shake(strength)` | 0.2 for a light hit, 1 for an explosion nearby. `shake_size` or `shake_angle` is how far, `shake_seconds` how long |
| `walls` | in 3D: the physics layers it doesn't go through. 0 turns it off. The character itself never counts |
| `yaw`, `pitch`, `distance`, `height` | in 3D: from where it looks. Change `yaw` and `pitch` with the mouse |
| `turn_behind` | in 3D: it turns to where the character goes, as behind a car |
| `target` | something else than the parent. It glides there when you change it |
| `snap()` | goes there at once, after a jump to another place |

- It moves the same at every frame rate.
- In 2D it stays within `limit_left` and the others, and keeps the place beside the character that you gave it.
- `BcShake.amount` makes all shaking less, down to 0. Some players get sick from it, so put it in the settings of your game.
- Thin things such as tree trunks make it jump forward for a moment. Give them a physics layer that isn't in `walls`.

## Carrying things

`BcInventory` is a node with slots and stacks: a bag, a chest, a shop. It counts, and your game decides how it looks.

```gdscript
extends CharacterBody2D

@onready var bag: BcInventory = $Bag


func pick_up(item: StringName, how_many: int) -> int:
	return bag.add(item, how_many) # What did not fit, so 0 when all of it did.


func make_sword() -> void:
	if not bag.trade({&"wood": 2, &"iron": 3}, {&"sword": 1}):
		print("Not enough, or no room for a sword.")
```

| Function | What it does |
|---|---|
| `add(item, 3)` | fills stacks of the same item, then empty slots. Gives how many did **not** fit |
| `remove(item, 3)`, `trade(give, receive)` | everything or nothing. `false`: nothing changed |
| `take(slot, 1)` | takes out of one slot, to use or to drop. Without a number the whole stack |
| `move(from, to, 5, chest)` | what dragging does. Onto the same item it fills the stack, onto something else they change places. The last two can be left out: the whole stack, in the same bag |
| `send(slot, chest)` | as much as fits, to wherever there is room |
| `slot(2)`, `count(item)`, `has(item, 3)`, `room_for(item)` | look and change nothing. A slot is `{"item": &"wood", "count": 3}`, or `{}` |
| `sort()`, `clear()` | |

- In the scene: `size`, `stack`, `stacks = {"sword": 1}` for items with another number, `start` for what is in it at first, and
  `most_weight` with `weights`.
- An item with something of its own: `add(&"sword", 1, {"wear": 0.4})`. It is in `slot(2).data`, and only goes on a stack with the same.
- A slot for one kind of thing: `bag.allows = func(slot: int, item: StringName) -> bool: return slot != 0 or item == &"helmet"`.
- `changed(slots)` comes once for each call that changed something. `BcSave` keeps it all by itself.

This shows a bag on a `GridContainer`, and the player can drag, also to another one:

```gdscript
extends GridContainer

@export var bag: BcInventory


func _ready() -> void:
	for i in bag.size:
		var button := Button.new()
		button.custom_minimum_size = Vector2(72, 72)
		button.set_drag_forwarding(_lift.bind(i), _can_drop, _drop.bind(i))
		add_child(button)
	bag.changed.connect(_show)
	_show(range(bag.size))


func _show(slots: PackedInt32Array) -> void:
	for i in slots:
		var slot := bag.slot(i)
		(get_child(i) as Button).text = "%s\n%d" % [slot.item, slot.count] if slot else ""


func _lift(_at: Vector2, i: int) -> Variant:
	if bag.slot(i).is_empty():
		return null
	return {"bag": bag, "slot": i}


func _can_drop(_at: Vector2, what: Variant) -> bool:
	return what is Dictionary and "bag" in what


func _drop(_at: Vector2, what: Variant, i: int) -> void:
	(what.bag as BcInventory).move(what.slot, i, -1, bag)
```

## Saving and loading a game

`BcSave` keeps a whole game in one file and brings it back. It needs no node.

```gdscript
extends CharacterBody2D

var health := 10


# These names are properties of the node, so they are set again by themselves.
func save_state() -> Dictionary:
	return {"position": position, "velocity": velocity, "health": health}
```

Then anywhere, such as in a menu:

```gdscript
extends Control


func _on_save_pressed() -> void:
	BcSave.save_game("slot1", {"place": "The old mill"})


func _on_continue_pressed() -> void:
	if BcSave.load_game("slot1") != OK:
		$Message.text = "This game can't be loaded."
```

`load_game()` opens the scene that was saved, at the end of the frame. Then:

| | |
|---|---|
| A node with `save_state()` | gets its state back, also in an autoload. This is right after `_ready()` |
| A node of the scene file that was taken away, such as a coin | is gone again. It needs no function for that |
| A node with `save_state()` that was made during the game | is made again from its scene or script |
| The blocks of `addons/bouldercat` | are as they were: cut trees, dug caves, water, weather, broken walls, effects, crowds, cells |
| Everything else | is as it is at the start of the scene |

- Whatever a script makes and can disappear needs `save_state()` in its topmost node, even if that gives only `{}`.
- Make what the game starts with in `_ready()` itself, not a moment later. Give a node that holds others a name.
- When setting properties isn't enough, write `load_state(state: Dictionary)` too. It gets what `save_state()` gave.
- Only data can be saved: numbers, texts, vectors, lists. For another node, save `BcSave.path_of(target)`, and in
  `load_state()` use `BcSave.node_at(state.target)`, which can be null. Both work only in these two functions.
- To let chance go the same way after loading, keep the `state` of your `RandomNumberGenerator`.
- `slots()` lists what can be loaded, the newest first, with the time and what you gave as second argument. `remove(slot)`
  removes one.
- A new file takes the place of the last one only when it is whole. The one before it is kept, and used when the last one is
  broken. A file of somebody else can't run anything: it holds no code, and names only scenes and scripts of your game.
- The files are in `user://saves`, as text with a line for each node, so you can read what was saved. When a new version of
  your game needs something else in them, raise `BcSave.version` and change old ones in `BcSave.upgrade`.

A test, in which `t.tree.current_scene` is the scene that is open now:

```gdscript
func test_health_is_kept(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	main.get_node("Player").health = 40
	BcSave.save_game("test")
	t.eq(BcSave.load_game("test"), OK)
	await t.tree.scene_changed
	t.eq(t.tree.current_scene.get_node("Player").health, 40)
```
