class_name BcTalk
extends Node
## Conversations with choices, read from a text file. It tells through signals what to show; how that looks is up to the game.
## docs/gameplay.md has the form of the file. Nothing in it is run as code: it knows its own few words and nothing else.

## Someone says something. Call next() when the player has read it. who is empty for a text of nobody.
signal said(who: String, text: String, mood: String)
## The player has to choose. Comes together with the text before it. Call choose() with the number, counted from 0.
signal asked(choices: Array[String])
## A line "event open_gate" in the file.
signal happened(what: String, with: Array)
signal ended

const TOO_LONG := 10000 # So many steps without a text is a circle.

## A name in the file is a variable of the script of this node, when it has one by that name.
@export var game: Node
## All other names, such as "met_anna". What was never set is 0, false or empty.
@export var values := {}

var _file := ""
var _steps: Array[Dictionary] = []
var _places := {}
var _at := -1 # The step that comes next. -1: nobody talks.
var _seen := {} # How often each place was visited and each choice was taken, by file.
var _now := {} # What is on the screen: {"who", "text", "mood", "choices"}.
var _turn := 0 # Another one after each start() and stop(), which an event can call.
var _open: Array[int] = [] # For each choice that can be made now, which one of the step it is.


## Begins a conversation, at a place in the file or at the first one. False when that isn't there.
func start(file: String, place := "") -> bool:
	if not _open_file(file):
		return false
	var name := place if place else _steps[0].place as String
	if not _places.has(name):
		push_error("BcTalk: there is no place '%s' in %s." % [name, file])
		return false
	_now = {}
	_open.clear()
	_turn += 1
	_at = _places[name]
	_go_on()
	return true


## Goes on after a text. Does nothing while the player has to choose.
func next() -> void:
	if is_talking() and _open.is_empty():
		_go_on()


func choose(number: int) -> void:
	if number < 0 or number >= _open.size():
		push_error("BcTalk: there is no choice %d now." % number)
		return
	var step := _steps[_at]
	var choice: Dictionary = step.choices[_open[number]]
	_count("%s*%s" % [step.place, choice.text])
	_open.clear()
	_at = choice.to
	_go_on()


## Ends the conversation at once, for example when the player walks away.
func stop() -> void:
	if is_talking():
		_at = -1
		_turn += 1
		_open.clear()
		_now = {}
		ended.emit()


func is_talking() -> bool:
	return _at >= 0


## What is on the screen: {"who", "text", "mood", "choices"}. Empty when nobody talks. Handy in agent_state().
func current() -> Dictionary:
	return _now.duplicate(true)


## All texts of a file, to have them translated. They are the keys, as in tr("Good morning.").
static func texts_in(file: String) -> PackedStringArray:
	var found := PackedStringArray()
	for step in _read(file).steps:
		if step.what == "say":
			for text: String in [step.who, step.text]:
				if text and not found.has(text):
					found.append(text)
		elif step.what == "ask":
			for choice: Dictionary in step.choices:
				if not found.has(choice.text):
					found.append(choice.text)
	return found


## What is wrong in a file, with line numbers: [{"code", "severity", "line", "message", "hint"}]. bouldercat check asks it.
static func problems_in(file: String) -> Array[Dictionary]:
	return _read(file).problems


## The names that a file uses and sets, and its places, for bouldercat check.
static func names_in(file: String) -> Dictionary:
	var read := _read(file)
	return {"used": read.used, "set": read.set, "places": read.lines, "reached": read.reached}


## For BcSave.
func save_state() -> Dictionary:
	var step := _steps[_at] if is_talking() else {}
	return {"values": values, "seen": _seen, "file": _file if is_talking() else "", "place": step.get("place", ""), "after": _at - _places.get(step.get("place", ""), 0), "steps": _steps.size(), "now": _now}


func load_state(state: Dictionary) -> void:
	values = state.get("values", {})
	_seen = state.get("seen", {})
	_at = -1
	_now = {}
	_open.clear()
	var file: String = state.get("file", "")
	if file.is_empty() or not _open_file(file) or not _places.has(state.place):
		return
	_at = _places[state.place]
	if state.steps != _steps.size(): # The file is another one now, so this place begins again.
		_go_on.call_deferred()
		return
	_at += int(state.after)
	_now = state.now
	_show.call_deferred() # When everything that listens is there.


# Going on.

func _open_file(file: String) -> bool:
	var read := _read(file)
	for problem: Dictionary in read.problems:
		if problem.severity == "error":
			push_error("BcTalk: %s:%d: %s" % [file, problem.line, problem.message])
	if read.steps.is_empty():
		return false
	_file = file
	_steps = read.steps
	_places = read.places
	return true


func _count(what: String) -> void:
	var own: Dictionary = _seen.get_or_add(_file, {})
	own[what] = own.get(what, 0) + 1


func _go_on() -> void:
	var has_text := false
	var turn := _turn
	_now = {}
	for i in TOO_LONG:
		var step := _steps[_at]
		match step.what:
			"place":
				_count(step.place)
				_at += 1
			"say":
				_now = {"who": tr(step.who) if step.who else "", "text": _fill(step), "mood": step.mood, "choices": [] as Array[String]}
				has_text = true
				_at += 1
				if _steps[_at].what != "ask":
					_show()
					return
			"ask":
				_open.clear()
				var texts: Array[String] = []
				for number: int in step.choices.size():
					var choice: Dictionary = step.choices[number]
					if choice.once and _seen.get(_file, {}).has("%s*%s" % [step.place, choice.text]):
						continue
					if choice.condition and not _is_true(_value(choice.condition, step.line)):
						continue
					_open.append(number)
					texts.append(_fill(choice))
				if texts:
					if not has_text:
						_now = {"who": "", "text": "", "mood": ""}
					_now.choices = texts
					_show()
					return
				_at = step.to
				if has_text:
					_show()
					return
			"go":
				_at = step.to
			"unless":
				_at = _at + 1 if _is_true(_value(step.condition, step.line)) else step.to as int
			"set":
				_set_value(step)
				_at += 1
			"event":
				_at += 1
				happened.emit(step.name, step.with.map(_value.bind(step.line)))
				if turn != _turn:
					return
			"end":
				_at = -1
				_now = {}
				ended.emit()
				return
	push_error("BcTalk: %s:%d: this goes round without a text." % [_file, _steps[_at].line])
	stop()


func _show() -> void:
	if _now.is_empty():
		return
	if _now.text:
		said.emit(_now.who, _now.text, _now.mood)
	if _now.get("choices"):
		if _open.is_empty(): # Loaded from a saved game.
			for number: int in _steps[_at].choices.size():
				if _fill(_steps[_at].choices[number]) in _now.choices:
					_open.append(number)
		var choices: Array[String] = []
		choices.assign(_now.choices)
		asked.emit(choices)


## The translated text, with the values in it.
func _fill(step: Dictionary) -> String:
	var text := tr(step.text)
	for hole: String in step.holes:
		text = text.replace("{%s}" % hole, _in_words(_value(step.holes[hole], step.line)))
	return text


static func _in_words(value: Variant) -> String:
	if value is float and value == roundf(value) and absf(value) < 1e15:
		return str(int(value))
	return "" if value == null else str(value)


# Values.

func _is_of_game(name: String) -> bool:
	# Only variables of the script, never a property such as "script" or "process_mode".
	if not is_instance_valid(game) or not game.get_script():
		return false
	return (game.get_script() as Script).get_script_property_list().any(func(one: Dictionary) -> bool: return one.name == name and one.usage & PROPERTY_USAGE_SCRIPT_VARIABLE)


func _get_value(name: String) -> Variant:
	return game.get(name) if _is_of_game(name) else values.get(name)


func _set_value(step: Dictionary) -> void:
	var value: Variant = _value(step.value, step.line)
	if step.how != "=":
		value = _count_up(_get_value(step.name), value, step.how[0], step.line)
	if _is_of_game(step.name):
		game.set(step.name, value)
	else:
		values[step.name] = value


static func _is_true(value: Variant) -> bool:
	return value != null and value != false and (value is bool or not str(value) in ["", "0", "0.0"])


## What a formula gives. It is a list, made by Formula: ["+", ["name", "gold"], ["value", 5]].
func _value(formula: Array, line: int) -> Variant:
	match formula[0]:
		"value":
			return formula[1]
		"name":
			return _get_value(formula[1])
		"visits":
			return _seen.get(_file, {}).get(formula[1], 0)
		"not":
			return not _is_true(_value(formula[1], line))
		"and":
			return _is_true(_value(formula[1], line)) and _is_true(_value(formula[2], line))
		"or":
			return _is_true(_value(formula[1], line)) or _is_true(_value(formula[2], line))
		"minus":
			return _count_up(0, _value(formula[1], line), "-", line)
		"==", "!=":
			return _is_same(_value(formula[1], line), _value(formula[2], line)) == (formula[0] == "==")
	return _count_up(_value(formula[1], line), _value(formula[2], line), formula[0], line)


static func _is_same(a: Variant, b: Variant) -> bool:
	if a == null or b == null:
		return not _is_true(a) and not _is_true(b)
	var both_numbers := (a is int or a is float) and (b is int or b is float)
	return a == b if both_numbers or typeof(a) == typeof(b) else str(a) == str(b) and (a is String or a is StringName) and (b is String or b is StringName)


func _count_up(a: Variant, b: Variant, how: String, line: int) -> Variant:
	if a is String and how == "+" or b is String and how == "+":
		return _in_words(a) + _in_words(b)
	for one: Variant in [a, b]:
		if one != null and not (one is int or one is float):
			push_error("BcTalk: %s:%d: '%s' only works with numbers, and this is %s." % [_file, line, how, var_to_str(one)])
			return 0
	var x: Variant = 0 if a == null else a
	var y: Variant = 0 if b == null else b
	match how:
		"+":
			return x + y
		"-":
			return x - y
		"*":
			return x * y
		"/", "%":
			if y == 0:
				push_error("BcTalk: %s:%d: this divides by 0." % [_file, line])
				return 0
			return x / float(y) if how == "/" else x % y if x is int and y is int else fmod(x, y)
		"<":
			return x < y
		">":
			return x > y
		"<=":
			return x <= y
	return x >= y


# Reading.

static var _files := {}


static func _read(file: String) -> Dictionary:
	if not FileAccess.file_exists(file):
		return {"steps": [] as Array[Dictionary], "places": {}, "used": {}, "set": {}, "lines": {}, "reached": {}, "problems": [{"code": "not_loaded", "severity": "error", "line": 0, "message": "%s is not there." % file, "hint": ""}] as Array[Dictionary]}
	var text := FileAccess.get_file_as_string(file)
	if not _files.has(file) or _files[file].text != text:
		var reader := Reader.new()
		reader.read(text)
		_files[file] = {"text": text, "steps": reader.steps, "places": reader.places, "problems": reader.problems, "used": reader.used, "set": reader.set_names, "lines": reader.place_lines, "reached": reader.reached}
	return _files[file]


## Makes steps of a text. A step is a Dictionary with "what", "line" and "place".
class Reader:
	extends RefCounted
	var steps: Array[Dictionary] = []
	var places := {} # The number of the first step of each.
	var place_lines := {}
	var reached := {} # The places that something goes to.
	var problems: Array[Dictionary] = []
	var used := {} # The names of values, with the first line they are in.
	var set_names := {}
	var _lines: Array[Dictionary] = []
	var _i := 0
	var _place := ""
	var _name := RegEx.create_from_string("^[A-Za-z_][A-Za-z0-9_]*$")
	var _speaker := RegEx.create_from_string("^([^:.?!,;{}\"]{0,40}?)(?:\\s*\\(([^()]*)\\))?\\s*:(?:\\s+|$)(.*)$")
	var _arrow := RegEx.create_from_string("^(.*?)\\s*->\\s*(\\S*)\\s*$")
	var _bracket := RegEx.create_from_string("^(.*)\\[\\s*([^\\[\\]]*)\\]\\s*$")
	var _hole := RegEx.create_from_string("\\{([^{}]*)\\}")

	func read(text: String) -> void:
		var number := 0
		for line in text.split("\n"):
			number += 1
			var bare := line.strip_edges()
			if bare and not bare.begins_with("#"):
				# A tab counts as four spaces.
				var before := line.replace("\t", "    ")
				_lines.append({"text": bare, "line": number, "deep": before.length() - before.strip_edges(true, false).length()})
		if _lines.is_empty():
			_wrong("talk_wrong", 1, "There is nothing in this file.")
			return
		if not _lines[0].text.begins_with("=="):
			_wrong("talk_wrong", _lines[0].line, "A file begins with a place: == start")
			_lines.push_front({"text": "== start", "line": _lines[0].line, "deep": 0})
		for line in _lines: # First, so that it is known where can be gone to.
			if line.text.begins_with("=="):
				var name: String = line.text.replace("=", "").strip_edges()
				if not _name.search(name) or name == "end":
					_wrong("talk_wrong", line.line, "'%s' can't be the name of a place. Use letters, numbers and _, and not 'end'." % name)
				elif place_lines.has(name):
					_wrong("talk_wrong", line.line, "There is a place '%s' already, in line %d." % [name, place_lines[name]])
				else:
					place_lines[name] = line.line
		while _i < _lines.size():
			var line := _lines[_i]
			_place = line.text.replace("=", "").strip_edges()
			if not places.has(_place):
				places[_place] = steps.size()
			_step("place", line.line)
			_i += 1
			var last_line: int = line.line
			if _block(0):
				if _i > 0:
					last_line = _lines[_i - 1].line
				_wrong("talk_loose_end", last_line, "After this line the conversation ends, because nothing says where it goes on.", "Write '-> name' of a place, or '-> end' if this is what you want.", "warning")
			_step("end", last_line)
		for step in steps:
			for key: String in ["to", "choices"]:
				if key == "to" and step.has("to") and step.to is String:
					step.to = _number_of(step.to)
				elif key == "choices" and step.has("choices"):
					for choice: Dictionary in step.choices:
						if choice.to is String:
							choice.to = _number_of(choice.to)

	## Lines that are at least this deep. Gives whether the conversation can go on after them.
	func _block(deep: int) -> bool:
		var goes_on := true
		var told := false
		var own := -1
		while _i < _lines.size():
			var line := _lines[_i]
			if line.text.begins_with("==") or line.deep < deep:
				break
			if own < 0:
				own = line.deep
			elif line.deep > own:
				_wrong("talk_wrong", line.line, "This line is deeper than the one before it, without a choice or an if above it.")
			elif line.deep < own:
				_wrong("talk_wrong", line.line, "This line isn't below any line above it. Give lines that belong together the same space in front.")
				own = line.deep
			if not goes_on and not told:
				told = true
				_wrong("talk_unreachable", line.line, "The conversation never gets here, because it always goes somewhere else before.", "", "warning")
			goes_on = _one(line, own) and goes_on
		return goes_on

	func _one(line: Dictionary, deep: int) -> bool:
		var text: String = line.text
		var word := text.get_slice(" ", 0).trim_suffix(":")
		var rest := text.substr(word.length()).strip_edges()
		if text.begins_with("->"):
			_i += 1
			_step("go", line.line).to = _goal(text.substr(2).strip_edges(), line.line)
			return false
		if text.begins_with("*"):
			return _choices(deep)
		if word == "if" and _looks_like(rest):
			return _if(deep)
		if word in ["else", "elif"] and (word == "elif" or rest in ["", ":"]):
			_i += 1
			_wrong("talk_wrong", line.line, "This '%s' has no 'if' above it." % word)
			_block(deep + 1)
			return true
		_i += 1
		if word == "set":
			_let(rest, line.line)
		elif word == "event":
			var name := rest.get_slice(" ", 0)
			var step := _step("event", line.line)
			step.name = name
			step.with = []
			if not _name.search(name):
				_wrong("talk_wrong", line.line, "An event has a name of letters, numbers and _: event open_gate")
			for part in Formula.parts(rest.substr(name.length())):
				step.with.append(_formula(part, line.line))
		else:
			_say(text, line.line)
		return true

	func _say(text: String, line: int) -> void:
		var step := _step("say", line)
		var found := _speaker.search(text)
		step.who = found.get_string(1).strip_edges() if found else ""
		step.mood = found.get_string(2).strip_edges() if found else ""
		_text(step, found.get_string(3) if found else text, line)
		if step.text == "":
			_wrong("talk_wrong", line, "'%s' says nothing." % step.who)

	func _text(into: Dictionary, text: String, line: int) -> void:
		into.text = text.strip_edges()
		into.line = line
		into.holes = {}
		for hole in _hole.search_all(text):
			into.holes[hole.get_string(1)] = _formula(hole.get_string(1), line)

	func _let(rest: String, line: int) -> void:
		var how := ""
		for one: String in ["+=", "-=", "="]:
			if not how and rest.contains(one):
				how = one
		var name := rest.get_slice(how, 0).strip_edges() if how else rest
		if not how or not _name.search(name):
			_wrong("talk_wrong", line, "This has to be: set name = value. Also possible: += and -=")
			return
		var step := _step("set", line)
		step.name = name
		step.how = how
		step.value = _formula(rest.substr(rest.find(how) + how.length()), line)
		if how != "=":
			used.get_or_add(name, line)
		set_names.get_or_add(name, line)

	func _choices(deep: int) -> bool:
		var ask := _step("ask", _lines[_i].line)
		ask.choices = []
		var goes_on := false
		var always := false
		var ways: Array[Dictionary] = []
		while _i < _lines.size() and _lines[_i].deep == deep and _lines[_i].text.begins_with("*"):
			var line := _lines[_i]
			_i += 1
			var choice := {"condition": [], "once": false, "to": steps.size()}
			var text: String = line.text.substr(1).strip_edges()
			var arrow := _arrow.search(text)
			var goal := ""
			if arrow:
				text = arrow.get_string(1)
				goal = arrow.get_string(2)
			var bracket := _bracket.search(text)
			while bracket:
				var inside := bracket.get_string(2)
				if inside == "once":
					choice.once = true
				elif inside.begins_with("if "):
					var one := _formula(inside.substr(3), line.line)
					choice.condition = ["and", one, choice.condition] if choice.condition else one
				else:
					_wrong("talk_wrong", line.line, "[%s] isn't known. Behind a choice can be [if gold >= 5] and [once]." % inside)
				text = bracket.get_string(1)
				bracket = _bracket.search(text)
			_text(choice, text, line.line)
			if choice.text == "":
				_wrong("talk_wrong", line.line, "This choice has no text.")
			ask.choices.append(choice)
			always = always or not choice.once and not choice.condition
			if arrow:
				choice.to = _goal(goal, line.line)
				if _i < _lines.size() and _lines[_i].deep > deep and not _lines[_i].text.begins_with("=="):
					_wrong("talk_unreachable", _lines[_i].line, "The conversation never gets here, because the choice above it goes somewhere else.", "Put the '->' below these lines.", "warning")
					_block(deep + 1)
			elif _block(deep + 1):
				goes_on = true
				ways.append(_step("go", _lines[_i - 1].line))
		for way in ways:
			way.to = steps.size()
		ask.to = steps.size() # When none of them is possible.
		return goes_on or not always

	func _if(deep: int) -> bool:
		var goes_on := false
		var has_else := false
		var ways: Array[Dictionary] = []
		while _i < _lines.size() and _lines[_i].deep == deep:
			var line := _lines[_i]
			var word: String = line.text.get_slice(" ", 0).trim_suffix(":")
			var rest: String = line.text.substr(word.length()).strip_edges().trim_suffix(":").strip_edges()
			var test := {}
			if word == "else" and rest == "" and not has_else:
				has_else = true
			elif word == ("elif" if ways else "if") and not has_else:
				test = _step("unless", line.line)
				test.condition = _formula(rest, line.line)
			else:
				break
			_i += 1
			if _i >= _lines.size() or _lines[_i].deep <= deep or _lines[_i].text.begins_with("=="):
				_wrong("talk_wrong", line.line, "There has to be something below this '%s', with more space in front." % word)
			var more := _block(deep + 1)
			goes_on = goes_on or more
			var way := _step("go", line.line)
			ways.append(way)
			if test:
				test.to = steps.size()
			if has_else:
				break
		for way in ways:
			way.to = steps.size()
		return goes_on or not has_else

	func _step(what: String, line: int) -> Dictionary:
		var step := {"what": what, "line": line, "place": _place}
		steps.append(step)
		return step

	## A text for now, because the place can be further on.
	func _goal(name: String, line: int) -> String:
		if name != "end" and not place_lines.has(name):
			var known: Array = place_lines.keys()
			known.sort_custom(func(a: String, b: String) -> bool: return a.similarity(name) > b.similarity(name))
			_wrong("talk_leads_nowhere", line, "There is no place '%s' in this file." % name, "Did you mean '%s'?" % known[0] if known and known[0].similarity(name) > 0.4 else "Places: %s, and 'end'." % ", ".join(place_lines.keys()))
			return "end"
		if name != _place:
			reached[name] = true
		return name

	func _number_of(name: String) -> int:
		if name != "end":
			return places[name]
		if not places.has("end"):
			places["end"] = steps.size()
			steps.append({"what": "end", "line": 0, "place": "end"})
		return places["end"]

	## "if you go there" is a text, "if gold > 5" is not.
	func _looks_like(text: String) -> bool:
		return Formula.new().read(text.trim_suffix(":")).is_empty() or RegEx.create_from_string("[<>=]").search(text) != null

	func _formula(text: String, line: int) -> Array:
		var formula := Formula.new()
		var error := formula.read(text)
		if error:
			_wrong("talk_wrong", line, "'%s' can't be read: %s" % [text.strip_edges(), error])
			return ["value", 0]
		for name: String in formula.names:
			used.get_or_add(name, line)
		for name: String in formula.places:
			if not place_lines.has(name):
				_wrong("talk_leads_nowhere", line, "There is no place '%s' in this file." % name)
		return formula.made

	func _wrong(code: String, line: int, message: String, hint := "", severity := "error") -> void:
		problems.append({"code": code, "severity": severity, "line": line, "message": message, "hint": hint})


## Reads "gold >= 5 and not met_anna" into lists. It knows numbers, texts, names, visits(place) and these signs, no more.
class Formula:
	extends RefCounted
	const LEVELS := [["or"], ["and"], ["==", "!=", "<=", ">=", "<", ">"], ["+", "-"], ["*", "/", "%"]]
	var made := []
	var names := []
	var places := []
	var _words := PackedStringArray()
	var _at := 0
	var _error := ""
	static var _word := RegEx.create_from_string("\\s*(\"[^\"]*\"|'[^']*'|[0-9]+(?:\\.[0-9]+)?|[A-Za-z_][A-Za-z0-9_]*|==|!=|<=|>=|&&|\\|\\||[-+*/%<>()!,=]|\\S)")

	## Cuts at the commas that aren't in a text.
	static func parts(text: String) -> PackedStringArray:
		var found := PackedStringArray()
		var one := ""
		for word in _word.search_all(text):
			if word.get_string(1) == ",":
				found.append(one)
				one = ""
			else:
				one += " " + word.get_string(1)
		if one or found:
			found.append(one)
		return found

	## Gives what is wrong, or an empty text.
	func read(text: String) -> String:
		for word in _word.search_all(text):
			_words.append(word.get_string(1))
		if _words.is_empty():
			return "there is nothing here."
		made = _level(0, 0)
		if not _error and _at < _words.size():
			_error = "'%s' doesn't fit here.%s" % [_words[_at], " Did you mean '=='?" if _words[_at] == "=" else ""]
		return _error

	func _level(level: int, depth: int) -> Array:
		if depth > 30:
			_error = "this is too deep."
			return []
		if level == LEVELS.size():
			return _one(depth)
		var left := _level(level + 1, depth)
		while not _error and _at < _words.size():
			var sign: String = {"&&": "and", "||": "or"}.get(_words[_at], _words[_at])
			if not sign in LEVELS[level]:
				break
			_at += 1
			left = [sign, left, _level(level + 1, depth)]
		return left

	func _one(depth: int) -> Array:
		if _at >= _words.size():
			_error = "something is missing at the end."
			return []
		var word := _words[_at]
		_at += 1
		if word in ["not", "!"]:
			return ["not", _level(2, depth + 1)]
		if word == "-":
			return ["minus", _one(depth + 1)]
		if word == "(":
			var inside := _level(0, depth + 1)
			if not _error and (_at >= _words.size() or _words[_at] != ")"):
				_error = "a ')' is missing."
			_at += 1
			return inside
		if word[0] in ["\"", "'"] and word.length() > 1:
			return ["value", word.substr(1, word.length() - 2)]
		if word.is_valid_int():
			return ["value", word.to_int()]
		if word.is_valid_float():
			return ["value", word.to_float()]
		if word in ["true", "false"]:
			return ["value", word == "true"]
		if word == "visits":
			if _at + 2 < _words.size() and _words[_at] == "(" and _words[_at + 2] == ")":
				var place := _words[_at + 1].trim_prefix("\"").trim_suffix("\"")
				places.append(place)
				_at += 3
				return ["visits", place]
			_error = "it has to be visits(name of a place)."
			return []
		if word.is_valid_identifier() and not word in ["and", "or"]:
			if _at < _words.size() and _words[_at] == "(":
				_error = "there is no '%s()'. Only visits(place) is known." % word
			names.append(word)
			return ["name", word]
		_error = "'%s' doesn't fit here." % word
		return []
