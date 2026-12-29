class_name BcAbilities
extends Node
## The values of a character, what works on them, and what the character can do. What Unreal calls the Gameplay Ability
## System. Give every character one as a child. See docs/gameplay.md.

signal value_changed(value: StringName, before: float, now: float)
signal tag_added(tag: StringName)
signal tag_removed(tag: StringName)
## The game shows what it looks like: play the animation, make the projectile.
signal used(ability: BcAbility, target: BcAbilities)

## The values at the start. A value with a "max_" partner, such as health and max_health, stays between 0 and that.
@export var values: Dictionary[StringName, float] = {&"health": 100.0, &"max_health": 100.0}
@export var abilities: Array[BcAbility] = []

var _working: Array[Working] = []
var _cooldowns: Dictionary[StringName, float] = {}
var _tags: Dictionary[StringName, int] = {}
var _next_id := 1


class Working:
	extends RefCounted
	var id := 0
	var effect: BcEffect
	var left := 0.0
	var until_next := 0.0
	var is_loaded := false # From a file, so the effect is another object with the same in it.


## A value with everything that works on it: (own + added) x multiplied.
func value(which: StringName) -> float:
	var added: float = values.get(which, 0.0)
	var times := 1.0
	for one in _working:
		if one.effect.period <= 0.0:
			added += one.effect.add.get(which, 0.0)
			times *= one.effect.multiply.get(which, 1.0)
	return _within(which, added * times)


## Changes a value for good.
func change(which: StringName, amount: float) -> void:
	if amount != 0.0:
		_change(func() -> void: values[which] = _within(which, values.get(which, 0.0) + amount))


## Lets an effect work. Gives a number for remove(), 0 when it worked at once, or -1 when a tag blocks it.
func apply(effect: BcEffect) -> int:
	if effect.blocked_by.any(has_tag):
		return -1
	if effect.duration == 0.0:
		_change(_do_for_good.bind(effect))
		return 0
	for one in _working:
		if one.is_loaded and _in_words(one.effect) == _in_words(effect):
			one.effect = effect
			one.is_loaded = false
	var same := _working.filter(func(one: Working) -> bool: return one.effect == effect)
	if same.size() >= effect.most:
		var oldest: Working = same[0]
		oldest.left = effect.duration
		_working.erase(oldest) # To the end of the line, so that the next one refreshes another.
		_working.append(oldest)
		return oldest.id
	var one := Working.new()
	one.id = _next_id
	_next_id += 1
	one.effect = effect
	one.left = effect.duration
	one.until_next = effect.period
	_change(func() -> void: _working.append(one))
	for tag in effect.tags:
		add_tag(tag)
	return one.id


## Ends an effect early. False when it wasn't working any more.
func remove(id: int) -> bool:
	for one in _working:
		if one.id == id:
			_change(func() -> void: _working.erase(one))
			for tag in one.effect.tags:
				remove_tag(tag)
			return true
	return false


## "state" is also true with the tag "state.stunned".
func has_tag(tag: StringName) -> bool:
	return _tags.has(tag) or _tags.keys().any(func(own: StringName) -> bool: return own.begins_with(tag + "."))


## Tags are counted: added twice, it has to be removed twice.
func add_tag(tag: StringName) -> void:
	_tags[tag] = _tags.get(tag, 0) + 1
	if _tags[tag] == 1:
		tag_added.emit(tag)


func remove_tag(tag: StringName) -> void:
	if not _tags.has(tag):
		return
	_tags[tag] -= 1
	if _tags[tag] <= 0:
		_tags.erase(tag)
		tag_removed.emit(tag)


## Why an ability can't be used now: "unknown", "cooldown", "blocked", "needs <tag>" or "not enough <value>". Empty: it can.
func why_not(which: StringName) -> String:
	var ability := _ability(which)
	if not ability:
		return "unknown"
	if _cooldowns.has(which):
		return "cooldown"
	if ability.blocked_by.any(has_tag):
		return "blocked"
	for tag in ability.needs:
		if not has_tag(tag):
			return "needs %s" % tag
	for what in ability.cost:
		if value(what) < ability.cost[what]:
			return "not enough %s" % what
	return ""


## Uses an ability, when that is possible: takes the cost, begins the cooldown and applies the effects.
func use(which: StringName, target: BcAbilities = null) -> bool:
	if why_not(which) != "":
		return false
	var ability := _ability(which)
	if ability.cooldown > 0.0:
		_cooldowns[which] = ability.cooldown
	for what in ability.cost:
		change(what, -ability.cost[what])
	for effect in ability.on_self:
		apply(effect)
	if target:
		for effect in ability.on_target:
			target.apply(effect)
	used.emit(ability, target)
	return true


## Seconds until an ability can be used again.
func cooldown_left(which: StringName) -> float:
	return _cooldowns.get(which, 0.0)


## For agent_state(), a line on screen or a log.
func describe() -> Dictionary:
	var now := {}
	for which in values:
		now[which] = value(which)
	var possible := {}
	for ability in abilities:
		possible[ability.name] = why_not(ability.name)
	return {"values": now, "tags": _tags.keys(), "abilities": possible}


## For BcSave.
func save_state() -> Dictionary:
	var working: Array[Dictionary] = []
	for one in _working:
		working.append({"id": one.id, "left": one.left, "until_next": one.until_next, "effect": _in_words(one.effect)})
	return {"values": values, "tags": _tags, "cooldowns": _cooldowns, "working": working, "next_id": _next_id}


func load_state(state: Dictionary) -> void:
	var tags := _tags.keys()
	_change(func() -> void:
		values.assign(state.get("values", {}))
		_cooldowns.assign(state.get("cooldowns", {}))
		_tags.assign(state.get("tags", {}))
		_next_id = state.get("next_id", 1)
		_working.clear()
		for kept: Dictionary in state.get("working", []):
			var one := Working.new()
			one.id = kept.id
			one.left = kept.left
			one.until_next = kept.until_next
			one.effect = BcEffect.new()
			for what: String in kept.effect:
				if what in one.effect:
					one.effect.set(what, kept.effect[what])
			one.is_loaded = true
			_working.append(one))
	for tag: StringName in tags:
		if not _tags.has(tag):
			tag_removed.emit(tag)
	for tag: StringName in _tags:
		if not tags.has(tag):
			tag_added.emit(tag)


static func _in_words(effect: BcEffect) -> Dictionary:
	return {"duration": effect.duration, "period": effect.period, "add": effect.add, "multiply": effect.multiply, "tags": effect.tags, "most": effect.most, "blocked_by": effect.blocked_by}


func _ability(which: StringName) -> BcAbility:
	for ability in abilities:
		if ability.name == which:
			return ability
	return null


func _within(which: StringName, amount: float) -> float:
	var top := StringName("max_" + which)
	return clampf(amount, 0.0, value(top)) if values.has(top) else amount


func _do_for_good(effect: BcEffect) -> void:
	for which in effect.add:
		values[which] = _within(which, values.get(which, 0.0) + effect.add[which])
	if effect.period <= 0.0:
		for which in effect.multiply:
			values[which] = _within(which, values.get(which, 0.0) * effect.multiply[which])


## Does something, and tells which values it made different.
func _change(what: Callable) -> void:
	var before := {}
	for which in values:
		before[which] = value(which)
	what.call()
	for which in values:
		var now := value(which)
		if now != before.get(which, 0.0):
			value_changed.emit(which, before.get(which, 0.0), now)


func _physics_process(delta: float) -> void:
	for which: StringName in _cooldowns.keys():
		_cooldowns[which] -= delta
		if _cooldowns[which] <= 0.00001:
			_cooldowns.erase(which)
	for one: Working in _working.duplicate():
		if not _working.has(one): # Removed by what another one did.
			continue
		if one.effect.period > 0.0:
			one.until_next -= delta
			while one.until_next <= 0.00001:
				one.until_next += one.effect.period
				_change(_do_for_good.bind(one.effect))
		if one.effect.duration > 0.0:
			one.left -= delta
			if one.left <= 0.00001:
				remove(one.id)
