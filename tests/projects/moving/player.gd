extends CharacterBody2D

var saw := {} # Where the others were, for this player, when it pushed.
var jolt := 0.0 # The largest change of speed from one picture to the next, in pixels.
var _before := Vector2.INF
var _speed := Vector2.ZERO

@onready var sync: BcSync = $Sync


func _enter_tree() -> void:
	$Sync.player = str(name).to_int()


func net_input() -> Dictionary:
	return {"move": Input.get_axis("left", "right"), "jump": Input.is_action_pressed("jump"), "push": Input.is_action_just_pressed("push"), "home": Input.is_action_just_pressed("home")}


func net_step(input: Dictionary, delta: float) -> void:
	velocity.x = move_toward(velocity.x, clampf(input.move, -1, 1) * 300.0, 2000.0 * delta)
	velocity.y += 1500.0 * delta
	if input.jump and is_on_floor():
		velocity.y = -600.0
	move_and_slide()
	if input.push:
		saw.clear()
		for other: CharacterBody2D in get_parent().get_children():
			if other != self:
				var place: Vector2 = other.sync.seen_by(sync.player).position
				saw[str(other.name)] = place
				if multiplayer.is_server() and place.distance_to(position) < 100.0:
					other.velocity = Vector2(signf(place.x - position.x) * 700.0, -300.0)
	if input.home and multiplayer.is_server():
		position = Vector2(-1000, 470)
		sync.leap()


func _process(_delta: float) -> void:
	var place: Vector2 = $Body.global_position
	if _before != Vector2.INF and visible:
		jolt = maxf(jolt, (place - _before - _speed).length())
		_speed = place - _before
	_before = place if visible else Vector2.INF
	if not visible:
		_speed = Vector2.ZERO
