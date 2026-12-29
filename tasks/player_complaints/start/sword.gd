extends Node2D

const REACH := 40.0
const WIDTH := 0.5 # The cosine of half the corner.
const REST := 0.4

var _rest := 0.0


func _physics_process(delta: float) -> void:
	_rest -= delta
	visible = _rest > REST - 0.15


func strike(from: Vector2, way: Vector2) -> void:
	if _rest > 0.001:
		return
	_rest = REST
	rotation = way.angle()
	for slime: Node2D in get_tree().get_nodes_in_group("slimes"):
		var to := slime.position - from
		if to.length() <= REACH and to.normalized().dot(way) >= WIDTH:
			slime.hit(Game.damage(), from)


func _draw() -> void:
	draw_arc(Vector2.ZERO, REACH - 6.0, -acos(WIDTH), acos(WIDTH), 12, Color.WHITE, 3.0)
