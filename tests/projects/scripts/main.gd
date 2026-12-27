extends Node
## Everything that the switch "fast_scripts" takes a shorter way for. The lines that begin with "R " have to be the same as in
## expected.txt, which was made with the official Godot 4.8.

const BaseScript = preload("res://base.gd")
const ChildScript = preload("res://child.gd")
const GrandScript = preload("res://grand.gd")
class Inner:
	var v := 7
	var other: Inner
	func get_v() -> int: return v
	func _to_string() -> String: return "inner%d" % v
class Holder extends RefCounted:
	var next
	var value := 3
	func take(): return next

func out(name: String, value) -> void: print("R ", name, " = ", value)

func _ready() -> void:
	for turn in 3:
		for script in [BaseScript, ChildScript, GrandScript]:
			var n = script.new()
			add_child(n)
			out("who", [n.who(), n.call_who(), n.add(1), n.add(1, 2), n.many(1, "b", null), n.still(3)])
			n.plain = 5; n.typed = 3; n.anything = [1]; n.with_set = 4
			out("vars", [n.plain, n.typed, typeof(n.typed), n.anything, n.with_set, n.with_get])
			n.anything = null
			out("null", n.anything)
			n.numbers = [4, 5] as Array[int]
			out("array", [n.numbers, n.give_array(), n.give_argument(n)==n, n.recurse(50)])
			n.notification(4242); n.notification(4242)
			out("seen", n.get("seen"))
			out("dynamic", [n.call("who"), n.callv("add", [2, 3]), Callable(n, "add").call(5), n.add.bind(7).call(1), n.has_method("who")])
			out("wait", await n.waits())
			n.queue_free()
			await get_tree().process_frame
			out("gone", is_instance_valid(n))
	var script := GDScript.new()
	script.source_code = "extends RefCounted\nvar x := 1\nfunc f(): return 1\n"
	script.reload()
	var o = script.new()
	out("before", [o.f(), o.x])
	o = null
	script.source_code = "extends RefCounted\nvar y := 9\nvar x := 2\nfunc g(): return 5\nfunc f(): return [2, g()]\n"
	out("reload", script.reload())
	o = script.new()
	out("after", [o.f(), o.x, o.y])
	o.x = 6
	out("after set", [o.x, o.y])
	# The last reference disappears while its own member is read.
	var h = Holder.new(); h.next = Holder.new(); h.next.value = 8
	h = h.next
	out("chain", h.value)
	var list = Holder.new(); var at = list
	for i in 100: at.next = Holder.new(); at.next.value = i; at = at.next
	var sum := 0
	while list != null: sum += list.value; list = list.next
	out("list", sum)
	var i1 := Inner.new(); i1.other = Inner.new(); i1.other.v = 11
	out("inner", [i1.get_v(), i1.other.get_v(), str(i1.other)])
	var d := {"a": 1, &"b": 2, 3: "c", 3.5: "d", null: 0, Vector2(1, 2): 4}
	d.a = 10; d.new = 5
	out("dict", [d.a, d.b, d[3], d[3.5], d[null], d[Vector2(1, 2)], d.get(3.0), d.has("b"), d.has(&"a"), d.new])
	var t: Dictionary[String, int] = {"z": 1}; t.z = 4
	out("typed dict", [t.z, t["z"], {1: 1}.has(1.0), {NAN: 1}.has(NAN)])
	var results := [0, 0, 0, 0, 0, 0, 0, 0]
	var id := WorkerThreadPool.add_group_task(func(k: int) -> void:
		var x = ChildScript.new()
		for r in 3000: x.plain = x.add(x.plain, 1); x.who()
		results[k] = x.plain
		x.free(), 8)
	WorkerThreadPool.wait_for_group_task_completion(id)
	out("threads", results)
	# Scripts change while other threads call.
	var stop := [false]
	var id2 := WorkerThreadPool.add_task(func() -> void:
		var x = ChildScript.new(); var bad := 0
		while not stop[0]:
			if x.add(1, 1) != 2 or x.who() != "child+base": bad += 1
		out("bad", bad); x.free())
	for r in 200:
		var s := GDScript.new(); s.source_code = "extends RefCounted\nfunc f(): return %d\n" % r; s.reload()
		if s.new().f() != r: out("wrong", r)
	stop[0] = true
	WorkerThreadPool.wait_for_task_completion(id2)
	print("DONE")
	get_tree().quit()
