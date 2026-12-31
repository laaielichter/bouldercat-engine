class_name BcBody
extends Node3D
## Shows what a character does: it stands, walks, runs, jumps and falls as fast as the CharacterBody3D above it, and turns to where
## that goes. Below another node it looks at how fast it is moved itself. For people and animals of './bouldercat model', and for any
## other scene with an AnimationPlayer whose clips have these names: idle, walk, run, jump, fall, fly, glide, swim. What is missing
## is left out. See docs/models.md.

signal act_ended(clip: StringName)

## Empty: the first one found below this node.
@export var player: AnimationPlayer
## Turn to where it goes. The front of the model is +z.
@export var turns := true
@export var turn_speed := 12.0
## Below this speed in m/s it stands still.
@export var still_below := 0.15
## How fast walk and run go at their normal speed, in m/s, so that the feet don't slide. The models know this by themselves.
@export var speeds := {}

var _act := &"" # What it does besides moving, such as an attack.
var _stays := false
var _is_ready_to_jump := true
var _before := Vector3.INF # Where it was, and how fast that makes it.
var _going := Vector3.ZERO


func _ready() -> void:
	if player == null:
		var found := find_children("*", "AnimationPlayer", true, false)
		if found.is_empty():
			push_error("%s has no AnimationPlayer, so it can't move." % name)
			set_process(false)
			return
		player = found[0]
	if speeds.is_empty():
		speeds = get_meta("speeds", {})
	player.animation_finished.connect(_ended)


## Plays a clip once, such as "attack" or "wave", over whatever it does. With stay it remains as it ends, such as after "die".
func act(clip: StringName, stay := false, speed := 1.0) -> void:
	if not player.has_animation(clip):
		push_warning("%s has no clip '%s'. It has: %s" % [name, clip, ", ".join(player.get_animation_list())])
		return
	_act = clip
	_stays = stay
	player.stop(true)
	player.play(clip, 0.1, speed)


## Back to standing and moving, also after something that stays.
func stop_acting() -> void:
	_act = &""


func is_acting() -> bool:
	return _act != &""


func _ended(clip: StringName) -> void:
	if clip == _act:
		if not _stays:
			_act = &""
		act_ended.emit(clip)


func _process(delta: float) -> void:
	var mover := get_parent() as CharacterBody3D
	var velocity := mover.velocity if mover else _measured(delta)
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	if turns and flat.length() > still_below and not _stays:
		var way := Basis.looking_at(flat, Vector3.UP, true).get_rotation_quaternion()
		global_basis = Basis(global_basis.get_rotation_quaternion().slerp(way, 1.0 - exp(-turn_speed * delta))).scaled(global_basis.get_scale())
	if _act != &"":
		return
	if player.has_animation(&"swim"):
		_go([&"swim"], velocity.length())
	elif mover and not mover.is_on_floor():
		if player.has_animation(&"fly"):
			player.play(&"glide" if velocity.y < -0.5 and player.has_animation(&"glide") else &"fly", 0.2)
		elif velocity.y > 0.5 and _is_ready_to_jump and player.has_animation(&"jump"):
			_is_ready_to_jump = false
			player.play(&"jump", 0.1)
		elif velocity.y <= 0.5 and player.has_animation(&"fall"):
			player.play(&"fall", 0.25)
	else:
		_is_ready_to_jump = true
		_go([&"walk", &"run"], flat.length())


func _measured(delta: float) -> Vector3:
	var gone := global_position - _before
	_before = global_position
	if gone.length() < 2.0 and delta > 0.0: # Further than that it was put somewhere else.
		_going = _going.lerp(gone / delta, 1.0 - exp(-12.0 * delta))
	return _going


## The clip that has to change its speed the least.
func _go(clips: Array[StringName], speed: float) -> void:
	if speed < still_below:
		if player.has_animation(&"idle"):
			player.play(&"idle", 0.2)
		return
	var best := &""
	var least := INF
	var pace := 1.0
	for clip in clips:
		if player.has_animation(clip):
			var own := maxf(speeds.get(clip, 4.0 if clip == &"run" else 1.4), 0.01)
			var change := absf(log(speed / own))
			if clip == player.current_animation:
				change -= 0.15 # Not back and forth between the two.
			if change < least:
				least = change
				best = clip
				pace = speed / own
	if best:
		player.play(best, 0.2, clampf(pace, 0.4, 2.5))
