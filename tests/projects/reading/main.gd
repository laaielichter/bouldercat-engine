extends Control


func label(text: String, y: float, color: Color, size := 24) -> Label:
	var made := Label.new()
	made.text = text
	made.name = text
	made.position = Vector2(40, y)
	made.add_theme_color_override("font_color", color)
	made.add_theme_font_size_override("font_size", size)
	add_child(made)
	return made


func _ready() -> void:
	var back := ColorRect.new()
	back.color = Color.WHITE
	back.size = Vector2(500, 648)
	add_child(back)
	label("grey on white", 20, Color(0.8, 0.8, 0.8))
	label("white on white", 60, Color.WHITE)
	label("nearly white", 100, Color(0.97, 0.97, 0.97))
	label("black on white", 140, Color.BLACK)
	label("large enough", 180, Color(0.55, 0.55, 0.55), 40)
	label("small letters", 240, Color.BLACK, 6)
	label("small too", 256, Color.BLACK, 5)
	label("outlined", 270, Color.WHITE).add_theme_constant_override("outline_size", 8)
	label("shadowed", 310, Color.WHITE).add_theme_color_override("font_shadow_color", Color.BLACK)
	label("half there", 350, Color(0, 0, 0, 0.3))
	label("appearing", 390, Color.BLACK).modulate.a = 0.4
	label("middle grey", 430, Color(0.5, 0.5, 0.5))
	var picture := TextureRect.new()
	var noise := FastNoiseLite.new()
	noise.frequency = 0.05
	picture.texture = ImageTexture.create_from_image(noise.get_image(500, 600))
	picture.position = Vector2(520, 0)
	add_child(picture)
	for row: Array in [["grey on a picture", 20, Color(0.5, 0.5, 0.5)], ["yellow on a picture", 80, Color(1, 1, 0.4)], ["black on a picture", 140, Color.BLACK]]:
		label(row[0], row[1], row[2]).position.x = 540
	for i in 3:
		var button := Button.new()
		button.text = ["A button", "Off", "Bad button"][i]
		button.name = button.text
		button.position = Vector2(300, 100 + i * 60)
		button.disabled = i == 1
		if i == 2:
			button.add_theme_color_override("font_color", Color(0.3, 0.3, 0.3))
		add_child(button)
	var rich := RichTextLabel.new()
	rich.name = "Rich"
	rich.text = "rich text"
	rich.position = Vector2(300, 400)
	rich.size = Vector2(180, 40)
	add_child(rich)
