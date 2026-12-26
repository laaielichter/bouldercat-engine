# Shaders without stutter

A graphics card needs its own version of every shader. Building those takes time, at the first start and after each new
driver. Bouldercat Engine builds them on threads of their own, and remembers what the game ever needed.

## Behind a loading screen

```gdscript
extends Control


func _ready() -> void:
	if Engine.has_singleton("BouldercatShaders"):
		Engine.get_singleton("BouldercatShaders").set_loading(true)


func _process(_delta: float) -> void:
	if not Engine.has_singleton("BouldercatShaders"):
		return
	var shaders := Engine.get_singleton("BouldercatShaders")
	if shaders.get_pending_urgent() == 0:
		shaders.set_loading(false)
		set_process(false)
```

`set_loading(true)` uses the whole processor for shaders. Always turn it off again. `is_cold()` tells whether this is a
start at which many must be built, `get_pending()` and `get_seconds_left()` are for a progress bar.

The singleton doesn't exist in the official Godot, so always ask `Engine.has_singleton()` first.

## Shipping what is known

The list of shaders is in `user://`, and after `run --window`, `shot`, `bench` or `play --window` in `.bouldercat/shaders`
of the project. Copy `bouldercat_shaders.bin` next to the executable of your game, and new players get
everything built behind the first loading screen. It holds shader code of your game, no built shaders.
