class_name BcEffect
extends Resource
## Something that changes the values of a BcAbilities: damage, healing, poison, a shield, a potion. See docs/gameplay.md.

## 0: at once, and for good. Longer: for that many seconds. Below 0: until it is removed.
@export var duration := 0.0
## With a duration: do add again every so many seconds, for good, as poison does. 0: the values are different as long as it lasts.
@export var period := 0.0
## What is added to each value, for example {"health": -10.0}.
@export var add: Dictionary[StringName, float] = {}
## What each value is multiplied by, for example {"speed": 0.5}. It doesn't go with a period.
@export var multiply: Dictionary[StringName, float] = {}
## What is true as long as it lasts, for example "state.stunned".
@export var tags: Array[StringName] = []
## How often it can be on somebody at once. One more makes the oldest begin again.
@export_range(1, 1000) var most := 1
## Doesn't work on somebody with one of these tags.
@export var blocked_by: Array[StringName] = []
