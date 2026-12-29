class_name Game
extends Node3D
## Last Dry Cat: eight cats on an island that sinks. Push the others in the sea, and stay dry yourself.
##
## The server decides: which tile sinks, who is pushed, who has won. Somebody who plays alone is the server too, so there is one
## way in which it all goes. A cat without a player is a bot. How the cats move without waiting for the server is in cat.gd.

const PORT := 7777
const SHORE := 16.5 # Meters from the middle, where who fell in floats around.
const READY := 170 # Ticks from the beginning of a round until the cats may move.
const CHEERS := 270 # Ticks from the end of a round until the next one.
const FEW := 60 # So many ticks before the first tile sinks.
const HOURS := [9.6, 17.4, 19.2, 12.5, 21.6] # The time of day in each round.

# What the server tells everybody. It tells all of it, each time that something changes, so nobody can have missed a part.
var round_number := 0
var starts_at := 0 # The tick from which the cats may move.
var ends_at := 0 # After the round: the tick in which the next one begins. 0: it goes on.
var winner := -1
var wins := PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0])
# And in the same way: the `player` of each cat, and `sinks` and `rose_at` of the island.

var cats: Array[Cat] = []
var _next_sink := 0
var _last_dry := 0
var _pushed := {} # On the server, of each cat: who pushed it, and in which tick.
var _was_wet: Array[bool] = []
var _cheered := -1
var _reward := 0.0
var _random := RandomNumberGenerator.new()

@onready var island: Island = $Island
@onready var water: BcWater = $Water
@onready var sky: BcSky = $Sky
@onready var camera: BcCamera3D = $Camera
@onready var focus: Node3D = $Focus
@onready var effects: Effects = $Effects
@onready var sounds: Sounds = $Sounds
@onready var hud: Hud = $Hud/Screen


func _ready() -> void:
	add_to_group("agent")
	_random.seed = randi()
	water.material.set_shader_parameter(&"shallow_color", Color(0.12, 0.62, 0.6))
	water.material.set_shader_parameter(&"deep_color", Color(0.01, 0.13, 0.24))
	for number in CatLooks.CATS.size():
		var cat: Cat = preload("res://cat.tscn").instantiate()
		cat.name = CatLooks.CATS[number][0] # The same name in every game, so that what is told of it arrives.
		cat.number = number
		cats.append(cat)
		_was_wet.append(false)
		add_child(cat)
	multiplayer.peer_connected.connect(_on_came)
	multiplayer.peer_disconnected.connect(_on_left)
	BcNet.it.ended.connect(_on_ended)
	_begin_round()
	if BcNet.it.from_command_line():
		hud.close_menu()
		if "--host" in OS.get_cmdline_user_args():
			play()


## You take the place of a bot, and a new round begins.
func play() -> void:
	if not multiplayer.is_server(): # It was still looking for a game to join.
		leave()
	if not my_cat():
		cats[0].sync.player = 1
	wins.fill(0)
	round_number = 0
	_begin_round()


func host() -> bool:
	return BcNet.it.host(PORT, cats.size() - 1) == OK


## Goes on alone, with bots for the others.
func leave() -> void:
	BcNet.it.leave()
	_go_on_alone()


## The cat of the player at this computer, or null.
func my_cat() -> Cat:
	for cat in cats:
		if cat.sync.is_mine():
			return cat
	return null


## For cat.gd. It asks the tick and not what the server last said, so that a player who is far away begins at the same moment.
func has_begun() -> bool:
	return BcNet.it.tick >= starts_at


## How far somebody flies who is pushed. More when there is less island.
func strength() -> float:
	return lerpf(9.0, 14.0, _gone())


#region who plays

func _on_came(id: int) -> void:
	if not multiplayer.is_server():
		return
	# The place of a bot, if possible one that is still dry.
	var free := cats.filter(func(cat: Cat) -> bool: return cat.sync.player == 0)
	free.sort_custom(func(a: Cat, b: Cat) -> bool: return not a.wet and b.wet)
	if free:
		free[0].sync.player = id
	_tell()


func _on_left(id: int) -> void:
	if multiplayer.is_server():
		for cat in cats:
			if cat.sync.player == id:
				cat.sync.player = 0
		_tell()


# The server is gone.
func _on_ended(why: String) -> void:
	_go_on_alone()
	why = "You play alone now: %s" % why
	if hud.is_menu() or not my_cat():
		hud.open_menu()
		hud.hint.text = why
	else:
		hud.say(why, 3.0)


func _go_on_alone() -> void:
	for cat in cats:
		cat.sync.player = 1 if cat.sync.player == BcNet.it.was else 0

#endregion
#region the server

func _begin_round() -> void:
	round_number += 1
	starts_at = BcNet.it.tick + READY
	ends_at = 0
	winner = -1
	_pushed.clear()
	_next_sink = starts_at + FEW
	island.sinks.fill(Island.NEVER)
	island.rose_at = BcNet.it.tick
	for cat in cats: # In a circle, falling from above while the island comes up.
		var way := (cat.number + 0.5) * TAU / cats.size()
		cat.begin(Vector3(sin(way) * 7.2, Island.TOP + 13.0, cos(way) * 7.2), way)
	_tell()


func _lead() -> void:
	var now := BcNet.it.tick
	if ends_at:
		if now >= ends_at:
			_begin_round()
		return
	if now >= _next_sink:
		_sink_one()
	var dry := cats.filter(func(cat: Cat) -> bool: return not cat.wet)
	if dry.size() > 1:
		_last_dry = dry[0].number
		return
	winner = dry[0].number if dry else _last_dry
	wins[winner] += 1
	ends_at = now + CHEERS
	for tile in island.sinks.size(): # Nothing sinks anymore, so that the winner has somewhere to stand.
		if island.sinks[tile] > now:
			island.sinks[tile] = Island.NEVER
	_tell()


# First those on the outside, mostly. It goes faster and faster, and very fast when only bots are left to watch.
func _sink_one() -> void:
	var left := []
	var weights := PackedFloat32Array()
	for tile in island.places.size():
		if island.sinks[tile] == Island.NEVER:
			left.append(tile)
			weights.append(pow(1.0 + Vector2(island.places[tile].x, island.places[tile].z).length(), 2.5))
	if left.is_empty():
		return
	var tile: int = left[_random.rand_weighted(weights)]
	island.sinks[tile] = BcNet.it.tick + Island.SHAKES
	var watched := cats.any(func(cat: Cat) -> bool: return cat.sync.player != 0 and not cat.wet)
	_next_sink = BcNet.it.tick + (roundi(lerpf(42.0, 15.0, _gone())) if watched or hud.is_menu() else 6)
	_tell()


func _gone() -> float:
	var gone := 0
	for tick in island.sinks:
		if tick != Island.NEVER:
			gone += 1
	return float(gone) / island.sinks.size()


## For cat.gd, on the server.
func bumped(cat: Cat, by: Cat) -> void:
	_pushed[cat.number] = [by.number, BcNet.it.tick]
	_show_bump.rpc(cat.position + Vector3.UP * 0.6)
	if by.sync.is_mine():
		_reward += 0.1


func _tell() -> void:
	_hear.rpc({"round": round_number, "starts_at": starts_at, "ends_at": ends_at, "winner": winner, "wins": wins,
		"players": cats.map(func(cat: Cat) -> int: return cat.sync.player), "sinks": island.sinks, "rose_at": island.rose_at})

#endregion
#region everybody

@rpc("authority", "call_remote", "reliable")
func _hear(all: Dictionary) -> void:
	round_number = all.round
	starts_at = all.starts_at
	ends_at = all.ends_at
	winner = all.winner
	wins = all.wins
	for cat in cats:
		cat.sync.player = all.players[cat.number]
	island.sinks = all.sinks
	island.rose_at = all.rose_at


@rpc("authority", "call_local", "unreliable")
func _show_bump(place: Vector3) -> void:
	effects.bump(place)
	sounds.play_at("bump", place)
	camera.shake(clampf(0.5 - place.distance_to(focus.position) * 0.03, 0.0, 0.4))


@rpc("authority", "call_local", "reliable")
func _show_fall(who: int, by: int) -> void:
	hud.tell("%s fell in" % name_of(who) if by < 0 else "%s pushed %s in" % [name_of(by), name_of(who)])


func name_of(number: int) -> String:
	return "You" if cats[number].sync.is_mine() else str(CatLooks.CATS[number][0])


func _physics_process(_delta: float) -> void:
	if multiplayer.is_server():
		_lead()
	var mine := my_cat()
	for cat in cats:
		if cat.wet and not _was_wet[cat.number]:
			effects.splash(cat.position)
			sounds.play_at("splash", cat.position)
			if cat == mine:
				_reward -= 1.0
			if multiplayer.is_server():
				var push: Array = _pushed.get(cat.number, [-1, -1000])
				_show_fall.rpc(cat.number, push[0] if push[1] > BcNet.it.tick - 180 else -1)
		_was_wet[cat.number] = cat.wet
	if winner != _cheered:
		_cheered = winner
		if winner >= 0:
			effects.cheer(cats[winner].position)


func _process(delta: float) -> void:
	# The camera stays with your cat, and still shows most of the island.
	var middle := Vector3(0.0, Island.TOP, 0.8)
	var mine := my_cat()
	var to := middle
	if winner >= 0:
		to = cats[winner].position.lerp(middle, 0.15)
	elif mine:
		to = middle.lerp(Vector3(mine.position.x, middle.y, mine.position.z), 0.3 if mine.wet else 0.6)
	sounds.heat = 0.0 if hud.is_menu() else 0.3 + _gone() * 0.7
	focus.position = focus.position.lerp(to, 1.0 - exp(-delta * 3.0))
	camera.distance = lerpf(camera.distance, 10.0 if winner >= 0 else hud.distance(), 1.0 - exp(-delta * 2.0))
	var hour: float = HOURS[(round_number - 1) % HOURS.size()]
	sky.hour = fposmod(sky.hour + wrapf(hour - sky.hour, -12.0, 12.0) * (1.0 - exp(-delta * 1.2)), 24.0)

#endregion
#region agents

## What a player sees, in numbers. Places are in meters from your cat: to the right and to the front (away from the camera).
func agent_state() -> Dictionary:
	var mine := my_cat()
	var place := mine.position if mine else Vector3.ZERO
	var others := []
	for cat in cats:
		if cat != mine:
			others.append({"name": str(cat.name), "right": cat.position.x - place.x, "front": place.z - cat.position.z, "wet": cat.wet, "dizzy": cat.dizzy > 0.0, "bot": cat.sync.player == 0})
	others.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Vector2(a.right, a.front).length() < Vector2(b.right, b.front).length())
	var near := []
	for tile in island.places.size():
		var to := island.places[tile] - place
		if Vector2(to.x, to.z).length() < 4.5 and island.stands(tile):
			near.append({"right": to.x, "front": -to.z, "seconds": minf(island.stands(tile) / 60.0, 99.0)})
	var state := {
		"round": round_number,
		"begun": has_begun(),
		"dry": cats.filter(func(cat: Cat) -> bool: return not cat.wet).size(),
		"winner": str(cats[winner].name) if winner >= 0 else "",
		"wins": wins,
		"players": cats.map(func(cat: Cat) -> int: return cat.sync.player),
		"tiles": _count_tiles(),
		"cats": others,
		"near": near, # The tiles around you, and how long they still stand.
		"places": cats.map(func(cat: Cat) -> Vector3: return cat.position),
	}
	if mine:
		state.you = {"name": str(mine.name), "place": mine.position, "speed": mine.velocity, "on_floor": mine.is_on_floor(), "wet": mine.wet, "dizzy": mine.dizzy, "rest": mine.rest, "stands": minf(island.stands(island.tile_at(mine.position)) / 60.0, 99.0), "corrections": mine.sync.corrections}
	return state


func _count_tiles() -> int:
	var count := 0
	for tile in island.places.size():
		if island.stands(tile):
			count += 1
	return count


## What must be the same for all players after a quiet moment: docs/multiplayer.md.
func agent_same() -> Dictionary:
	return {"round": 0, "winner": 0, "wins": 0, "players": 0}


## What must hold in every frame.
func agent_rules() -> Dictionary:
	var ids := cats.map(func(cat: Cat) -> int: return cat.sync.player).filter(func(id: int) -> bool: return id != 0)
	return {
		"every player has one cat": ids.all(func(id: int) -> bool: return ids.count(id) == 1),
		"cats stay near the island": cats.all(func(cat: Cat) -> bool: return cat.position.is_finite() and Vector2(cat.position.x, cat.position.z).length() < 40.0 and cat.position.y > -3.0),
		"who is out is in the water": cats.all(func(cat: Cat) -> bool: return not cat.wet or cat.position.y < 1.0),
	}


func agent_reward() -> float:
	var reward := _reward
	_reward = 0.0
	return reward

#endregion
