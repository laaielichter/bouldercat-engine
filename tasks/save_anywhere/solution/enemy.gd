extends Node2D

const Bullet := preload("bullet.gd")

var kind := "plain"
var speed := 60.0
var health := 1
var middle := 0.0
var swinging: Tween
var timer: Timer
var saved := {}


func _ready() -> void:
	if kind == "swinging":
		middle = saved.get("middle", position.x)
		position.x = middle
		swinging = create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS).set_loops().set_trans(Tween.TRANS_SINE)
		swinging.tween_property(self, "position:x", middle + 45.0, 0.7)
		swinging.tween_property(self, "position:x", middle - 45.0, 0.7)
		if saved.get("swung", 0.0) > 0.0:
			swinging.custom_step(saved.swung)
	elif kind == "shooting":
		timer = Timer.new()
		timer.process_callback = Timer.TIMER_PROCESS_PHYSICS
		timer.timeout.connect(_shoot)
		add_child(timer)
		timer.start(saved.get("shot_left", 1.3))
		timer.wait_time = 1.3


func save() -> Dictionary:
	var state := {"kind": kind, "speed": speed, "health": health, "position": position}
	if swinging:
		state.merge({"middle": middle, "swung": swinging.get_total_elapsed_time()})
	if timer:
		state.shot_left = timer.time_left
	return state


func restore(state: Dictionary) -> void:
	saved = state
	kind = state.kind
	speed = state.speed
	health = state.health
	position = state.position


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
