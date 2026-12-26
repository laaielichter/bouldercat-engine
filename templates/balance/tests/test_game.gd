extends RefCounted


func test_the_pole_falls_by_itself(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	main.policy = null
	main.start()
	await t.frames(300)
	t.ok(absf(main.angle) > 0.21, "nobody holds it up")


func test_network_computes(t) -> void:
	var file := FileAccess.open("user://network.json", FileAccess.WRITE)
	file.store_string('{"layers": [{"weights": [[1.0, 2.0]], "bias": [0.5]}, {"weights": [[2.0]], "bias": [-1.0]}]}')
	file.close()
	var network := BcMlp.load_file("user://network.json")
	t.near(network.run(PackedFloat32Array([0.1, -0.2]))[0], 2.0 * tanh(0.2) - 1.0, 0.0001)
