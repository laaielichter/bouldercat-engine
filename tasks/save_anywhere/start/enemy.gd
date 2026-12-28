extends Node2D

const Bullet := preload("bullet.gd")

var kind := "plain"
var speed := 60.0
var health := 1


func _ready() -> void:
	if kind == "swinging":
		var middle := position.x
		var tween := create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS).set_loops().set_trans(Tween.TRANS_SINE)
		tween.tween_property(self, "position:x", middle + 45.0, 0.7)
		tween.tween_property(self, "position:x", middle - 45.0, 0.7)
	elif kind == "shooting":
		var timer := Timer.new()
		timer.process_callback = Timer.TIMER_PROCESS_PHYSICS
		timer.timeout.connect(_shoot)
		add_child(timer)
		timer.start(1.3)


func _physics_process(delta: float) -> void:
	position.y += speed * delta
	var main := $"../.."
	if position.distance_to(main.player.position) < 20.0:
		main.player.hit()
		queue_free()
	elif position.y > 370.0:
		queue_free()


func _shoot() -> void:
	var bullet := Bullet.new()
	bullet.from_enemy = true
	bullet.position = position
	bullet.velocity = position.direction_to($"../..".player.position) * 160.0
	$"../../Bullets".add_child(bullet)


func hit() -> void:
	health -= 1
	if health == 0:
		$"../..".enemy_shot()
		queue_free()


func _draw() -> void:
	draw_circle(Vector2.ZERO, 11.0, {"plain": Color.GRAY, "swinging": Color.SKY_BLUE, "shooting": Color.CRIMSON}[kind])
