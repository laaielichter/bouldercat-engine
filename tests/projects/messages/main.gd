extends Node2D
# Every function makes one mistake, so that the engine gives its message about it. See tools/bouldercat/hints.py.

signal struck

const LIST := [1, 2]


func _ready() -> void:
	$Area.body_entered.connect(_collision)
	for method in get_script().get_script_method_list():
		if not method.name.begins_with("_") and not method.name.begins_with("@"):
			Callable(self, method.name).call()


func nothing_there() -> void:
	var node: Variant = null
	node.position = Vector2.ZERO


func nothing_to_call() -> void:
	var node: Variant = null
	node.play()


func nothing_of_a_class() -> void:
	var node: Node = null
	node.get_name()


func nothing_to_go_through() -> void:
	var list: Variant = null
	for one: Variant in list:
		print(one)


func empty_callable() -> void:
	Callable().call()


func no_node() -> void:
	get_node("Gone")


func freed() -> void:
	var node := Node.new()
	node.free()
	node.get_name()


func freed_in_lambda() -> void:
	var node := Node.new()
	var later := func() -> void: print(node)
	node.free()
	later.call()


func no_function() -> void:
	var node: Variant = self
	node.jump()


func no_key() -> void:
	var values := {"a": 1}
	print(values.b)


func no_property() -> void:
	var node: Variant = self
	print(node.health)


func no_property_to_set() -> void:
	var node: Variant = self
	node.health = 3


func outside_list() -> void:
	print([1][LIST.size()])


func not_in_scene() -> void:
	var node := Node3D.new()
	node.global_position = Vector3.ONE
	node.free()


func no_tree() -> void:
	var node := Node.new()
	node.get_tree()
	node.free()


func constant_list() -> void:
	LIST.append(3)


func constant_dictionary() -> void:
	var values := {}
	values.make_read_only()
	values.a = 1


func without_end() -> void:
	without_end()


func looks_at_itself() -> void:
	var node := Node3D.new()
	add_child(node)
	node.look_at(node.global_position)


func flat() -> void:
	var node := Node3D.new()
	add_child(node)
	node.scale = Vector3.ZERO
	print(node.global_transform.affine_inverse())


func by_zero() -> void:
	var none := LIST.size() - 2
	print(3 / none)


func other_array() -> void:
	var words: Variant = ["a"]
	var numbers: Array[int] = words
	print(numbers)


func other_type() -> void:
	var word: Variant = "a"
	var number: int = word
	print(number)


func other_operands() -> void:
	var word: Variant = "a"
	print(word + 1)


func no_animation() -> void:
	var player := AnimationPlayer.new()
	add_child(player)
	player.play("walk")


func connects_twice() -> void:
	struck.connect(_collision)
	struck.connect(_collision)


func disconnects_nothing() -> void:
	tree_exited.disconnect(_collision)


func two_parents() -> void:
	$Child.add_child($Early)


func free_while_it_runs() -> void:
	free()


func connects_nothing() -> void:
	connect("strukc", _collision)


func emits_nothing() -> void:
	emit_signal("strukc")


func tween_without_steps() -> void:
	create_tween()


func tween_of_nothing() -> void:
	create_tween().tween_property(self, "positoin", Vector2.ONE, 1.0)


func tween_of_another_kind() -> void:
	var tween := create_tween()
	tween.tween_property(self, "position", "a", 1.0)


func no_action() -> void:
	Input.is_action_pressed("jmp")


func too_few_values() -> void:
	print("%d of %d" % [1])


func timer_outside() -> void:
	var timer := Timer.new()
	timer.start()
	timer.free()


func no_file() -> void:
	load("res://gone.png")


func no_scene() -> void:
	load("res://gone.tscn")


func same_port() -> void:
	var one := ENetMultiplayerPeer.new()
	var port := 20000 + randi() % 10000
	while one.create_server(port) != OK:
		port += 1
	ENetMultiplayerPeer.new().create_server(port)


func not_for_others() -> void:
	rpc("no_action")


func _collision(_body: Node) -> void:
	$Area/Shape.disabled = true
	$Area.monitoring = false
	remove_child($Area)
