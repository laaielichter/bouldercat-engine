extends Node2D
## A siege. Every step all monsters go one cell, in the order in which they came, and then all towers shoot, in the order in
## which they were built.

const STEP := 0.25

## How many monsters come in each step.
@export var crowd := 1

var gold := 60
var lives := 20
var steps := 0
var random := RandomNumberGenerator.new()
var _came := 0
var _time := 0.0

@onready var field: Node2D = $Field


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
	field.size = size
	field.gate = gate
	field.walls.clear()
	random.seed = chance
	gold = 60
	lives = 20
	steps = 0
	_came = 0


func _physics_process(delta: float) -> void:
	_time += delta
	if _time >= STEP and lives > 0:
		_time -= STEP
		step()


func step() -> void:
	steps += 1
	for monster: Node2D in monsters():
		monster.act()
	for tower: Node2D in $Towers.get_children():
		tower.act()
	for i in crowd:
		come(Vector2i(0, random.randi_range(0, field.size.y - 1)), random.randi_range(6, 12) + steps / 20)


func monsters() -> Array:
	return $Monsters.get_children().filter(func(monster: Node) -> bool: return not monster.is_queued_for_deletion())


## Two monsters fit in a cell, so when it is full nobody comes.
func come(cell: Vector2i, health: int) -> void:
	if not field.is_free(cell) or monsters().filter(func(monster: Node2D) -> bool: return monster.cell == cell).size() >= 2:
		return
	var monster := preload("monster.tscn").instantiate()
	_came += 1
	monster.number = _came
	monster.cell = cell
	monster.health = health
	monster.position = field.middle_of(cell)
	$Monsters.add_child(monster)


func remove(monster: Node2D) -> void:
	monster.queue_free()


## A wall may not stand on something, and may not close the way of anybody. Gives false when it can't be built.
func build_wall(cell: Vector2i) -> bool:
	if not _is_empty(cell):
		return false
	field.walls.append(cell)
	var start := Vector2i(0, field.size.y / 2)
	var closed: bool = field.steps_to_gate(start) < 0
	for monster: Node2D in monsters():
		if field.steps_to_gate(monster.cell) < 0:
			closed = true
	if closed:
		field.walls.erase(cell)
	return not closed


func break_wall(cell: Vector2i) -> bool:
	if not field.walls.has(cell):
		return false
	field.walls.erase(cell)
	return true


## Monsters walk under the towers.
func build_tower(cell: Vector2i, reach := 4, damage := 3) -> bool:
	if not _is_empty(cell):
		return false
	var tower := preload("tower.tscn").instantiate()
	tower.cell = cell
	tower.reach = reach
	tower.damage = damage
	tower.position = field.middle_of(cell)
	$Towers.add_child(tower)
	return true


func _is_empty(cell: Vector2i) -> bool:
	if not field.is_free(cell) or cell == field.gate:
		return false
	for tower: Node2D in $Towers.get_children():
		if tower.cell == cell:
			return false
	for monster: Node2D in monsters():
		if monster.cell == cell:
			return false
	return true


func _process(_delta: float) -> void:
	var weakest := 0
	for monster: Node2D in monsters():
		weakest = monster.health if weakest == 0 else mini(weakest, monster.health)
	$Line.text = "Gold %d    Lives %d    Monsters %d    Weakest %d" % [gold, lives, monsters().size(), weakest]


## Everything that matters in the game.
func agent_state() -> Dictionary:
	return {
		"steps": steps, "gold": gold, "lives": lives,
		"monsters": monsters().map(func(monster: Node2D) -> Array: return [monster.number, monster.cell, monster.health]),
		"targets": $Towers.get_children().map(func(tower: Node2D) -> int: return tower.target),
	}
