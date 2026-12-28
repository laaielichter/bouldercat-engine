extends RefCounted


func test_menu(t) -> void:
	await t.scene("res://main.tscn")
	await t.layout()
