extends Node2D

const FILE := "user://best.save"

var score := 0
var best := 0


func _ready() -> void:
	if FileAccess.file_exists(FILE):
		var bytes := FileAccess.get_file_as_bytes(FILE)
		var text := bytes.get_string_from_ascii()
		if text.is_valid_int():
			best = maxi(0, text.to_int())
	_show()


func add_points(points: int) -> void:
	score += points
	_show()


func game_over() -> void:
	best = maxi(best, score)
	score = 0
	var file := FileAccess.open(FILE, FileAccess.WRITE)
	if file:
		file.store_string(str(best))
	_show()


func _show() -> void:
	$Score.text = "Score: %d" % score
	$Best.text = "Best: %d" % best
