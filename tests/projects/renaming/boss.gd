extends Foe

func hurt(n: int) -> void:
	super.hurt(n)
	super(n)
	var f := func hurt() -> void: pass
	f.call()
