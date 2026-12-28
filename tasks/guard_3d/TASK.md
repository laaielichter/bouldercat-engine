# A guard that walks its round and chases

Write `guard.gd`, the script of the node `Guard` in `main.tscn`, a 3D scene seen from above: x and z are the floor.

- The guard walks back and forth between `PointA` and `PointB` at 3 metres per second, first to `PointB`. It comes within 0.5
  metre of each.
- When `Player` is closer than 5 metres, the guard chases it at 4 metres per second and stops within 1.5 metres of it.
- When the player is further than 8 metres away, the guard goes back to its round.
- It stays on the floor.

Keep the scene as it is.
