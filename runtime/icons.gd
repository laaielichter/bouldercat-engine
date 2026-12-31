extends SceneTree
## Makes the two layers of an icon for Android out of the icon of a game: what is in front and a plain background. A phone
## cuts a circle or another shape out of the middle two thirds of them, so the picture has to be smaller than the whole.

const SIZE := 432


func _init() -> void:
	var words := OS.get_cmdline_user_args()
	var icon := Image.load_from_file(words[0])
	if icon == null or icon.is_empty():
		quit(1)
		return
	icon.convert(Image.FORMAT_RGBA8)
	var last := icon.get_size() - Vector2i.ONE
	var is_full := true
	for side: Vector2i in [Vector2i(last.x >> 1, 0), Vector2i(last.x >> 1, last.y), Vector2i(0, last.y >> 1), Vector2i(last.x, last.y >> 1)]:
		is_full = is_full and icon.get_pixelv(side).a > 0.9
	var color := _average(icon, is_full)
	if not is_full:
		color = Color.WHITE if color.get_luminance() < 0.6 else Color("202028")
	# A square or round icon fills the whole shape, and a square one loses its corners. Any other stays whole.
	var room := SIZE * 2.0 / 3.0 * (1.0 if is_full else 0.8)
	var size := Vector2i((Vector2(icon.get_size()) * room / maxi(icon.get_width(), icon.get_height())).round())
	icon.resize(size.x, size.y, Image.INTERPOLATE_LANCZOS if size.x < icon.get_width() else Image.INTERPOLATE_CUBIC)
	var front := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	front.blit_rect(icon, Rect2i(Vector2i.ZERO, size), (Vector2i(SIZE, SIZE) - size) / 2)
	var back := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	back.fill(color)
	quit(1 if front.save_png(words[1]) != OK or back.save_png(words[2]) != OK else 0)


## The color of the points that aren't transparent: all of them, or only those at the edge.
func _average(icon: Image, only_edge: bool) -> Color:
	var sum := Color(0, 0, 0, 0)
	for y in icon.get_height():
		var is_edge := y == 0 or y == icon.get_height() - 1
		for x in range(0, icon.get_width(), 1 if is_edge or not only_edge else maxi(icon.get_width() - 1, 1)):
			var c := icon.get_pixel(x, y)
			sum += Color(c.r * c.a, c.g * c.a, c.b * c.a, c.a)
	return Color(sum.r / sum.a, sum.g / sum.a, sum.b / sum.a) if sum.a > 0.0 else Color.WHITE
