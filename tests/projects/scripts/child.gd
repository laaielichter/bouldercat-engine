class_name Child
extends Base
var seen := 0
func who() -> String: return "child+" + super.who()
func _notification(what: int) -> void:
	if what == 4242: seen += 1
