extends Node

var foe: Foe
var coin: Coin
var any
var n: Node

func a() -> void:
	foe.hurt(1); coin.hurt()
	coin.hurt()
	any.hurt(1)
	n.hurt(3)
	var u = {}
	u.hurt = 3
	($X as Foe).hurt(3)
	foe.gone.connect(func(_l: int) -> void: foe.hurt(3))
	(foe
		.hurt(2))
	foe \
		.hurt(2)
	if any is Foe:
		any.hurt(3)
	any.call("hurt", 2)
	for e: Foe in get_tree().get_nodes_in_group("foes"):
		e.hurt(1)
		e.life = Foe.LIMIT
	print(Foe.Kind.SMALL, u.get("hurt"))
	@warning_ignore("unsafe_method_access")
	(get_child(0) as Foe).hurt(1)
	var k: Foe.Kind = Foe.Kind.BIG
	const MOST_LIVES = Foe.LIMIT
	var lives := foe.life
	print(k, MOST_LIVES, lives)
