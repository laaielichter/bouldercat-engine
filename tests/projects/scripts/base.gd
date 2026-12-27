class_name Base
extends Node
var plain := 1
var typed: float = 2.0
var anything = "text"
var numbers: Array[int] = [1, 2]
var thing: RefCounted
var with_set: int = 3:
	set(value):
		with_set = value * 2
var with_get: int:
	get:
		return plain + 100
static var shared := 5
func who() -> String: return "base"
func call_who() -> String: return who()
func add(a: int, b := 10) -> int: return a + b
func strict(a: Vector2) -> Vector2: return a
func many(a, b, c, d := 4): return [a, b, c, d]
func give_array() -> Array: 
	var own := [1, 2, 3]
	return own
func give_argument(a): return a
func nothing() -> void: pass
static func still(a: int) -> int: return a * shared
func waits() -> int:
	await get_tree().process_frame
	return plain
func recurse(n: int) -> int: return 0 if n == 0 else 1 + recurse(n - 1)
