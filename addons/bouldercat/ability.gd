class_name BcAbility
extends Resource
## Something a character can do: a strike, a spell, a dash. BcAbilities decides whether it is possible now. See docs/gameplay.md.

@export var name: StringName
## What it takes, for example {"mana": 20.0}.
@export var cost: Dictionary[StringName, float] = {}
## Seconds until it can be used again.
@export var cooldown := 0.0
## Only with all of these tags.
@export var needs: Array[StringName] = []
## Not with one of these tags, for example "state.stunned".
@export var blocked_by: Array[StringName] = []
@export var on_self: Array[BcEffect] = []
@export var on_target: Array[BcEffect] = []
