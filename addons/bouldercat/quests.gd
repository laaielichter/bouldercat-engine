class_name BcQuests
extends Node
## What the player has to do, read from a text file: quests with goals, one step after the other. The game tells what happens with
## tell("catch", "fish"), and this counts, goes on and gives what was promised. How a list of quests looks is up to the game.
## Works together with BcTalk, BcInventory and BcSave. docs/gameplay.md has the form of the file.

signal began(quest: String)
## A goal went on or the next step came. Show about(quest) again.
signal went_on(quest: String)
signal finished(quest: String)
signal failed(quest: String)
## A line "event open_gate" in the file.
signal happened(what: String, with: Array)

const TOO_LONG := 1000 # So many steps at once is a circle.
const _EVERY := 10 # Conditions are looked at once in so many physics frames.

@export_file("*.quests") var file := ""
## Its events count as told, its line event begin_quest "lost_cat" begins one, and it can ask for quest_lost_cat == "done".
@export var talk: BcTalk
## For goals such as "have wood 5", and for "give" and "take".
@export var inventory: BcInventory
## A name in the file is a variable of the script of this node, when it has one by that name. With talk it is the game of that.
@export var game: Node

var _quests := {}
var _state := {} # Of each quest that began: {"state": "open", "done" or "failed", "step": 0, "now": [how far each goal is]}.
var _values: BcTalk # Knows the values and works out the conditions.
var _frames := 0
var _busy := false # While something goes on, what follows from it waits its turn.
var _again := false


func _ready() -> void:
	_quests = _read(file).quests
	for problem: Dictionary in _read(file).problems:
		if problem.severity == "error":
			push_error("BcQuests: %s:%d: %s" % [file, problem.line, problem.message])
	if talk:
		talk.happened.connect(_on_talk)
	_look.call_deferred()


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames % _EVERY == 0:
		_look()


## Tells that something happened, such as tell("catch", "fish") or tell("reach", "mill"). Goals that wait for it go on.
func tell(what: String, thing := "", count := 1) -> void:
	for quest: String in _state.keys():
		if state_of(quest) != "open":
			continue
		var changed := false
		var goals := _goals_of(quest)
		for i in goals.size():
			if goals[i].kind == "tell" and goals[i].what == what and goals[i].thing in ["", thing] and _state[quest].now[i] < goals[i].of:
				_state[quest].now[i] = mini(_state[quest].now[i] + count, goals[i].of)
				changed = true
		if changed:
			went_on.emit(quest)
	_look()


## Begins a quest. False when there is none by that name, or when it began before. again: also when it is over.
func begin(quest: String, again := false) -> bool:
	if not _quests.has(quest):
		push_error("BcQuests: there is no quest '%s' in %s." % [quest, file])
		return false
	if state_of(quest) == "open" or state_of(quest) != "new" and not again:
		return false
	var first := not _busy
	_busy = true
	_state[quest] = {"state": "open", "step": -1, "now": []}
	_tell_talk(quest)
	began.emit(quest)
	_next(quest)
	if first:
		_busy = false
	_look()
	return true


## Ends a quest that was not finished, for example when the player gives up.
func fail(quest: String) -> void:
	if state_of(quest) == "open":
		_state[quest].state = "failed"
		_tell_talk(quest)
		failed.emit(quest)


## "new", "open", "done" or "failed".
func state_of(quest: String) -> String:
	return _state[quest].state if _state.has(quest) else "new"


## All quests in that state, as about() gives them, in the order in which they began. Handy in agent_state().
func list(state := "open") -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for quest: String in _quests.keys() if state == "new" else _state.keys():
		if _quests.has(quest) and state_of(quest) == state:
			found.append(about(quest))
	return found


## What there is to show: {"quest", "title", "text", "state", "goals": [{"text", "now", "of", "done", "optional"}]}.
func about(quest: String) -> Dictionary:
	if not _quests.has(quest):
		return {}
	var is_open := state_of(quest) == "open"
	var texts := PackedStringArray()
	var goals: Array[Dictionary] = []
	for text: Dictionary in _step_of(quest).get("texts", []):
		texts.append(_mind()._fill(text))
	if is_open:
		for i in _goals_of(quest).size():
			var goal: Dictionary = _goals_of(quest)[i]
			var now := _how_far(quest, i)
			goals.append({"text": _mind()._fill(goal), "now": now, "of": goal.of, "done": now >= goal.of, "optional": goal.optional})
	return {"quest": quest, "title": tr(_quests[quest].title), "text": "\n".join(texts), "state": state_of(quest), "goals": goals}


## All texts of a file, to have them translated. They are the keys, as in tr("Find the cat").
static func texts_in(from: String) -> PackedStringArray:
	var found := PackedStringArray()
	for quest: Dictionary in _read(from).quests.values():
		if not found.has(quest.title):
			found.append(quest.title)
		for step: Dictionary in quest.steps:
			for text: Dictionary in step.texts + step.goals:
				if not found.has(text.text):
					found.append(text.text)
	return found


## What is wrong in a file, with line numbers: [{"code", "severity", "line", "message", "hint"}]. bouldercat check asks it.
static func problems_in(from: String) -> Array[Dictionary]:
	return _read(from).problems


## What a file waits for and uses, with the lines, for bouldercat check.
static func names_in(from: String) -> Dictionary:
	var read := _read(from)
	return {"quests": read.quests.keys(), "used": read.used, "set": read.set, "told": read.told, "things": read.things, "waiting": read.waiting}


## For BcSave.
func save_state() -> Dictionary:
	return {"quests": _state, "values": {} if talk else _mind().values}


func load_state(state: Dictionary) -> void:
	_state = state.get("quests", {})
	if not talk:
		_mind().values = state.get("values", {})
	for quest: String in _state:
		if _state[quest].state == "open" and _quests.has(quest): # The file can be another one now.
			_state[quest].step = mini(int(_state[quest].step), _quests[quest].steps.size() - 1)
			(_state[quest].now as Array).resize(_goals_of(quest).size())
			_state[quest].now = (_state[quest].now as Array).map(func(now: Variant) -> int: return int(now) if now else 0)
		_tell_talk(quest)


# Going on.

func _mind() -> BcTalk:
	if talk:
		return talk
	if not _values:
		_values = BcTalk.new()
	_values.game = game
	return _values


func _is_true(condition: Array, line: int) -> bool:
	return BcTalk._is_true(_mind()._value(condition, line))


func _tell_talk(quest: String) -> void:
	_mind().values["quest_" + quest] = state_of(quest)


func _on_talk(what: String, with: Array) -> void:
	if what == "begin_quest":
		begin(str(with[0]) if with else "")
	else:
		tell(what, str(with[0]) if with else "", int(with[1]) if with.size() > 1 and (with[1] is int or with[1] is float) else 1)


func _step_of(quest: String) -> Dictionary:
	if state_of(quest) == "new" or _state[quest].step < 0:
		return _quests[quest].steps[0]
	return _quests[quest].steps[_state[quest].step]


func _goals_of(quest: String) -> Array:
	return _step_of(quest).goals if _quests.has(quest) else []


func _how_far(quest: String, number: int) -> int:
	var goal: Dictionary = _goals_of(quest)[number]
	match goal.kind:
		"if":
			return int(_is_true(goal.condition, goal.line))
		"have":
			return mini(inventory.count(goal.thing), goal.of) if inventory else 0
	return _state[quest].now[number]


func _look() -> void:
	_again = true
	if _busy:
		return
	_busy = true
	for i in TOO_LONG:
		if _again:
			_again = false
			_look_once()
	_busy = false


## Begins, ends and goes on with whatever is due.
func _look_once() -> void:
	for quest: String in _quests:
		var one: Dictionary = _quests[quest]
		if state_of(quest) == "new" and one.when and _is_true(one.when, one.line):
			begin(quest)
		if state_of(quest) == "open" and one.fails and _is_true(one.fails, one.line):
			fail(quest)
		var goals := _goals_of(quest)
		for i in goals.size() if state_of(quest) == "open" else 0:
			if goals[i].kind != "tell" and _how_far(quest, i) != _state[quest].now[i]:
				_state[quest].now[i] = _how_far(quest, i)
				went_on.emit(quest)
				if state_of(quest) != "open" or _goals_of(quest) != goals:
					break
		for i in TOO_LONG:
			if state_of(quest) != "open" or not _is_step_done(quest):
				break
			_next(quest)


func _is_step_done(quest: String) -> bool:
	var goals := _goals_of(quest)
	for i in goals.size():
		if not goals[i].optional and _how_far(quest, i) < goals[i].of:
			return false
	return true


func _next(quest: String) -> void:
	var state: Dictionary = _state[quest]
	state.step += 1
	if state.step >= _quests[quest].steps.size():
		state.step -= 1
		state.state = "done"
		_tell_talk(quest)
		finished.emit(quest)
		return
	state.now = _goals_of(quest).map(func(_goal: Dictionary) -> int: return 0)
	for act: Dictionary in _step_of(quest).acts:
		match act.what:
			"set":
				_mind()._set_value(act)
			"event":
				happened.emit(act.name, act.with.map(_mind()._value.bind(act.line)))
			"begin":
				begin(act.name)
			_:
				if not inventory:
					push_error("BcQuests: %s:%d: '%s' needs an inventory." % [file, act.line, act.what])
				elif act.what == "take":
					inventory.remove(act.name, act.count)
				elif inventory.add(act.name, act.count) > 0:
					push_warning("BcQuests: %s:%d: not all of %s fits in the inventory." % [file, act.line, act.name])
		if state_of(quest) != "open":
			return
	if state.step > 0:
		went_on.emit(quest)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_values):
		_values.free()


# Reading.

static var _files := {}


static func _read(from: String) -> Dictionary:
	if not FileAccess.file_exists(from):
		return {"quests": {}, "used": {}, "set": {}, "told": {}, "things": {}, "waiting": {}, "problems": [{"code": "not_loaded", "severity": "error", "line": 0, "message": "%s is not there." % from, "hint": ""}] as Array[Dictionary]}
	var text := FileAccess.get_file_as_string(from)
	if not _files.has(from) or _files[from].text != text:
		var reader := _Reader.new()
		reader.read(text)
		_files[from] = {"text": text, "quests": reader.quests, "problems": reader.problems, "used": reader.used, "set": reader.set_names, "told": reader.told, "things": reader.things, "waiting": reader.waiting}
	return _files[from]


class _Reader:
	extends RefCounted
	var quests := {}
	var problems: Array[Dictionary] = []
	var used := {} # Names of values, with the first line they are in.
	var set_names := {}
	var told := {} # What goals wait for.
	var things := {}
	var waiting := {} # Quests that don't begin by themselves.
	var _begun := {}
	var _id := RegEx.create_from_string("^[A-Za-z_][A-Za-z0-9_]*$")
	var _thing := RegEx.create_from_string("^(give|take|begin)\\s+([A-Za-z_][A-Za-z0-9_]*)(?:\\s+([0-9]+))?$")
	var _goal := RegEx.create_from_string("^([A-Za-z_][A-Za-z0-9_]*)(?:\\s+([A-Za-z_][A-Za-z0-9_]*))?(?:\\s+([0-9]+))?$")
	var _optional := RegEx.create_from_string("\\s*\\[\\s*optional\\s*\\]")
	var _hole := RegEx.create_from_string("\\{([^{}]*)\\}")

	func read(text: String) -> void:
		var number := 0
		var quest := {}
		for line in text.split("\n"):
			number += 1
			var bare := line.strip_edges()
			if bare.is_empty() or bare.begins_with("#"):
				continue
			if bare.begins_with("=="):
				_close(quest)
				quest = _header(bare, number)
			elif not quest:
				_wrong(number, "A file begins with a quest: == lost_cat: The lost cat")
				quest = {"name": "", "line": number, "when": [], "fails": [], "steps": [_step(number)]}
				_line(quest, bare, number)
			else:
				_line(quest, bare, number)
		if not quest:
			_wrong(1, "There is nothing in this file.")
		_close(quest)
		for name: String in quests:
			if not quests[name].when and not _begun.has(name):
				waiting[name] = quests[name].line
		for name: String in _begun:
			if not quests.has(name):
				_wrong(_begun[name], "There is no quest '%s' in this file." % name)

	func _header(text: String, line: int) -> Dictionary:
		var words := text.trim_prefix("==").trim_suffix("==").strip_edges()
		var name := words.get_slice(":", 0).strip_edges()
		var title := words.substr(name.length() + 1).strip_edges() if words.contains(":") else name.capitalize()
		var quest := {"name": name, "title": title, "line": line, "when": [], "fails": [], "steps": [_step(line)]}
		if not _id.search(name):
			_wrong(line, "'%s' can't be the name of a quest. Use letters, numbers and _, and put the title behind it: == lost_cat: The lost cat" % name)
		elif quests.has(name):
			_wrong(line, "There is a quest '%s' already, in line %d." % [name, quests[name].line])
		else:
			quests[name] = quest
		return quest

	func _step(line: int) -> Dictionary:
		return {"line": line, "texts": [], "goals": [], "acts": []}

	func _line(quest: Dictionary, text: String, line: int) -> void:
		var step: Dictionary = quest.steps[-1]
		var word := text.get_slice(" ", 0)
		var rest := text.substr(word.length()).strip_edges()
		if text.begins_with("*"):
			step.goals.append(_goal_of(text.substr(1).strip_edges(), line))
		elif text == "then":
			if step.goals.is_empty():
				_wrong(line, "There is no goal above this 'then', so nothing waits here.")
			quest.steps.append(_step(line))
		elif word in ["when", "fails"] and _looks_like(rest.trim_prefix("if ")):
			if quest[word]:
				_wrong(line, "There is a '%s' already. Put them together with 'and' or 'or'." % word)
			quest[word] = _formula(rest.trim_prefix("if "), line)
		elif word == "set":
			_let(step, rest, line)
		elif word == "event":
			_event(step, rest, line)
		elif _thing.search(text):
			var found := _thing.search(text)
			step.acts.append({"what": word, "name": found.get_string(2), "count": int(found.get_string(3)) if found.get_string(3) else 1, "line": line})
			if word == "begin":
				_begun.get_or_add(found.get_string(2), line)
		else:
			step.texts.append(_text({}, text.trim_prefix(":").strip_edges(), line))

	func _goal_of(text: String, line: int) -> Dictionary:
		var goal := {"kind": "tell", "what": "", "thing": "", "of": 1, "condition": [], "optional": _optional.search(text) != null}
		text = _optional.sub(text, "", true)
		var at := text.rfind(":")
		var how := text.substr(at + 1).strip_edges() if at >= 0 else ""
		_text(goal, text.substr(0, at).strip_edges() if at >= 0 else text, line)
		if goal.text.is_empty():
			_wrong(line, "This goal has no text.")
		if how.begins_with("if "):
			goal.kind = "if"
			goal.condition = _formula(how.substr(3), line)
			return goal
		var found := _goal.search(how)
		if not found:
			_wrong(line, "This goal doesn't say when it is reached." if how.is_empty() else "'%s' can't be read." % how, "Write it behind the text: '* Catch fish: catch fish 3' for tell(\"catch\", \"fish\"), '* Find wood: have wood 5' or '* Get rich: if gold >= 100'.")
			return goal
		goal.what = found.get_string(1)
		goal.thing = found.get_string(2)
		goal.of = maxi(1, int(found.get_string(3))) if found.get_string(3) else 1
		if goal.what == "have":
			goal.kind = "have"
			if goal.thing.is_empty():
				_wrong(line, "'have' needs the name of an item: have wood 5")
		else:
			told.get_or_add(goal.what, line)
		if goal.thing:
			things.get_or_add(goal.thing, line)
		return goal

	func _text(into: Dictionary, text: String, line: int) -> Dictionary:
		into.text = text
		into.line = line
		into.holes = {}
		for hole in _hole.search_all(text):
			into.holes[hole.get_string(1)] = _formula(hole.get_string(1), line)
		return into

	func _let(step: Dictionary, rest: String, line: int) -> void:
		for how: String in ["+=", "-=", "="]:
			if rest.contains(how):
				var name := rest.get_slice(how, 0).strip_edges()
				if _id.search(name):
					step.acts.append({"what": "set", "name": name, "how": how, "value": _formula(rest.substr(rest.find(how) + how.length()), line), "line": line})
					set_names.get_or_add(name, line)
					if how != "=":
						used.get_or_add(name, line)
					return
				break
		_wrong(line, "This has to be: set name = value. Also possible: += and -=")

	func _event(step: Dictionary, rest: String, line: int) -> void:
		var name := rest.get_slice(" ", 0)
		if not _id.search(name):
			_wrong(line, "An event has a name of letters, numbers and _: event open_gate")
		var with := []
		for part in BcTalk._Formula.parts(rest.substr(name.length())):
			with.append(_formula(part, line))
		step.acts.append({"what": "event", "name": name, "with": with, "line": line})

	## "when the sun sets" is a text, "when hour > 20" is not.
	func _looks_like(text: String) -> bool:
		return BcTalk._Formula.new().read(text).is_empty() or RegEx.create_from_string("[<>=]").search(text) != null

	func _formula(text: String, line: int) -> Array:
		var formula := BcTalk._Formula.new()
		var error := formula.read(text)
		if formula.places and not error:
			error = "a quest has no places."
		if error:
			_wrong(line, "'%s' can't be read: %s" % [text.strip_edges(), error])
			return ["value", 0]
		for name: String in formula.names:
			used.get_or_add(name, line)
		return formula.made

	func _close(quest: Dictionary) -> void:
		if quest and quest.name and quest.steps.size() == 1 and not quest.steps[0].goals:
			_wrong(quest.line, "The quest '%s' has no goal, so it is done at once." % quest.name, "Add one: * Look around the mill: reach mill")

	func _wrong(line: int, message: String, hint := "") -> void:
		problems.append({"code": "quest_wrong", "severity": "error", "line": line, "message": message, "hint": hint})
