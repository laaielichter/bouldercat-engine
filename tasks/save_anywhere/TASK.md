# Save at any moment, and go on exactly the same

`main.tscn` is a small shooting game that works. Give the script of `Main` two functions:

- `save_game() -> String` returns the whole state of the game as JSON text. Saving changes nothing.
- `load_game(text: String) -> void` puts the game in that state, whatever it was doing.

After loading, the game goes on exactly as it did after saving: with the same input, `agent_state()` gives the same in every
frame. Positions may differ by 0.01 pixel, and everything else is equal. That holds

- for every moment: during a wave, just after a hit, with bullets in the air, in the middle of a swing;
- in the running game, when you go back to an earlier moment, more than once too;
- in a `main.tscn` that was just opened, also after the program was closed in between;
- for a game that was itself loaded, and is saved again.

The game itself must not change: without saving, it plays frame for frame as it did before your work. You may change all
scripts and scenes, but keep the nodes `Main`, `Player`, `Enemies` and `Bullets`, and what `agent_state()` returns.

Both functions are called between two frames, never within `_process` or `_physics_process`. The game runs at 60 physics frames
per second. All that chance decides comes from `random` in `main.gd`.
