extends BcState

var ask := false
var frames := 0
var log: Array
var _ran := 0


func wanted() -> bool:
	return ask


func enter() -> void:
	_ran = 0
	log.append("+" + name)


func run(_delta: float) -> int:
	_ran += 1
	return DONE if frames > 0 and _ran >= frames else RUNNING


func leave() -> void:
	log.append("-" + name)
