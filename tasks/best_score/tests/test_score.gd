extends RefCounted

const FILE := "user://best.save"


func _open(t) -> Node:
	return await t.scene("res://main.tscn")


func _clean() -> void:
	if FileAccess.file_exists(FILE):
		DirAccess.remove_absolute(FILE)


func test_points(t) -> void:
	_clean()
	var main := await _open(t)
	t.eq(main.get_node("Score").text, "Score: 0")
	main.add_points(3)
	main.add_points(4)
	await t.frames(2)
	t.eq(main.score, 7)
	t.eq(main.get_node("Score").text, "Score: 7")


func test_game_over(t) -> void:
	_clean()
	var main := await _open(t)
	t.eq(main.get_node("Best").text, "Best: 0")
	main.add_points(12)
	main.game_over()
	await t.frames(2)
	t.eq([main.score, main.best], [0, 12])
	t.eq(main.get_node("Best").text, "Best: 12")
	main.add_points(5)
	main.game_over()
	t.eq(main.best, 12, "a lower score doesn't count")


func test_kept(t) -> void:
	_clean()
	var main := await _open(t)
	main.add_points(31)
	main.game_over()
	main.free()
	t.ok(FileAccess.file_exists(FILE), "there is a file %s" % FILE)
	main = await _open(t)
	t.eq(main.best, 31, "after opening the scene again")
	t.eq(main.get_node("Best").text, "Best: 31")


func test_broken_files(t) -> void:
	for content: PackedByteArray in [PackedByteArray(), "nonsense {".to_ascii_buffer(), PackedByteArray([255, 0, 17, 200, 3])]:
		var file := FileAccess.open(FILE, FileAccess.WRITE)
		file.store_buffer(content)
		file.close()
		var main := await _open(t)
		t.eq(main.best, 0, "with %d wrong bytes" % content.size())
		main.add_points(2)
		main.game_over()
		t.eq(main.best, 2, "it still works afterwards")
		main.free()
