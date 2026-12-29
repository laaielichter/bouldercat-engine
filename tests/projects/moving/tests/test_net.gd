extends RefCounted
## What the server does with the input of somebody else, who may be slow, gone, or cheating.

const DELTA := 1.0 / 60.0

var runner: Node
var net := BcNet.it
var key := 0


# A runner whose player isn't here, and as many ticks of input as we want.
func _runner(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	runner = preload("res://player.tscn").instantiate()
	runner.name = "0" # Input that doesn't come over a network is of 0.
	runner.position = Vector2(-1500, 480)
	main.get_node("Players").add_child(runner)
	key = runner.sync._key
	net._clients.clear()


func _send(number: int, input: Variant, times := 1) -> void:
	net._hear_input(number, 0.0, [[times, {key: input}]])


func _input(move := 0.0) -> Dictionary:
	return {"move": move, "jump": false, "push": false, "home": false}


func test_input_is_used_once_and_in_order(t) -> void:
	await _runner(t)
	for number in range(1, 61):
		_send(number, _input(1.0), 8) # Each packet repeats the seven before it.
		net._use_input(0, net._clients[0], DELTA)
	var there: float = runner.position.x
	t.near(there, -1220.0, 10.0)
	net._use_input(0, net._clients[0], DELTA)
	t.eq(runner.position.x, there, "without new input it waits")


func test_who_sends_faster_is_not_faster(t) -> void:
	await _runner(t)
	var number := 0
	for tick in 60:
		for i in 5:
			number += 1
			_send(number, _input(1.0))
		net._use_input(0, net._clients[0], DELTA)
	t.ok(runner.position.x < -1500.0 + 301.0)


func test_a_clock_that_runs_a_little_fast_costs_no_delay(t) -> void:
	await _runner(t)
	var number := 0
	for tick in 6000:
		number += 1
		if tick % 1000 == 0: # Much faster than any real clock.
			number += 1
		_send(number, _input(), 2)
		net._use_input(0, net._clients[0], DELTA)
	t.ok(net._clients[0].waiting.size() < 2)


func test_who_is_gone_stands_still_and_comes_back_without_delay(t) -> void:
	await _runner(t)
	for number in range(1, 31):
		_send(number, _input(1.0))
		net._use_input(0, net._clients[0], DELTA)
	for tick in 40:
		net._use_input(0, net._clients[0], DELTA)
	t.eq(runner.velocity.x, 0.0)
	for number in range(31, 71): # All that was held up arrives at once.
		_send(number, _input(-1.0))
	net._use_input(0, net._clients[0], DELTA)
	t.eq(net._clients[0].used, 70)
	t.ok(net._clients[0].waiting.is_empty())


func test_nonsense_is_not_used(t) -> void:
	await _runner(t)
	var number := 0
	for wrong: Variant in [{}, 5, null, [1], {"move": NAN, "jump": false, "push": false, "home": false}, {"move": INF, "jump": false, "push": false, "home": false},
			{"move": "1", "jump": false, "push": false, "home": false}, {"move": 1.0, "jump": false, "push": false, "other": false}]:
		number += 1
		_send(number, wrong)
		net._use_input(0, net._clients[0], DELTA)
	t.eq(runner.position, Vector2(-1500, 480))
	net._hear_input(number + 1, NAN, [3, [1], ["1", {}], [99999999, {key: _input(1.0)}]])
	t.ok(net._clients[0].waiting.size() < 9)
	net._hear_input(9000000000, 0.0, [[1, {key: _input(1.0)}]]) # So far ahead that all that follows would be old.
	t.ok(net._clients[0].waiting.keys().max() < 100)
