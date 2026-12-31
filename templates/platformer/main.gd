extends Node2D
## Run, jump, collect coins and reach the flag. The level is text in level.gd, the control is in player.gd.

const AGAIN := 0.6 # Seconds between a fall and a new try.
const SEEN := Rect2i(-5, -6, 17, 13) # The part of the level around the player that `view` shows, in tiles.

@export var coin_scene: PackedScene
@export var enemy_scene: PackedScene

var coins := 0
var falls := 0
var seconds := 0.0
var finished := false

var _all_coins := 0
var _from := Vector2i.ZERO # The cell to begin from: the start, or the last lantern.
var _wait := 0.0
var _furthest := 0.0
var _reward := 0.0
var _finish := Vector2.ZERO
var _bot := Bot.new()

@onready var level: Level = $Level
@onready var player: CharacterBody2D = $Player
@onready var things: Node2D = $Things
@onready var signs: Node2D = $Signs
@onready var sounds: Node = $Sounds
@onready var camera: Camera2D = $Player/Camera
@onready var score: Label = $Hud/Score
@onready var message: Label = $Hud/Message


func _ready() -> void:
	add_to_group("agent")
	camera.limit_left = 0
	camera.limit_right = level.size.x * Level.TILE
	camera.limit_bottom = level.size.y * Level.TILE
	for buttons: Control in [$Hud/Left, $Hud/Right]:
		buttons.visible = DisplayServer.is_touchscreen_available()
	if DisplayServer.is_touchscreen_available():
		message.text = "Run to the flag"
	get_viewport().size_changed.connect(_fit)
	_fit()
	signs.draw.connect(_draw_signs)
	player.jumped.connect(_on_jumped)
	player.landed.connect(_on_landed)
	start()


# On a screen that is taller than wide, such as a phone, everything comes closer and the hills stay at the bottom.
func _fit() -> void:
	var view_size := get_viewport_rect().size
	camera.zoom = Vector2.ONE * clampf(view_size.y / 550.0, 1.0, 1.8)
	var extra := view_size.y / camera.zoom.y - 360.0
	$Far.scroll_offset.y = 250.0 + extra
	$Middle.scroll_offset.y = 290.0 + extra
	$Near.scroll_offset.y = 325.0 + extra
	$Back/Sun.position = Vector2(view_size.x * 0.73, view_size.y - 185.0 * camera.zoom.y)


func start() -> void:
	coins = 0
	falls = 0
	seconds = 0.0
	finished = false
	_reward = 0.0
	_from = level.cells_with("S")[0]
	_finish = level.feet_in(level.cells_with("F")[0])
	_furthest = level.feet_in(_from).x
	for thing in things.get_children():
		things.remove_child(thing)
		thing.queue_free()
	for cell in level.cells_with("o"):
		var coin: Area2D = coin_scene.instantiate()
		coin.position = level.feet_in(cell) - Vector2(0, 8)
		coin.body_entered.connect(_on_coin_touched.bind(coin))
		things.add_child(coin)
	_all_coins = things.get_child_count()
	for cell in level.cells_with("e"):
		var enemy: Enemy = enemy_scene.instantiate()
		enemy.level = level
		enemy.position = level.feet_in(cell)
		things.add_child(enemy)
	_begin()


func _begin() -> void:
	_wait = 0.0
	player.active = true
	player.show()
	player.place_at(level.feet_in(_from))
	camera.reset_smoothing()
	signs.queue_redraw()


func _physics_process(delta: float) -> void:
	if finished:
		if Input.is_action_just_pressed("jump") and _wait > 1.0:
			start()
		_wait += delta
		return
	seconds += delta
	score.text = "Coins %d / %d   %d:%02d" % [coins, _all_coins, floori(seconds / 60.0), int(seconds) % 60]
	message.visible = seconds < 6.0 and falls == 0
	camera.offset.x = lerpf(camera.offset.x, player.velocity.x * 0.3, 1.0 - exp(-2.0 * delta))
	if _wait > 0.0:
		_wait -= delta
		if _wait <= 0.0:
			_begin()
		return
	player.position.x = clampf(player.position.x, 6.0, level.size.x * Level.TILE - 6.0)
	_reward += maxf(0.0, player.position.x - _furthest) * 0.01
	_furthest = maxf(_furthest, player.position.x)
	var cell := level.cell_of(player.position + Vector2(0, 4))
	if level.at(cell) == "C" and _from != cell:
		_from = cell
		signs.queue_redraw()
		sounds.play("lantern")
		_puff(level.feet_in(cell) - Vector2(0, 18), Color("ffd45e"), 14)
	for enemy in things.get_children().filter(func(thing: Node) -> bool: return thing is Enemy and thing.overlaps_body(player)):
		if player.velocity.y > 0.0 and player.position.y < enemy.position.y - 9.0:
			_puff(enemy.position - Vector2(0, 8), Color("7d5ba6"), 16)
			enemy.queue_free()
			player.bounce()
			sounds.play("stomp")
			_reward += 1.0
		else:
			_fall()
			return
	if _touches_spikes() or player.position.y > level.size.y * Level.TILE + 30:
		_fall()
	elif player.position.distance_to(_finish - Vector2(0, 10)) < 14.0:
		finished = true
		_wait = 0.0
		_reward += 10.0
		player.active = false
		message.text = "You made it! %d of %d coins in %d:%02d\nJump to play again" % [coins, _all_coins, floori(seconds / 60.0), int(seconds) % 60]
		message.show()
		sounds.play("finish")
		_puff(_finish - Vector2(0, 30), Color("ffd45e"), 40)


func _touches_spikes() -> bool:
	for side: float in [-3.0, 3.0]: # Less than the cat is wide: a near miss should be a miss.
		var feet := player.position + Vector2(side, 9.0)
		if level.at(level.cell_of(feet)) == "^" and fposmod(feet.y, Level.TILE) > 7.0:
			return true
	return false


func _fall() -> void:
	falls += 1
	_reward -= 1.0
	_wait = AGAIN
	player.active = false
	player.hide()
	player.velocity = Vector2.ZERO
	sounds.play("fall")
	_puff(player.position, Color("ef8a3c"), 24)


func _on_coin_touched(body: Node2D, coin: Area2D) -> void:
	if body != player or not player.visible or coin.is_queued_for_deletion():
		return
	coin.queue_free()
	coins += 1
	_reward += 0.5
	sounds.play("coin")
	_puff(coin.position, Color("ffd45e"), 8)


func _on_jumped() -> void:
	sounds.play("jump")
	_puff(player.position + Vector2(0, 10), Color("ffe3bd"), 5)


func _on_landed(speed: float) -> void:
	if speed > 200.0:
		_puff(player.position + Vector2(0, 10), Color("ffe3bd"), 7)


func _puff(place: Vector2, color: Color, amount: int) -> void:
	var puff := CPUParticles2D.new()
	puff.position = place
	puff.amount = amount
	puff.color = color
	puff.one_shot = true
	puff.explosiveness = 0.95
	puff.lifetime = 0.5
	puff.spread = 180.0
	puff.gravity = Vector2(0, 160)
	puff.initial_velocity_min = 20.0
	puff.initial_velocity_max = 30.0 + amount * 3.0
	puff.scale_amount_min = 1.0
	puff.scale_amount_max = 3.0
	puff.use_fixed_seed = true
	puff.seed = amount
	puff.finished.connect(puff.queue_free)
	add_child(puff)
	puff.emitting = true


# The lanterns and the flag.
func _draw_signs() -> void:
	var wood := Color("8a5a3a")
	for cell in level.cells_with("C"):
		var feet := level.feet_in(cell)
		var burns := cell == _from
		signs.draw_rect(Rect2(feet + Vector2(-1.5, -26), Vector2(3, 26)), wood)
		if burns:
			for ring in 4:
				signs.draw_circle(feet + Vector2(0, -28), 28.0 - ring * 6.0, Color(1.0, 0.75, 0.3, 0.09))
		signs.draw_rect(Rect2(feet + Vector2(-5, -34), Vector2(10, 11)), Color("2a1f3d"))
		signs.draw_rect(Rect2(feet + Vector2(-3, -32), Vector2(6, 7)), Color("ffd45e") if burns else Color("5a4a72"))
	signs.draw_rect(Rect2(_finish + Vector2(-1.5, -48), Vector2(3, 48)), Color("cfd3e6"))
	signs.draw_colored_polygon([_finish + Vector2(1.5, -47), _finish + Vector2(26, -40), _finish + Vector2(1.5, -31)], Color("e0566f"))
	signs.draw_circle(_finish + Vector2(0, -49), 3.0, Color("ffd45e"), true, -1.0, true)


## The level around the player as text: @ the player, e an enemy, and further the signs of level.gd. Coins that were taken are gone.
func view() -> PackedStringArray:
	var here := level.cell_of(player.position)
	var there := {here: "@"}
	for thing: Node2D in things.get_children():
		if not thing.is_queued_for_deletion():
			var cell := level.cell_of(thing.position - Vector2(0, 4))
			if cell != here:
				there[cell] = "e" if thing is Enemy else "o"
	var lines := PackedStringArray()
	for y in range(here.y + SEEN.position.y, here.y + SEEN.end.y):
		var line := ""
		for x in range(here.x + SEEN.position.x, here.x + SEEN.end.x):
			var cell := Vector2i(x, y)
			var sign_ := level.at(cell)
			line += there.get(cell, "." if sign_ in ["o", "e", "S"] else sign_)
		lines.append(line)
	return lines


## For BcSave, see docs/gameplay.md. Coins and enemies have a state of their own.
func save_state() -> Dictionary:
	return {"coins": coins, "falls": falls, "seconds": seconds, "from": _from, "falling": _wait > 0.0, "player": player.position}


func load_state(state: Dictionary) -> void:
	coins = state.coins
	falls = state.falls
	seconds = state.seconds
	_from = state.from
	_begin()
	if not state.falling:
		player.position = state.player
	_furthest = player.position.x
	camera.reset_smoothing()


func agent_state() -> Dictionary:
	return {
		"player": player.position,
		"velocity": player.velocity,
		"on_floor": player.is_on_floor(),
		"to_finish": _finish - player.position,
		"coins": coins,
		"falls": falls,
		"view": view(),
	}


func agent_reward() -> float:
	var reward := _reward
	_reward = 0.0
	return reward


func agent_done() -> bool:
	return finished


func agent_reset(_seed: int) -> void:
	start()


## What a player would hold now. With this the game can play itself: docs/playing.md.
func agent_play() -> Array:
	return _bot.play(agent_state())


## Asked in every frame while testing; see docs/testing.md.
func agent_rules() -> Dictionary:
	return {
		"the player is never inside the ground": level.at(level.cell_of(player.position)) != "#",
		"no more coins than there are": coins <= _all_coins,
		"the player stays between the walls": player.position.x > 0.0 and player.position.x < level.size.x * Level.TILE,
	}
