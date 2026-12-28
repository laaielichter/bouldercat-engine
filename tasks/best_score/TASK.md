# Remember the best score

Finish `main.gd`, the script of `main.tscn`.

- `add_points(points: int)` adds to `score`. The label `Score` shows `Score: 0` at the start and always the current score.
- `game_over()` makes `score` the new `best` if it is higher, saves `best`, and sets `score` back to 0.
- `best` is there again when the scene is opened anew, also after quitting the game. The file is `user://best.save`.
- The label `Best` always shows `Best: 0`, with the current number.
- Without a file, or with a file that is empty or holds nonsense, `best` is 0 and there is no error.
