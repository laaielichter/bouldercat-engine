extends Node2D
## Enemies come from above. The player shoots them. Three more come with every wave.

const Enemy := preload("enemy.gd")
const Bullet := preload("bullet.gd")
const Last := preload("last.gd")

var random := RandomNumberGenerator.new()
var score := 0
var combo := 0
var wave := 0
var lives := 5
var wave_wait := 4.0
var wave_left := 0 # How many enemies still come in this wave.

@onready var player: Node2D = $Player


func _ready() -> void:
	add_to_group("agent")
	random.seed = 20260704
	$Spawn.timeout.connect(_spawn)
	$Combo.timeout.connect(func() -> void: combo = 0)
	add_child(Last.new())


func count(delta: float) -> void:
	wave_wait -= delta
	if wave_wait > 0.0:
		return
	if wave_left == 0:
		wave += 1
		wave_left = 4
	wave_left -= 1
	if wave_left > 0:
		_spawn()
		wave_wait = 0.3
	else:
		wave_wait = 4.0


func _spawn() -> void:
	var enemy := Enemy.new()
	enemy.kind = ["plain", "swinging", "shooting"][random.randi() % 3]
	enemy.position = Vector2(random.randf_range(60.0, 580.0), -10.0)
	enemy.speed = random.randf_range(40.0, 80.0) + 5.0 * wave
	enemy.health = 1 + random.randi() % 3
	$Enemies.add_child(enemy)


func enemy_shot() -> void:
	combo += 1
	score += 10 * combo
	$Combo.start()


func agent_state() -> Dictionary:
	var enemies := []
	for enemy: Node2D in $Enemies.get_children():
		if not enemy.is_queued_for_deletion():
			enemies.append([enemy.kind, enemy.position, enemy.health])
	var bullets := []
	for bullet: Node2D in $Bullets.get_children():
		if not bullet.is_queued_for_deletion():
			bullets.append([bullet.position, bullet.velocity])
	return {"score": score, "combo": combo, "wave": wave, "lives": lives, "player": player.position, "safe": player.safe, "enemies": enemies, "bullets": bullets}


# As text of Godot itself, because JSON has no whole numbers of 64 bits, such as the state of random.
func save_game() -> String:
	var state := {
		"seed": random.seed, "state": random.state, "score": score, "combo": combo, "wave": wave, "lives": lives, "wave_wait": wave_wait, "wave_left": wave_left,
		"spawn": $Spawn.time_left, "combo_left": $Combo.time_left, "player": [player.position, player.cooldown, player.safe, player.safe_left],
		"enemies": $Enemies.get_children().filter(_alive).map(func(enemy: Node) -> Dictionary: return enemy.save()),
		"bullets": $Bullets.get_children().filter(_alive).map(func(bullet: Node) -> Array: return [bullet.position, bullet.velocity, bullet.from_enemy, bullet.age]),
	}
	return JSON.stringify({"state": var_to_str(state)})


func _alive(node: Node) -> bool:
	return not node.is_queued_for_deletion()


func load_game(text: String) -> void:
	var state: Dictionary = str_to_var(JSON.parse_string(text).state)
	for node in $Enemies.get_children() + $Bullets.get_children():
		node.free()
	random.seed = state.seed
	random.state = state.state
	score = state.score
	combo = state.combo
	wave = state.wave
	lives = state.lives
	wave_wait = state.wave_wait
	wave_left = state.wave_left
	_set_timer($Spawn, state.spawn)
	_set_timer($Combo, state.combo_left)
	player.position = state.player[0]
	player.cooldown = state.player[1]
	player.safe = state.player[2]
	player.safe_left = state.player[3]
	for one: Dictionary in state.enemies:
		var enemy := Enemy.new()
		enemy.restore(one)
		$Enemies.add_child(enemy)
	for one: Array in state.bullets:
		var bullet := Bullet.new()
		bullet.position = one[0]
		bullet.velocity = one[1]
		bullet.from_enemy = one[2]
		bullet.age = one[3]
		$Bullets.add_child(bullet)


static func _set_timer(timer: Timer, left: float) -> void:
	var whole := timer.wait_time
	timer.stop()
	if left > 0.0:
		timer.start(left)
		timer.wait_time = whole
