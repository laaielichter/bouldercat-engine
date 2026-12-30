"""What to do about a message of the engine, in plain words."""

from __future__ import annotations

import re

from .api import OLD

_NULL = "The object is null. Is the node path right, and is the node there already? Use @onready or get_node_or_null()."
_READ_ONLY = "A const can't be changed, and neither can what is in it. Work on a copy: duplicate()."
_DURING_PHYSICS = "This runs during a collision, and physics can't change then. Use set_deferred(\"disabled\", true) for a property and call_deferred() for a function."
_BUSY = "The parent is still being made or removed. Use add_child.call_deferred(node) or remove_child.call_deferred(node)."
_TYPE = "Write the type yourself, such as var speed: float = ..., because this value can be anything."
_FILE = "The path begins with res://, and small and capital letters count."
_SIGNAL = "Declare it with 'signal name' in the script of that object, or look up the right name with ./bouldercat api <class>."

# Part of the message, and what to do. The first that fits counts. tests/test_tools.py has a script for each.
HINTS = [
    ("on a base object of type 'Nil'", _NULL),
    ("in base 'Nil'", _NULL),
    ("on a null value", _NULL),
    ("Unable to iterate on object of type 'Nil'", _NULL),
    ("on a null instance", "This Callable is empty, or its object is gone. Ask is_valid() first."),
    ("not declared in the current scope", "A typing error, a missing 'var', or a class or function of an older engine version."),
    ("Node not found", "The path is relative to the node that asks. Compare it with the tree in the .tscn."),
    ("Could not find type", "Is class_name set in that script? Run check again after adding it: the class list is made during the import."),
    ("previously freed instance", "The object was removed with free() or queue_free(), and something still has it. Ask is_instance_valid(it) first."),
    ("Lambda capture", "The function was made when this object was still there. Ask is_instance_valid(it) in the function."),
    ("Nonexistent function", "'base' says what the object really is. ./bouldercat api <class> lists its functions."),
    ("on a base object of type 'Dictionary'", "The key isn't there. Use get(\"key\", default), or ask has(\"key\") first."),
    ("Invalid access to property or key", "'base' says what the object really is, and that has no such property. ./bouldercat api <class> lists them."),
    ("Invalid assignment of property or key", "'base' says what the object really is, and that has no such property. In a script of your own, declare it with var."),
    ("Out of bounds get index", "An index goes from 0 to size() - 1. Compare with size(), or ask is_empty() first."),
    ("\"!is_inside_tree()\" is true", "The node isn't in the scene yet, or not any more. Do this after add_child(), or set position instead of global_position before that."),
    ("Parameter \"data.tree\" is null", "The node isn't in the scene yet, or not any more. After an await or queue_free() ask is_inside_tree() first."),
    ("is in read-only state", _READ_ONLY),
    ("on read-only value", _READ_ONLY),
    ("Stack overflow", "A function calls itself without end, maybe through another one or through a setter. Give it a moment to stop."),
    ("in the same position, look_at() failed", "Leave look_at() out when the target is at the same place: is_equal_approx() tells."),
    ("Division by zero", "Look at the divisor first. With decimals (1.0) the answer is inf instead of an error."),
    ("Trying to assign an array of type", "An array with a type only takes an array of that same type. mine.assign(other) copies and converts."),
    ("Trying to assign value of type", "The value is something else than the variable says. Compare the type in the scene, or convert it: int(text), str(number)."),
    ("Invalid operands", "These two don't go together. Convert one: str(number), int(text), or Vector2(a, b)."),
    ("Animation not found", "get_animation_list() gives the names. One from a library is called \"library/animation\"."),
    ("is already connected to given callable", "connect() ran twice: in a function that runs again, or in the scene and in the script. Connect once in _ready(), or ask is_connected() first."),
    ("Attempt to disconnect a nonexistent connection", "Ask is_connected() first. A lambda has to be kept in a variable to disconnect it."),
    ("Parent node is busy", _BUSY),
    ("already has a parent", "A node has one place in the tree. Move it with reparent(), or make another with instantiate() or duplicate()."),
    ("while flushing queries", _DURING_PHYSICS),
    ("during in/out signal", _DURING_PHYSICS),
    ("during a physics callback", _DURING_PHYSICS),
    ("Object is locked and can't be freed", "It is still running a function or sending a signal. Use queue_free() instead of free()."),
    ("must be called with \"await\"", "There is an await in that function, so the answer comes later: var answer := await function()."),
    ("Attempt to connect nonexistent signal", _SIGNAL),
    ("Can't emit non-existing signal", _SIGNAL),
    ("started with no Tweeners", "A tween starts by itself. Call create_tween() only where tween_property() or another step follows at once."),
    ("The tweened property", "Take the name of the property as it is in the class. One part of it is written as \"position:x\"."),
    ("Type mismatch between initial and final value", "The last value has to be of the same kind as the property, such as a Vector2 for position."),
    ("The InputMap action", "./bouldercat input <project> lists the actions, and makes one: input <project> jump --keys Space."),
    ("String formatting error", "Give as many values as there are places, in one list: \"%d of %d\" % [a, b]. A percent sign is %%."),
    ("Unable to start the timer", "add_child(timer) comes before start(). For waiting once: await get_tree().create_timer(1.0).timeout."),
    ("Resource file not found", _FILE),
    ("Cannot open file 'res://", _FILE),
    ("Unable to get the RPC configuration", "Write @rpc above the function. The node needs the same path on every computer."),
    ("Couldn't create an ENet host", "Something else has this port, perhaps another run of this game. play gives each run --port=<number>: read it with OS.get_cmdline_user_args(), or use BcNet, which does that."),
    ("Condition \"det == 0\" is true", "Something has a scale of 0, and that can't be undone. Use a very small number, or hide it."),
    ("Too many arguments for \"move_and_slide()\"", "It takes nothing now. Set velocity first, and up_direction if up is another way."),
    ("function signature doesn't match the parent", "The class has a function with this name, and its arguments are fixed. ./bouldercat api <name> gives them. Or choose another name."),
    ("overrides a method from native class", "The class has a function with this name already. Choose another name."),
    ("Cannot infer the type of", _TYPE),
    ("being inferred from a Variant value", _TYPE),
]
_NAMED = re.compile(r"(?:Identifier|[Ff]unction|member|property or key|type|class|named) [\"'](\w+)(?:\(\))?[\"']")


def hint(message: str) -> str:
    named = _NAMED.search(message)
    if named and named[1] in OLD:
        return f"{named[1]} is a name of Godot 3. Now it is {OLD[named[1]]}."
    return next((h for part, h in HINTS if part in message), "")
