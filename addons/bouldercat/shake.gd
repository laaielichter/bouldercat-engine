class_name BcShake
extends RefCounted
## How a BcCamera2D or BcCamera3D shakes. See docs/gameplay.md.

## How much every camera shakes: 1 as you made it, 0 not at all. Some players get sick from it, so put this in the settings.
static var amount := 1.0

## Seconds from the strongest shaking to none.
var seconds := 0.8
var strength := 0.0

var _time := 0.0
var _noise := FastNoiseLite.new()


func _init() -> void:
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	_noise.frequency = 1.0


## Several hits add up, to 1 at most.
func add(more: float) -> void:
	strength = clampf(strength + more, 0.0, 1.0)


## Three numbers from -1 to 1. The same at every frame rate, and in every run of the game.
func step(delta: float) -> Vector3:
	_time += delta
	strength = maxf(strength - delta / maxf(seconds, 0.01), 0.0)
	if strength == 0.0 or amount <= 0.0:
		return Vector3.ZERO
	# Squared, so that a small hit is only felt and a large one really shakes.
	var size := strength * strength * minf(amount, 1.0)
	return Vector3(_noise.get_noise_2d(_time * 12.0, 0.0), _noise.get_noise_2d(_time * 12.0, 50.0), _noise.get_noise_2d(_time * 12.0, 100.0)) * size
