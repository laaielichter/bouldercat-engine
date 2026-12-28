# An inventory with stacks

Write `inventory.gd`. It has a fixed number of slots, and each slot holds a stack of one kind of item.

- `Inventory.new(slots: int, stack: int)`: how many slots there are, and how many items fit in one slot.
- `add(item: String, count: int) -> int` first fills stacks of the same item, then empty slots, from the first slot on. It
  returns how many did not fit.
- `remove(item: String, count: int) -> bool` takes items away, from the last slot that has them first. If there are fewer than
  `count`, nothing changes and it returns `false`. A slot without items is empty again.
- `count(item: String) -> int`: how many there are in all slots.
- `slot(index: int) -> Dictionary`: `{"item": "wood", "count": 3}`, or `{}` for an empty slot.
- The signal `changed` is given once for each `add` or `remove` that changed something, and not otherwise.
- A `count` of 0 or less changes nothing: `add` returns 0 and `remove` returns `false`.
