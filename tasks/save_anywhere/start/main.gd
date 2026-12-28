extends Node2D
## Enemies come from above. The player shoots them. Three more come with every wave.

const Enemy := preload("enemy.gd")

var random := RandomNumberGenerator.new()
var score := 0
var combo := 0
var wave := 0
var lives := 5

@onready var player: Node2D = $Player


func _ready() -> void:
	add_to_group("agent")
	random.seed = 20260704
	$Spawn.timeout.connect(_spawn)
	$Combo.timeout.connect(func() -> void: combo = 0)
	_waves()


func _waves() -> void:
	while true:
		await get_tree().create_timer(4.0, true, true).timeout
		wave += 1
		for i in 3:
			_spawn()
			await get_tree().create_timer(0.3, true, true).timeout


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
