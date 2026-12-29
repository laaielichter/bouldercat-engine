class_name Hills
extends RefCounted
## The ground, as a formula. The same number gives the same hills, so an agent and a person can play the same course.

var a := 0.0
var b := 0.0
var c := 0.0


func _init(number: int) -> void:
	var random := RandomNumberGenerator.new()
	random.seed = number
	a = random.randf_range(0.0, TAU)
	b = random.randf_range(0.0, TAU)
	c = random.randf_range(0.0, TAU)


## How high the ground is at x. Down is larger, as everywhere in 2D.
func y(x: float) -> float:
	var grown := smoothstep(-100.0, 1500.0, x) * (1.0 + 0.35 * smoothstep(5000.0, 40000.0, x))
	var small := 78.0 * sin(x / 125.0 + a) * (0.72 + 0.28 * sin(x / 610.0 + b))
	return 0.07 * x + 90.0 * smoothstep(-300.0, 400.0, x) + grown * (small + 60.0 * sin(x / 290.0 + c))


func slope(x: float) -> float:
	return (y(x + 1.0) - y(x - 1.0)) / 2.0


## The direction along the ground, to the right.
func along(x: float) -> Vector2:
	return Vector2(1.0, slope(x)).normalized()
