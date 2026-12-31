# Measuring speed

```sh
./bouldercat bench my_game --seconds 10
./bouldercat bench my_game --seconds 10 --baseline before.json --tolerance 5
./bouldercat bench my_game --rounds 3 --compare shadow_ground
./bouldercat bench my_game --adapt
./bouldercat bench my_game --most frame_ms_p99=16.7,draw_calls=2000
./bouldercat bench my_game --counts --seconds 5
./bouldercat bench my_game --profile
```

The first measures. The second compares with an earlier `bench.json` and turns whatever got worse by more than 5% into a
problem, so it can guard a pull request. The third measures one switch of Bouldercat Engine on and off in turns. The fourth lets the
game adapt to this computer, see `docs/every-computer.md`; the others measure it as it was made. The fifth gives the error
`over_limit` for each number that is higher than allowed. The sixth is for pull requests, and the seventh says what to make faster; see below.

## What comes back

`fps`, `fps_1_percent_low`, median, 95th and 99th percentile and longest frame in milliseconds, how many frames took longer
than 20, 33 and 50 ms, the median time the processor and the graphics card worked on a frame, which of the two is the slow
one (`limited_by`), and the peaks of draw calls, triangles, video memory, memory and nodes. `cpu_parts_ms` is the average work
of the processor on one frame: physics with the scripts in it, everything else the game does, and preparing the picture.

## What takes the time

`--profile` plays the game a second time, and looks inside:

```json
{"profile": {"scripts_ms": 4.1, "frame_ms_median": 9.8, "frame_ms_average": 10.4,
 "functions": [{"function": "_look_around", "file": "res://enemy.gd", "line": 31, "ms": 3.6, "ms_with_calls": 3.7, "calls": 40.0}],
 "passes": [{"pass": "Render Shadows", "gpu_ms": 2.9}, {"pass": "Render Opaque Pass", "gpu_ms": 1.7}]}}
```

- Everything is for one frame, on average, with the slowest first. So it is a part of `frame_ms_average`, not of
  `frame_ms_median`: a few long frames raise the average alone. `calls` says how often a function ran in it. `line` is where
  the function begins.
- `ms` is the function alone, with what it asks of the engine, such as `move_and_slide()`. `ms_with_calls` has the other
  functions of scripts that it calls in it too.
- Every call is counted and timed; nothing is a guess from samples. That takes time itself, most of all with thousands of
  calls in a frame. So the numbers outside `profile` come from the run without it, and `frame_ms_median` in it shows the difference.
- `passes` are the steps of the graphics card. Without a graphics card they say how long the processor took to imitate one.
- With `--headless` there are only the functions.

## Moments that stutter

A high average with a few long frames feels worse than a lower one without them. `stutters` lists the longest frames, with when
they were and what came in them:

```json
{"stutters": [{"second": 4.21, "ms": 96.4, "new_shaders": 3, "new_nodes": 41, "new_resources": 12}]}
```

- `new_shaders`: the engine built shaders for something that wasn't seen before. Any of them after `--warmup` gives the warning
  `shaders_in_game`, also when this computer was fast enough: on the first evening of a player it isn't. Have what appears later
  in the scene from the start, very small, or show it behind a loading screen. The Compatibility renderer doesn't count them.
- `new_nodes`: many at once. Make them earlier, or some in each frame.
- `new_resources`: something was loaded from disk. Use `preload`, or `ResourceLoader.load_threaded_request()`.
- None of these: look for heavy work in a script in that second.

## Rules for an honest number

- Vertical sync and the frame limit are off while measuring, also the limit that comes with DLSS. Close other programs.
- With Frame Generation, `fps` counts the real frames, not the extra ones.
- The first run after a new engine, driver or shader builds shaders. Measure again and use the second.
- Measure the same thing: add `agent_bench(progress)` to a node in the group `agent` and move the camera along a fixed
  route.
- Before and after in turns, at least two of each. When the ranges overlap (`"clear": false`) there is no difference to
  report.
- Without a graphics card (`"graphics_card": false`) `bench` measures the processor imitating one, and `--baseline` doesn't
  judge the times. Draw calls and triangles are still right, the
  milliseconds say nothing about a real card. `--headless` measures scripts and physics only, and saves in
  `bench_headless.json`.
- Look at the slow frames, not only at the average.

## In pull requests

Computers of a CI service differ, and have no graphics card. So don't compare times there, but counts: `--counts` looks at the
same moments each time. In 15 runs of three templates the draw calls and triangles never changed, and memory by less than 0.1
percent. The Compatibility renderer takes 2 MB of video memory more each time the card is behind, so there `heavier` needs at
least 8 MB more.

This workflow for GitHub measures the old and the new version on one machine. It needs version 0.1.1 or newer:

```yaml
on: pull_request
permissions:
  contents: read
jobs:
  speed:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0
      - run: sudo apt-get update && sudo apt-get install -y xvfb mesa-vulkan-drivers
      - run: npx --yes bouldercat setup
      - run: git worktree add ../before "origin/$GITHUB_BASE_REF"
      - run: npx --yes bouldercat bench ../before --counts --size 640x360 --output "$RUNNER_TEMP/before.json"
      - run: npx --yes bouldercat bench . --counts --size 640x360 --baseline "$RUNNER_TEMP/before.json"
```

More than 10 percent extra gives the error `heavier` and stops the pull request; `--tolerance` changes that. Without a baseline,
`--most draw_calls=2000,nodes=5000` guards a fixed limit.

## Measuring Bouldercat Engine itself

`tests/measure/measure.py` measures DLSS in each mode, the switches of the engine off and on, what each effect costs, and how many
triangles the card can take, in turns. It takes about 25 minutes, and its windows have to stay in front.
If Windows keeps the window for the extra frames behind the others, the log asks for a click on it.

```sh
python tests/measure/measure.py . path/to/engine ../results
```

## Where the time goes on the graphics card

Start the engine with `--gpu-profile`: once per second a line for each pass. Bouldercat Engine also counts each split of
the sun shadow, small viewports, and the work between frames. With the switch `gpu_detail` each shader gets its own time.
