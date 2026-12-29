extends Control
## Everything that is for sale, with its picture. goods.json tells the price, and the column and row of the picture in
## goods.png.

const CELL := 32


func _ready() -> void:
	var goods: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://goods.json"))
	for good: String in goods:
		var item := preload("res://item.tscn").instantiate()
		item.name = good
		var picture := AtlasTexture.new()
		picture.atlas = preload("res://goods.png")
		picture.region = Rect2(goods[good].cell[0] * CELL, goods[good].cell[1] * CELL, CELL, CELL)
		item.get_node("Picture").texture = picture
		item.get_node("Text").text = "%s\n%d" % [good.capitalize(), goods[good].price]
		$List.add_child(item)
