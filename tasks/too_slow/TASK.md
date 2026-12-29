# Make a slow game fast

*Siege* works, but it is so slow that a real battle can't be played. Make it fast, and keep it the same game.

`Main` has the functions `begin`, `step`, `come`, `build_wall`, `break_wall`, `build_tower` and `agent_state`. Called in the same
order with the same values, they give exactly the same as now, in every step: the same monsters in the same places with the
same health, the same targets, the same gold and lives. So who goes first stays the same too, and so does everything that
chance decides. The picture stays the same as well.

It is fast enough when, on the same computer:

- a step with 4000 monsters and 300 towers on a field of 120 by 80 cells takes no longer than a step takes now with 20
  monsters and 4 towers on the field of `main.tscn`;
- a call of `build_wall` in that large battle takes no longer than one takes now in the small one;
- a frame in which no step is taken takes no longer in the large battle than it takes now in the small one.

Everything else is yours to change: the scenes, the scripts, and whether something is a node. Only the functions above and the
variable `crowd` are used, between two frames. `Main` goes on taking its steps in its own `_physics_process`, so that
`set_physics_process(false)` stops them. `agent_state()` doesn't have to be fast. Write no extension in another language.
