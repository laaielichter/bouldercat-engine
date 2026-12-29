extends Node
var list: Array = [1, 2]
var numbers: Array[int] = [3, 4]
var book: Dictionary = {"a": 1}
func give() -> Array: return list
func give_typed() -> Array[int]: return numbers
func give_book() -> Dictionary: return book
func give_packed() -> PackedInt32Array: return PackedInt32Array([5, 6])
