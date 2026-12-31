class_name Foe
extends Node2D
## Has [method hurt] and [member life].

signal gone(life: int)
enum Kind { SMALL, BIG }
const LIMIT = 5
var life := 3:
	set(value):
		life = value
@export var kind: Kind = Kind.SMALL
@export var target: Node2D

func hurt(n: int) -> void:
	life -= n
	if life <= 0:
		gone.emit(life)
	print({"hurt": n}, {hurt = 2})

func _ready() -> void:
	self.hurt(1)
	call_deferred("hurt", 1)
	create_tween().tween_property(self, "life", 3, 1.0)
	var c := Callable(self, "hurt")
	c.call(LIMIT)

func other(life: int) -> void:
	print(life, self.life)

static func make() -> Foe:
	return Foe.new()

class Inner:
	var hurt := 1
	func a() -> void:
		print(hurt, LIMIT)
