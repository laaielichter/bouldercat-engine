extends Node2D
## A siege. Every step all monsters go one cell, in the order in which they came, and then all towers shoot, in the order in
## which they were built.

const Monster := preload("monster.gd")
const Tower := preload("tower.gd")
const Field := preload("field.gd")
const STEP := 0.25

## How many monsters come in each step.
@export var crowd := 1

var gold := 60
var lives := 20
var steps := 0
var random := RandomNumberGenerator.new()
var _came := 0
var _time := 0.0
var _monsters: Array[Monster] = [] # In the order in which they came.
var _towers: Array[Tower] = []
# Who stands in each cell. Two fit, and nobody stands in _second alone.
var _first: Array[Monster] = []
var _second: Array[Monster] = []
var _changed := true

@onready var field: Field = $Field


func _ready() -> void:
	begin(Vector2i(40, 24), Vector2i(39, 12), 7)
	for y in range(3, 21):
		build_wall(Vector2i(12, y))
	for y in range(0, 16):
		build_wall(Vector2i(24, y))
	for place: Vector2i in [Vector2i(10, 1), Vector2i(14, 21), Vector2i(26, 17), Vector2i(34, 12)]:
		build_tower(place)


## An empty field, for a new game.
func begin(size: Vector2i, gate: Vector2i, chance: int) -> void:
	for thing in $Monsters.get_children() + $Towers.get_children():
		thing.free()
	_monsters.clear()
	_towers.clear()
	field.begin(size, gate)
	_first.clear()
	_first.resize(field.steps.size())
	_second.clear()
	_second.resize(field.steps.size())
	random.seed = chance
	gold = 60
	lives = 20
	steps = 0
	_came = 0
	_changed = true


func _physics_process(delta: float) -> void:
	_time += delta
	if _time >= STEP and lives > 0:
		_time -= STEP
		step()


func step() -> void:
	steps += 1
	var before := _monsters.size()
	var gone := _walk() + _shoot()
	if gone:
		_monsters = _monsters.filter(func(monster: Monster) -> bool: return not monster.is_queued_for_deletion())
	assert(_monsters.size() == before - gone)
	for i in crowd:
		come(Vector2i(0, random.randi_range(0, field.size.y - 1)), random.randi_range(6, 12) + steps / 20)
	_changed = true


# Every monster goes one cell nearer to the gate, if there is room. Returns how many are gone.
func _walk() -> int:
	var gone := 0
	var ways := field.steps
	var sides := field.sides
	for monster in _monsters:
		var place := monster.place
		var best_steps := ways[place]
		if best_steps == 0:
			lives -= 1
			_leave(monster)
			monster.queue_free()
			gone += 1
			continue
		var best := place
		for side in sides:
			var next := place + side
			var next_steps := ways[next]
			if next_steps >= 0 and next_steps < best_steps and not _second[next]:
				best = next
				best_steps = next_steps
		if best != place:
			_leave(monster)
			_enter(monster, best)
	return gone


# Every tower shoots the monster that is nearest to the gate. Of those the weakest, and of those the one that came first.
func _shoot() -> int:
	var gone := 0
	var ways := field.steps
	for tower in _towers:
		var best: Monster = null
		var best_steps := 0
		for place in tower.reached:
			var monster := _first[place]
			if not monster or best and ways[place] > best_steps:
				continue
			var other := _second[place]
			if other and _goes_first(other, monster):
				monster = other
			if not best or ways[place] < best_steps or _goes_first(monster, best):
				best = monster
				best_steps = ways[place]
		tower.target = best.number if best else -1
		if best:
			best.health -= tower.damage
			if best.health <= 0:
				gold += 1
				_leave(best)
				best.queue_free()
				gone += 1
	return gone


func _goes_first(a: Monster, b: Monster) -> bool:
	return a.health < b.health or a.health == b.health and a.number < b.number


func _leave(monster: Monster) -> void:
	var place := monster.place
	if _first[place] == monster:
		_first[place] = _second[place]
	_second[place] = null


func _enter(monster: Monster, place: int) -> void:
	if _first[place]:
		_second[place] = monster
	else:
		_first[place] = monster
	monster.place = place
	monster.position = field.middle_of_number(place)


## Two monsters fit in a cell, so when it is full nobody comes.
func come(cell: Vector2i, health: int) -> void:
	if not field.is_free(cell) or _second[field.number_of(cell)]:
		return
	var monster: Monster = preload("monster.tscn").instantiate()
	_came += 1
	monster.number = _came
	monster.health = health
	_enter(monster, field.number_of(cell))
	_monsters.append(monster)
	$Monsters.add_child(monster)
	_changed = true


## A wall may not stand on something, and may not close the way of anybody. Gives false when it can't be built.
func build_wall(cell: Vector2i) -> bool:
	if not _is_empty(cell):
		return false
	field.set_free(cell, false)
	if not field.has_way_from(Vector2i(0, field.size.y / 2)) or _is_someone_closed_in():
		field.set_free(cell, true)
		return false
	return true


func _is_someone_closed_in() -> bool:
	var ways := field.steps
	for monster in _monsters:
		if ways[monster.place] < 0:
			return true
	return false


func break_wall(cell: Vector2i) -> bool:
	if not Rect2i(Vector2i.ZERO, field.size).has_point(cell) or field.is_free(cell):
		return false
	field.set_free(cell, true)
	return true


## Monsters walk under the towers.
func build_tower(cell: Vector2i, reach := 4, damage := 3) -> bool:
	if not _is_empty(cell):
		return false
	var tower: Tower = preload("tower.tscn").instantiate()
	tower.cell = cell
	tower.damage = damage
	tower.position = field.middle_of(cell)
	for y in range(-reach, reach + 1):
		for x in range(-reach, reach + 1):
			var place := cell + Vector2i(x, y)
			if x * x + y * y <= reach * reach and Rect2i(Vector2i.ZERO, field.size).has_point(place):
				tower.reached.append(field.number_of(place))
	_towers.append(tower)
	$Towers.add_child(tower)
	return true


func _is_empty(cell: Vector2i) -> bool:
	if not field.is_free(cell) or cell == field.gate or _first[field.number_of(cell)]:
		return false
	return not _towers.any(func(tower: Tower) -> bool: return tower.cell == cell)


func _process(_delta: float) -> void:
	if not _changed:
		return
	_changed = false
	var weakest := 0
	for monster in _monsters:
		weakest = monster.health if weakest == 0 else mini(weakest, monster.health)
	$Line.text = "Gold %d    Lives %d    Monsters %d    Weakest %d" % [gold, lives, _monsters.size(), weakest]


## Everything that matters in the game.
func agent_state() -> Dictionary:
	return {
		"steps": steps, "gold": gold, "lives": lives,
		"monsters": _monsters.map(func(monster: Monster) -> Array: return [monster.number, field.cell_of(monster.place), monster.health]),
		"targets": _towers.map(func(tower: Tower) -> int: return tower.target),
	}
