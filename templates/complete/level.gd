extends Node2D
## The game itself: take all stars and stay away from the saws. Only an example, so put your own game in its place.

const AREA := Rect2(0, 0, 960, 540)
const STARS := 10
const HIT_AGAIN := 1.0 # Seconds in which a saw can't hit once more.

@export var star_scene: PackedScene

var stars := 0
var hits := 0
var seconds := 0.0
var finished := false

var _bot: Bot
var _safe := 0.0
var _reward := 0.0

@onready var player: CharacterBody2D = $Player
@onready var camera: BcCamera2D = $Player/Camera
@onready var walls: StaticBody2D = $Walls
@onready var things: Node2D = $Things
@onready var saws: Node2D = $Saws
@onready var score: Label = $Hud/Score
@onready var ending: Control = $Ending/Page


func _ready() -> void:
	add_to_group("agent")
	ending.hide()
	$Ending/Page/Rows/Again.pressed.connect(func() -> void: _leave_to(scene_file_path))
	$Ending/Page/Rows/Menu.pressed.connect(func() -> void: _leave_to("res://menu.tscn"))
	for saw: Area2D in saws.get_children():
		saw.body_entered.connect(_on_saw_touched)
	_begin()


func _begin() -> void:
	stars = 0
	hits = 0
	seconds = 0.0
	finished = false
	_reward = 0.0
	player.position = Vector2(90, 90)
	player.velocity = Vector2.ZERO
	camera.snap()
	for star in things.get_children():
		things.remove_child(star)
		star.queue_free()
	for i in STARS:
		var star: Area2D = star_scene.instantiate()
		star.position = _free_place()
		star.body_entered.connect(_on_star_touched.bind(star))
		things.add_child(star)
	_show_score()


# Not in a wall, not at the start, and not next to another star.
func _free_place() -> Vector2:
	var place := AREA.get_center()
	for attempt in 100:
		place = Vector2(randf_range(40, AREA.end.x - 40), randf_range(40, AREA.end.y - 40))
		var blocked := place.distance_to(player.position) < 120.0
		for shape: CollisionShape2D in walls.get_children():
			blocked = blocked or Rect2(shape.position - shape.shape.size / 2.0, shape.shape.size).grow(22.0).has_point(place)
		for star: Node2D in things.get_children():
			blocked = blocked or star.position.distance_to(place) < 60.0
		if not blocked:
			break
	return place


func _physics_process(delta: float) -> void:
	if finished:
		return
	var whole := int(seconds)
	seconds += delta
	_safe = maxf(0.0, _safe - delta)
	player.modulate.a = 0.5 if _safe > 0.0 else 1.0
	if int(seconds) != whole:
		_show_score()


func _on_star_touched(body: Node2D, star: Area2D) -> void:
	if body != player or star.is_queued_for_deletion():
		return
	star.queue_free()
	stars += 1
	_reward += 1.0
	Sounds.play("star")
	_show_score()
	if stars == STARS:
		_finish()


func _on_saw_touched(body: Node2D) -> void:
	if body != player or _safe > 0.0 or finished:
		return
	_safe = HIT_AGAIN
	hits += 1
	_reward -= 1.0
	player.velocity = -player.velocity.normalized() * 400.0
	camera.shake(0.6)
	Sounds.play("hit")
	_show_score()


func _finish() -> void:
	finished = true
	_reward += 5.0
	BcSave.remove("game") # There is nothing to go on with.
	get_tree().paused = true
	Sounds.play("finish")
	$Ending/Page/Rows/Result.text = tr("%s, and hit %d times") % [_time(), hits]
	ending.show()
	$Ending/Page/Rows/Again.grab_focus()


func _leave_to(scene: String) -> void:
	get_tree().paused = false
	get_tree().change_scene_to_file(scene)


func _show_score() -> void:
	score.text = tr("Stars %d / %d   Hits %d   %s") % [stars, STARS, hits, _time()]


func _time() -> String:
	return "%d:%02d" % [floori(seconds / 60.0), int(seconds) % 60]


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_show_score()
	elif what == NOTIFICATION_WM_CLOSE_REQUEST and not finished:
		BcSave.save_game("game")


func _draw() -> void:
	draw_rect(AREA, Color("1c2136"))
	for x in range(0, int(AREA.size.x), 60):
		for y in range(0, int(AREA.size.y), 60):
			if posmod(roundi((x + y) / 60.0), 2):
				draw_rect(Rect2(x, y, 60, 60), Color("20263e"))
	for shape: CollisionShape2D in walls.get_children():
		var box := Rect2(shape.position - shape.shape.size / 2.0, shape.shape.size)
		draw_rect(Rect2(box.position + Vector2(0, 6), box.size), Color("141828"))
		draw_rect(box, Color("4a5684"))
		draw_rect(Rect2(box.position, Vector2(box.size.x, 4)), Color("6f7fb8"))


## For BcSave, see docs/gameplay.md. The player, the stars and the saws have a state of their own.
func save_state() -> Dictionary:
	return {"stars": stars, "hits": hits, "seconds": seconds}


func load_state(state: Dictionary) -> void:
	stars = state.stars
	hits = state.hits
	seconds = state.seconds
	_show_score()


func agent_state() -> Dictionary:
	var nearest := Vector2.ZERO
	for star: Node2D in things.get_children():
		var offset := star.position - player.position
		if not star.is_queued_for_deletion() and (nearest == Vector2.ZERO or offset.length() < nearest.length()):
			nearest = offset
	return {"player": player.position, "nearest_star": nearest, "stars": stars, "hits": hits, "paused": get_tree().paused}


func agent_reward() -> float:
	var reward := _reward
	_reward = 0.0
	return reward


func agent_done() -> bool:
	return finished


func agent_reset(_seed: int) -> void:
	get_tree().paused = false
	ending.hide()
	$Pause.hide()
	_begin()


func agent_rules() -> Dictionary:
	return {
		"the player stays in the field": AREA.has_point(player.position),
		"no more stars than there are": stars <= STARS,
	}


## What a player would hold now. With this the game can play itself: docs/playing.md.
func agent_play() -> Dictionary:
	if _bot == null:
		var boxes: Array[Rect2] = []
		for shape: CollisionShape2D in walls.get_children():
			boxes.append(Rect2(shape.position - shape.shape.size / 2.0, shape.shape.size))
		_bot = Bot.new(AREA, boxes, 14.0)
	var places: Array[Vector2] = []
	for saw: Node2D in saws.get_children():
		places.append(saw.position)
	return _bot.play(player.position, player.position + agent_state().nearest_star, places)
