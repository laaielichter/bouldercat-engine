# A player that runs and jumps

Write `player.gd`, the script of the node `Player` in `main.tscn`. The floor is there already and ends at x = 400.

- `move_left` and `move_right` walk at 200 pixels per second.
- Gravity pulls the player down. Without input it stands still on the floor.
- `jump` makes it jump 80 to 120 pixels high, only from the floor: not again in the air.
- Coyote time: for 0.1 second after walking off the edge, `jump` still works. After 0.2 second it doesn't.

Use the input actions of the project. Keep the scene as it is.
