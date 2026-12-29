extends BcState
## Takes one second, and remembers how far it is.

var left := 0.0
var begun := 0


func enter() -> void:
	left = 1.0
	begun += 1


func run(delta: float) -> int:
	left -= delta
	return DONE if left <= 0.0 else RUNNING


func save_state() -> Dictionary:
	return {"left": left}
