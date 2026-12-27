extends CharacterBody3D

var chasing := false
var to_b := true

@onready var player: Node3D = $"../Player"
@onready var a: Node3D = $"../PointA"
@onready var b: Node3D = $"../PointB"


func _flat(target: Node3D) -> Vector3:
	var way := target.global_position - global_position
	way.y = 0.0
	return way


func _physics_process(delta: float) -> void:
	var distance := _flat(player).length()
	if distance < 5.0:
		chasing = true
	elif distance > 8.0:
		chasing = false
	var way := _flat(player) if chasing else _flat(b if to_b else a)
	var speed := 4.0 if chasing else 3.0
	if chasing and distance < 1.2:
		speed = 0.0
	elif not chasing and way.length() < 0.2:
		to_b = not to_b
	velocity = Vector3(0, velocity.y, 0) + way.normalized() * speed
	velocity.y -= 9.8 * delta
	move_and_slide()
