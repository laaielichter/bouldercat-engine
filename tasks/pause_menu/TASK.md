# A pause menu

In this game a ball moves to the right. Add a pause menu to `main.tscn`.

- The input action `pause` stops the game: the ball stands still. The same action again lets it go on.
- While the game is paused a node named `PauseMenu` is visible. Otherwise it is hidden, also at the start.
- `PauseMenu` holds, at any depth, a `Button` named `Resume` with the text `Resume`. Pressing it lets the game go on.
- The whole button lies inside the screen of 640 x 360, and is at least 80 x 24 large.

Don't change `ball.gd`.
