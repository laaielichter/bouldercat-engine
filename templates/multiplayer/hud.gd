class_name Hud
extends Control
## Everything on the screen over the game: the menu, the score, what happens, and the buttons for fingers.

const REACH := 70.0 # So far the finger on the left moves from where it was put down to run at full speed.

var touch := false

var _stick := -1 # The finger that runs, and where it was put down.
var _stick_from := Vector2.ZERO
var _stick_now := Vector2.ZERO
var _news: Array[Array] = [] # [text, seconds left]
var _said := 0.0
var _count := 99
var _was_wet := false

@onready var game: Game = owner
@onready var menu: Control = $"../Menu"
@onready var play_button: Button = $"../Menu/Box/Play"
@onready var host_button: Button = $"../Menu/Box/Host"
@onready var address: LineEdit = $"../Menu/Box/Join/Address"
@onready var join_button: Button = $"../Menu/Box/Join/Button"
@onready var keys: Label = $"../Menu/Box/Keys"
@onready var hint: Label = $"../Menu/Box/Hint"
@onready var message: Label = $"../Message"
@onready var dry: Label = $"../Dry"
@onready var news: Label = $"../News"
@onready var buttons: Control = $"../Buttons"


func _ready() -> void:
	touch = DisplayServer.is_touchscreen_available()
	get_window().size_changed.connect(_fit)
	_fit()
	play_button.pressed.connect(_on_play)
	host_button.pressed.connect(_on_host)
	join_button.pressed.connect(_on_join)
	address.text_submitted.connect(func(_text: String) -> void: _on_join())
	multiplayer.connected_to_server.connect(close_menu)
	open_menu()


# On a phone that is held upright, buttons and texts stay large.
func _fit() -> void:
	var upright := get_window().size.y > get_window().size.x
	var wanted := Vector2i(680, 1200) if upright else Vector2i(1280, 720)
	if get_window().content_scale_size != wanted:
		get_window().content_scale_size = wanted


## Of the camera to the island. Further away on a screen that is narrow.
func distance() -> float:
	return 27.0 if size.y > size.x else 18.5


#region menu

func is_menu() -> bool:
	return menu.visible


func is_online() -> bool:
	return not multiplayer.multiplayer_peer is OfflineMultiplayerPeer


func open_menu() -> void:
	menu.show()
	var online := is_online()
	play_button.text = "Go on" if online or game.my_cat() else "Play"
	host_button.visible = not online and not OS.has_feature("web")
	join_button.text = "Leave" if online else "Join"
	address.visible = not online
	keys.visible = not touch
	if OS.has_feature("web") and JavaScriptBridge.eval("location.protocol") == "https:":
		join_button.get_parent().hide() # Such a page only reaches a server with a certificate: wss://.
	hint.text = "Eight cats, and the island sinks. Stay dry."
	if online and multiplayer.is_server():
		hint.text = "Others join at %s" % (" or ".join(BcNet.addresses()) if BcNet.addresses() else "the address of this computer")
	play_button.grab_focus()


func close_menu() -> void:
	menu.hide()
	get_viewport().gui_release_focus()


func _on_play() -> void:
	game.sounds.play("click")
	close_menu()
	if not game.my_cat():
		game.play()


func _on_host() -> void:
	if is_online(): # Pressed twice in one moment, such as with a mouse and a key.
		return
	game.sounds.play("click")
	if game.host():
		game.play()
		open_menu()
	else:
		hint.text = "Port %d is taken. Does the game run twice?" % Game.PORT


func _on_join() -> void:
	game.sounds.play("click")
	if join_button.text == "Leave":
		game.leave()
		open_menu()
	elif BcNet.it.join(address.text.strip_edges() if address.text.strip_edges() else "127.0.0.1") == OK:
		hint.text = "Looking for the game ..."
	else:
		hint.text = "That is not an address."

#endregion
#region input

## Where the player wants to go, from keys, a gamepad or a finger. For cat.gd.
func way() -> Vector2:
	if is_menu():
		return Vector2.ZERO
	if _stick >= 0:
		return ((_stick_now - _stick_from) / REACH).limit_length(1.0)
	return Input.get_vector("move_left", "move_right", "move_forward", "move_back")


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("menu") and not event.is_echo():
		if is_menu():
			_on_play()
		else:
			open_menu()
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenTouch:
		touch = true
		if not event.pressed:
			if event.index == _stick:
				_stick = -1
		elif event.position.x < size.x * 0.5 and _stick < 0 and not is_menu():
			_stick = event.index
			_stick_from = event.position
			_stick_now = event.position
	elif event is InputEventScreenDrag and event.index == _stick:
		_stick_now = event.position

#endregion
#region drawing

## Large, in the middle.
func say(text: String, seconds: float) -> void:
	message.text = text
	_said = seconds


## Small, below each other: who fell in.
func tell(text: String) -> void:
	_news.append([text, 4.0])
	if _news.size() > 5:
		_news.pop_front()


func _process(delta: float) -> void:
	var mine := game.my_cat()
	buttons.visible = touch and not is_menu()
	_say_how_it_goes(mine)
	_said -= delta
	message.visible = _said > 0.0 and not is_menu()
	for item in _news:
		item[1] -= delta
	_news = _news.filter(func(item: Array) -> bool: return item[1] > 0.0)
	news.text = "\n".join(_news.map(func(item: Array) -> String: return item[0]))
	var left := game.cats.filter(func(cat: Cat) -> bool: return not cat.wet).size()
	dry.text = "%d dry" % left
	queue_redraw()


func _say_how_it_goes(mine: Cat) -> void:
	if game.winner >= 0:
		if _count != -1:
			_count = -1
			var won: bool = mine != null and mine.number == game.winner
			say("You are the last dry cat!" if won else "%s is the last dry cat" % game.name_of(game.winner), 4.0)
			game.sounds.play("won" if won or not mine else "lost")
		return
	var seconds := ceili((game.starts_at - BcNet.it.tick) / 60.0)
	if seconds != _count and not is_menu():
		if seconds > 0:
			say(str(seconds), 1.0)
			game.sounds.play("count")
		elif _count == 1:
			say("Stay dry!", 1.0)
			game.sounds.play("go")
	_count = maxi(seconds, 0)
	if mine and mine.wet and not _was_wet:
		say("Splash! You are in again next round", 3.0)
	_was_wet = mine != null and mine.wet


func _draw() -> void:
	# How often each cat won, in the order of the score.
	var order := range(game.cats.size())
	order.sort_custom(func(a: int, b: int) -> bool: return game.wins[a] > game.wins[b] or (game.wins[a] == game.wins[b] and a < b))
	var font := get_theme_default_font()
	var y := 34.0
	for number: int in order:
		var cat: Cat = game.cats[number]
		var part := 0.45 if cat.wet else 1.0
		draw_circle(Vector2(36, y), 11.0, Color(CatLooks.CATS[number][1], part))
		draw_arc(Vector2(36, y), 11.0, 0, TAU, 24, Color(CatLooks.CATS[number][2], part), 3.0, true)
		var text := game.name_of(number) + ("" if cat.sync.player else "  bot")
		draw_string_outline(font, Vector2(58, y + 7), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, 7, Color(0, 0, 0, 0.5 * part))
		draw_string(font, Vector2(58, y + 7), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(1, 0.92, 0.45, part) if cat.sync.is_mine() else Color(1, 1, 1, part))
		for i in game.wins[number]:
			draw_circle(Vector2(190 + i * 16, y), 5.0, Color(1, 0.85, 0.25))
		y += 30.0
	if touch and not is_menu():
		var from := _stick_from if _stick >= 0 else Vector2(130.0, size.y - 190.0)
		draw_arc(from, REACH, 0, TAU, 48, Color(1, 1, 1, 0.3), 3.0, true)
		draw_circle(from + ((_stick_now - _stick_from).limit_length(REACH) if _stick >= 0 else Vector2.ZERO), 30.0, Color(1, 1, 1, 0.35))
	var mine := game.my_cat()
	if mine and not mine.wet and mine.rest > 0.0 and not is_menu(): # Until the next pounce.
		var at := Vector2(size.x / 2.0, size.y - 46.0)
		draw_rect(Rect2(at - Vector2(62, 7), Vector2(124, 14)), Color(0, 0, 0, 0.4))
		draw_rect(Rect2(at - Vector2(60, 5), Vector2(120 * (1.0 - mine.rest / Cat.REST), 10)), Color(1, 0.85, 0.25))

#endregion
