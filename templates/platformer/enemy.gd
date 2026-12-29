class_name Enemy
extends Area2D
## Walks to and fro, and turns at walls and edges. Jump on it.

const SPEED := 45.0

var level: Level
var direction := -1.0

var _steps := 0.0


func _physics_process(delta: float) -> void:
	var ahead := position + Vector2(direction * 9.0, -4.0)
	if level.at(level.cell_of(ahead)) in ["#", "^"] or not level.can_stand_on(level.cell_of(ahead + Vector2(0, 12))):
		direction = -direction
	position.x += direction * SPEED * delta
	_steps += delta * 10.0
	queue_redraw()


func save_state() -> Dictionary: # For BcSave, see docs/gameplay.md.
	return {"position": position, "direction": direction}


func _draw() -> void:
	var skin := Color("7d5ba6")
	var bob := absf(sin(_steps)) * 1.5
	for x: float in [-4.0, 4.0]:
		draw_rect(Rect2(x - 2.0, -3.0 - maxf(0.0, sin(_steps + x)) * 2.0, 4.0, 3.0), skin.darkened(0.4))
	draw_circle(Vector2(0, -8 - bob), 7.0, skin, true, -1.0, true)
	for i in 5: # Hair that stands up: not a thing to touch from the side.
		var along := (i - 2) * 0.45
		var root := Vector2(0, -8 - bob) + Vector2.UP.rotated(along) * 6.0
		draw_colored_polygon([root + Vector2(-2, 0).rotated(along), root + Vector2(0, -4).rotated(along), root + Vector2(2, 0).rotated(along)], skin.lightened(0.2))
	for x: float in [-1.0, 4.0]:
		draw_circle(Vector2(x * direction, -9 - bob), 2.0, Color.WHITE)
		draw_circle(Vector2((x + 0.6) * direction, -9 - bob), 1.0, Color("2a1f3d"))
