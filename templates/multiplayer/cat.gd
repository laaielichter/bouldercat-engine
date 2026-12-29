class_name Cat
extends CharacterBody3D
## A cat that runs, jumps and pounces, moved by a player anywhere in the world or by a bot. How it looks is in cat_looks.gd.

const SPEED := 6.5
const JUMP := 8.6 # 1.5 meters high.
const GRAVITY := 24.0
const POUNCE := 15.0
const POUNCE_SECONDS := 0.17
const REST := 1.1 # Seconds from one pounce to the next.
const ROOM := 0.95 # Two cats are at least so far apart.
const SWIMS := 1.6

# All that net_step() changes and needs again. These are the values of Sync.
var pounce := 0.0 # Seconds that the pounce still lasts.
var rest := 0.0 # Seconds until the next one.
var dizzy := 0.0 # Seconds that it can't do anything, after a bump.
var air := 0.0 # Seconds since it stood on something.
var wet := false # It fell in the sea, and is out until the next round.

var number := 0
var bot := Bot.new()

@onready var game: Game = $".."
@onready var sync: BcSync = $Sync


func net_input() -> Dictionary:
	return {"way": game.hud.way(), "jump": Input.is_action_pressed("jump"), "pounce": Input.is_action_pressed("pounce")}


# In the game of the player at once, and on the server a moment later. So nothing but `input` may tell what the player wants.
func net_step(input: Dictionary, delta: float) -> void:
	var way: Vector2 = input.way.limit_length(1.0) if game.has_begun() else Vector2.ZERO
	pounce = maxf(pounce - delta, 0.0)
	rest = maxf(rest - delta, 0.0)
	dizzy = maxf(dizzy - delta, 0.0)
	air = 0.0 if is_on_floor() else air + delta
	if wet:
		_swim(way, delta)
		return
	var flat := Vector2(velocity.x, velocity.z)
	if pounce > 0.0:
		flat = ahead() * POUNCE
	else:
		var grip := (18.0 if is_on_floor() else 4.0) if dizzy > 0.0 else (55.0 if is_on_floor() else 24.0)
		flat = flat.move_toward(way * SPEED if dizzy <= 0.0 else Vector2.ZERO, grip * delta)
	if dizzy <= 0.0 and pounce <= 0.0:
		if way:
			rotation.y = rotate_toward(rotation.y, atan2(-way.x, -way.y), 14.0 * delta)
		if input.jump and air < 0.1: # A little late is fine.
			velocity.y = JUMP
			air = 1.0
		elif not input.jump and air < 1.0 and velocity.y > 4.0: # A short press is a small jump.
			velocity.y = 4.0
		if input.pounce and rest <= 0.0 and game.has_begun():
			pounce = POUNCE_SECONDS
			rest = REST
			velocity.y = maxf(velocity.y, 1.5)
			if way:
				rotation.y = atan2(-way.x, -way.y)
	velocity = Vector3(flat.x, velocity.y - GRAVITY * delta, flat.y)
	_meet_others()
	move_and_slide()
	if position.y < 0.0:
		wet = true
		velocity = Vector3.ZERO


## The way it looks.
func ahead() -> Vector2:
	return Vector2(-sin(rotation.y), -cos(rotation.y))


## Only on the server: somebody pounced on it. Its own player hears of it a moment later, and Sync makes that smooth.
func bump(way: Vector2, strength: float) -> void:
	velocity = Vector3(way.x * strength, 5.5, way.y * strength)
	dizzy = 0.6
	pounce = 0.0
	air = 1.0


# Cats don't stand in each other. Where the others are is asked with seen_by(), because on the server they are further already
# than this player could see.
func _meet_others() -> void:
	for other in game.cats:
		if other == self or other.wet:
			continue
		var seen: Vector3 = other.sync.seen_by(sync.player).position
		var apart := Vector2(position.x - seen.x, position.z - seen.z)
		var far := apart.length()
		if absf(position.y - seen.y) > 1.1 or far > ROOM + 0.25 or far < 0.001:
			continue
		apart /= far
		if pounce > 0.0 and apart.dot(ahead()) < -0.3:
			pounce = 0.0
			velocity = Vector3(apart.x * 3.0, 3.0, apart.y * 3.0)
			if multiplayer.is_server(): # What happens to somebody else is only for the server to say.
				other.bump(-apart, game.strength())
				game.bumped(other, self)
		elif far < ROOM:
			velocity += Vector3(apart.x, 0.0, apart.y) * (ROOM - far) * 8.0


# It floats until the next round, and can paddle around to watch.
func _swim(way: Vector2, delta: float) -> void:
	velocity = velocity.move_toward(Vector3(way.x, 0.0, way.y) * SWIMS, 3.0 * delta)
	if way:
		rotation.y = rotate_toward(rotation.y, atan2(-way.x, -way.y), 3.0 * delta)
	var out := Vector2(position.x, position.z)
	if out.length() < Game.SHORE: # Away from the columns.
		out = (out if out else Vector2.RIGHT).normalized() * move_toward(out.length(), Game.SHORE, 4.0 * delta)
	elif out.length() > Game.SHORE + 6.0:
		out = out.normalized() * (Game.SHORE + 6.0)
	position = Vector3(out.x + velocity.x * delta, move_toward(position.y, 0.0, 6.0 * delta), out.y + velocity.z * delta)


func _physics_process(delta: float) -> void:
	if sync.player == 0 and multiplayer.is_server():
		net_step(bot.think(self, delta), delta)


## On the server, for a new round.
func begin(place: Vector3, turn: float) -> void:
	position = place
	rotation.y = turn
	velocity = Vector3.ZERO
	pounce = 0.0
	rest = 0.0
	dizzy = 0.0
	air = 1.0
	wet = false
	sync.leap()
