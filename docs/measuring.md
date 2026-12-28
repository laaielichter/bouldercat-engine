# Measuring speed

```sh
./bouldercat bench my_game --seconds 10
./bouldercat bench my_game --seconds 10 --baseline before.json --tolerance 5
./bouldercat bench my_game --rounds 3 --compare shadow_ground
./bouldercat bench my_game --adapt
```

The first measures. The second compares with an earlier `bench.json` and turns whatever got worse by more than 5% into a
problem, so it can guard a pull request. The third measures one switch of Bouldercat Engine on and off in turns. The fourth lets the
game adapt to this computer, see `docs/every-computer.md`; the others measure it as it was made.

## What comes back

`fps`, `fps_1_percent_low`, median, 95th and 99th percentile and longest frame in milliseconds, how many frames took longer
than 20, 33 and 50 ms, the median time the processor and the graphics card worked on a frame, which of the two is the slow
one (`limited_by`), and the peaks of draw calls, triangles, video memory, memory and nodes.

## Rules for an honest number

- Vertical sync and the frame limit are off while measuring, also the limit that comes with DLSS. Close other programs.
- With Frame Generation, `fps` counts the real frames, not the extra ones.
- The first run after a new engine, driver or shader builds shaders. Measure again and use the second.
- Measure the same thing: add `agent_bench(progress)` to a node in the group `agent` and move the camera along a fixed
  route.
- Before and after in turns, at least two of each. When the ranges overlap (`"clear": false`) there is no difference to
  report.
- Without a graphics card `bench` measures the processor imitating one. Draw calls and triangles are still right, the
  milliseconds say nothing about a real card. `--headless` measures scripts and physics only, and saves in
  `bench_headless.json`.
- Look at the slow frames, not only at the average.

## Measuring Bouldercat Engine itself

`tests/measure/measure.py` compares the engine with its switches off and on, and with DLSS in each mode, in turns. It takes
about half an hour, and its windows have to stay in front.

```sh
python tests/measure/measure.py . path/to/engine ../results
```

## Where the time goes on the graphics card

Start the engine with `--gpu-profile`: once per second a line for each pass. Bouldercat Engine also counts each split of
the sun shadow, small viewports, and the work between frames. With the switch `gpu_detail` each shader gets its own time.
