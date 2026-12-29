extends Node2D
## What a release build does when a script uses an object that is null, freed or of the wrong class, or a value that can't be converted.
## Run one case:   CASE=null_loop <godot release build> --headless --path .        Without CASE it prints the names of all cases.
## A case is good if it prints its RESULT line, the values in `expected`, and the exit code is 0. Without the patch many of them close the game.
const Thing = preload("res://thing.gd")
var no_node: Node = null
var no_thing: Thing = null
var no_3d: Node3D = null
var nothing: Variant = null
var text: Variant = "text"
var dangling: Variant

var expected := {
	"null_loop": "0", "null_script_loop": "0 0 0 0 0", "null_chain": "0", "null_math": "(1.0, 2.0, 3.0) 0", "null_typed": "[3] true true Node",
	"null_await": "0", "null_unknown": "<null> <null> <null>", "loop_outside_tree": "not stuck",
	"freed_script": "0 0", "freed_node": "0 0", "freed_reused": "200 of 200 untouched", "freed_argument": "200 of 200 untouched, 0 wrong",
	"freed_cast": "[true, true, true, true]",
	"freed_returned": "0 of 60000 alive",
	"cast_null": "true 0 0", "assign_null": "true 0 0 0.0 0", "assign_wrong": "true 0.0 0 0", "return_null": "0 0 0.0 0",
	"outside_array": "true 0 0.0", "missing_key": "true 0.0", "stopped_function": "0 0", "repeated": "[3, 0, 1]", "keeps_value": "3 2",
	"wrong_class": "300 of 300 untouched", "right_class": "(1.0, 1.0, 1.0) <null> 3", "all_exists": "2 7 11 1 0 0 (2.0, 4.0, 6.0) 4 1.5",
}

func _ready() -> void:
	var name_of_case := OS.get_environment("CASE")
	if name_of_case.is_empty():
		print("CASES ", " ".join(PackedStringArray(expected.keys())))
	else:
		print("BEGIN ", name_of_case)
		var answer: String = str(await call(name_of_case))
		print("RESULT ", name_of_case, " ", "GOOD" if answer == expected[name_of_case] else "WRONG", " ", answer)
	get_tree().quit()

func null_loop() -> int:
	var count := 0
	for x in no_node.get_children(): count += 1
	return count
func null_script_loop() -> String:
	var a := 0; var b := 0; var c := 0; var d := 0; var e := 0
	for x in no_thing.give(): a += 1
	for x: int in no_thing.give_typed(): b += x
	for x in no_thing.list: c += 1
	for x in no_thing.give_packed(): d += x
	for x in no_thing.give_book(): e += 1
	return "%d %d %d %d %d" % [a, b, c, d, e]
func null_chain() -> int:
	return no_node.get_parent().get_children().size() + no_node.get_tree().get_nodes_in_group(&"x").size()
func null_math() -> String:
	var v := no_3d.global_transform * Vector3(1, 2, 3)
	return str(v, " ", no_3d.name.length())
func null_typed() -> String:
	var a: Array[int] = no_thing.give_typed(); var b: Array[Node] = no_node.get_children()
	a.append(3)
	return str(a, " ", a.is_typed(), " ", b.is_typed(), " ", b.get_typed_class_name())
func null_await() -> int:
	var l: Array = await no_thing.give()
	return l.size()
func null_unknown() -> String:
	var o: Object = self; var g: Variant = no_thing
	return str(o.call("does_not_exist"), " ", g.what(), " ", g.field)
## The script waits for a frame in a loop, but its node has already left the tree. Then get_tree() is null and there is nothing to wait for.
func loop_outside_tree() -> String:
	var loose := Node.new(); add_child(loose)
	var wait := func() -> void:
		var end := Time.get_ticks_msec() + 3000
		while Time.get_ticks_msec() < end: await loose.get_tree().process_frame
	wait.call()
	for i in 3: await get_tree().process_frame
	remove_child(loose)
	var start := Time.get_ticks_msec()
	await get_tree().create_timer(0.2).timeout
	loose.free()
	return "stuck" if Time.get_ticks_msec() - start > 1500 else "not stuck"
func freed_script() -> String:
	var x: Thing = Thing.new(); x.free()
	var count := 0
	for i in x.give(): count += 1
	for i in x.list: count += 1
	x.list = [9]
	return str(count, " ", x.give_book().size())
func freed_node() -> String:
	var x := Node3D.new(); add_child(x); x.free()
	var count := 0
	for i in x.get_children(): count += 1
	x.queue_free(); x.set_process(false); x.position = Vector3.ONE
	return str(count, " ", x.get_child_count())
## The memory of the freed nodes belongs to other nodes by now. Those must not change.
func freed_reused() -> String:
	var gone: Array[Node] = []; var others: Array[Node] = []
	for i in 200: gone.append(Node.new())
	for x in gone: x.free()
	for i in 200: var y := Node.new(); y.name = "n%d" % i; others.append(y)
	for x in gone: x.name = "broken"; x.set_name("broken"); x.set_meta("a", 1)
	var good := 0
	for i in 200: good += int(others[i].name == StringName("n%d" % i) and not others[i].has_meta("a"))
	for y in others: y.free()
	return "%d of 200 untouched" % good
## So many nodes that the allocator gives their memory back to the system. Reading it closes the game, so a check may not do that either.
func freed_returned() -> String:
	var gone: Array = []; var alive := 0
	for i in 60000: gone.append(Node3D.new())
	for i in range(gone.size() - 1, -1, -1): gone[i].free()
	await get_tree().create_timer(0.2).timeout
	for i in gone.size():
		var x: Node3D = gone[i]
		if is_instance_valid(x): alive += 1
	return "%d of 60000 alive" % alive
func freed_argument() -> String:
	var gone: Array[Node] = []; var others: Array[Node] = []
	for i in 200: gone.append(Node.new())
	for x in gone: x.free()
	for i in 200: others.append(Node.new())
	var parent := Node.new(); var wrong := 0
	for x in gone: parent.add_child(x); wrong += int(parent.is_ancestor_of(x)); parent.remove_child(x)
	var good := 0
	for y in others: good += int(y.get_parent() == null)
	wrong += parent.get_child_count()
	return "%d of 200 untouched, %d wrong" % [good, wrong]
func _dangling_3d() -> Node3D: return dangling
func _dangling_thing() -> Thing: return dangling
func freed_cast() -> String:
	var out := []
	for turn in 40:
		var o := MeshInstance3D.new(); dangling = o; o.free()
		var fill: Array = []
		for i in 6: fill.append(PackedByteArray([turn, i, 3, 4]).duplicate())
		var a = dangling as Node3D; var b = dangling as Thing; var c := _dangling_3d(); var d := _dangling_thing()
		out = [a == null, b == null, c == null, d == null]
	return str(out)
func cast_null() -> String:
	return str((nothing as Array).is_empty(), " ", (nothing as Dictionary).size(), " ", (nothing as PackedInt32Array).size())
func assign_null() -> String:
	var l: Array = nothing; var d: Dictionary = nothing; var p: PackedVector3Array = nothing; var v: Vector3 = nothing; var i: int = nothing
	return str(l.is_empty(), " ", d.size(), " ", p.size(), " ", v.x, " ", i)
func assign_wrong() -> String:
	var l: Array = text; var v: Vector3 = text
	return str(l.is_empty(), " ", v.x, " ", (text as Array).size(), " ", (text as Dictionary).size())
func _give_array() -> Array: return nothing
func _give_book() -> Dictionary[String, int]: return nothing
func _give_vector() -> Vector3: return nothing
func _give_wrong() -> Array: return text
func return_null() -> String:
	var count := 0
	for i in _give_array(): count += 1
	return str(count, " ", _give_book().size(), " ", _give_vector().x, " ", _give_wrong().size())
func outside_array() -> String:
	var l: Array[Array] = [[1]]; var p := PackedStringArray(["a"]); var a: Array[Vector3] = []
	return str(l[7].is_empty(), " ", p[7].length(), " ", a[3].x)
func missing_key() -> String:
	var d: Dictionary[String, Array] = {"a": [1]}; var e: Dictionary[String, Vector3] = {}
	return str(d["b"].is_empty(), " ", e["c"].x)
func _stops() -> Array[int]:
	var l: Array[int] = nothing
	return l
func _stops_too() -> Dictionary:
	var l: Array[int] = [1]
	l = nothing
	return {"a": l}
func stopped_function() -> String:
	var sum := 0
	for i: int in _stops(): sum += i
	return str(sum, " ", _stops_too().size())
## The same place first with a value and then without. The value of the previous time must not stay.
func repeated() -> String:
	var sizes := []
	for w: Variant in [[1, 2, 3], null, [1]]: sizes.append((w as Array).size())
	return str(sizes)
func keeps_value() -> String:
	var i: int = 3; var l: Array = [1, 2]; var d := {}
	i = d.get("gone"); l = d.get("gone")
	return str(i, " ", l.size())
## A StandardMaterial3D in a variable for a ShaderMaterial. A release build used its memory as if it were one.
func wrong_class() -> String:
	var materials: Array = []; var good := 0
	for i in 300: materials.append(StandardMaterial3D.new())
	var before := str(materials[7].metallic, materials[7].roughness, materials[7].uv1_scale)
	for w: Variant in materials:
		var m: ShaderMaterial = w
		m.set_shader_parameter("strength", 1.0); m.shader = null
	for w: Variant in materials: good += int(str(w.metallic, w.roughness, w.uv1_scale) == before)
	materials.clear()
	return "%d of 300 untouched" % good
## A class higher or lower in the tree must keep working, without a message.
func right_class() -> String:
	var a: Array = [MeshInstance3D.new(), null, ShaderMaterial.new()]
	var n: Node3D = a[0]; var l: Node = a[1]; var m: Material = a[2]
	n.position = Vector3.ONE; m.render_priority = 3
	var out := str(n.position, " ", l, " ", m.render_priority); n.free()
	return out
## Everything exists: nothing may change, and there may be no message.
func all_exists() -> String:
	var t := Thing.new(); var n := Node3D.new(); add_child(n); n.position = Vector3(1, 2, 3)
	var sum := 0; var packed := 0
	for x: int in t.give_typed(): sum += x
	for x in t.give_packed(): packed += x
	var w: Variant = 1.5
	var out := str(t.give().size(), " ", sum, " ", packed, " ", t.give_book()["a"], " ", n.get_children().size(), " ", (n.get_child_count() as int), " ", n.transform * Vector3(1, 2, 3), " ", await _later(4), " ", w as float)
	t.free(); n.free()
	return out
func _later(x: int) -> int:
	await get_tree().process_frame
	return x
