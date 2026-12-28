# Conveyor belts that all move at once

Write `belts.gd`: the rules of a factory on a grid, without a picture. A cell holds at most one part, and a part holds at most
one item. Up is `Vector2i(0, -1)`.

- `place(cell: Vector2i, kind: String, direction: Vector2i) -> bool` puts down a `"belt"`, a `"splitter"` or a `"sink"`. It
  returns `false` and changes nothing if the cell is taken, the kind is unknown, or the direction isn't one of the four.
- `remove(cell: Vector2i) -> bool` takes a part away, with its item. `false` if there is none.
- `put(cell: Vector2i, item: String) -> bool` lays an item on a belt or splitter. `false` if that isn't there or is full.
- `item_at(cell: Vector2i) -> String`: the item there, or `""`.
- `tick()`: everything moves one step, all at the same moment. No item moves more than one cell.
- The signal `delivered(item: String, cell: Vector2i)` is given for each item that reaches a sink, with the cell of the sink.

What happens in a tick depends only on what was there before it, never on the order in which the parts were placed:

- A **belt** wants to hand its item to the cell it points to. It takes items from behind and from both sides, but never from the
  cell it points to.
- A **sink** takes items from every side, any number per tick, and is never full. Its direction means nothing.
- A **splitter** takes items only from behind. Its outputs are, in this order: ahead, left, right, seen in its direction. It
  begins to look at the output after the one it used last (the first time: ahead), and wants the first one that takes items from
  it and is a sink or was empty at the start of the tick. If there is none, it wants nothing.
- If several items want the same belt or splitter, the one from behind goes first, then the one from the left, then the one from
  the right, seen in the direction of the part that they want. The others wait. That is so even when the first one can't move.
- An item moves to a belt or splitter that was empty, or whose own item moves away in the same tick. So a full row moves as
  one, and so does a closed loop of belts that is completely full.
- A splitter whose item has to wait has not used its output.

A row can be 20,000 belts long, and has to work too.
