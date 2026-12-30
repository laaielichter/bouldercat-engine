# Problem codes

Every problem has a `code`, and most have a `hint` that says what to do. Look a code up with `./bouldercat docs <code>`. An
error makes `ok` false; a warning doesn't.

- `scene_...`, `script_node_missing` and the like come from `check`: `docs/writing-games.md`.
- Codes of `test` and `fuzz` about the rules and the world of a game: `docs/testing.md`.
- Codes with `result.json` or a task: `docs/tasks.md`.

The message of the engine itself is in `message`. For some fifty common ones, such as a call on null, a change of physics
during a collision or a name of Godot 3, the hint explains it in plain words.

## In the game

| Code | What it means, and what to do |
|---|---|
| `script_error` | a mistake in a script. The rest of that function is skipped |
| `engine_error`, `engine_warning` | the engine refused something. The place is the line of the script that asked for it, if there is one |
| `push_error`, `push_warning` | the game said so itself, with `push_error()` or `push_warning()` |
| `shader_error` | a mistake in a shader. It is found when something is drawn, so by `check`, `shot` and `run --window` |
| `rule_broken` | something in `agent_rules()` didn't hold: `docs/testing.md` |
| `not_loaded`, `scene_not_loaded` | a scene, script or resource can't be loaded. The real mistake is mostly another problem in the same answer |
| `no_main_scene` | set `application/run/main_scene` in `project.godot`, or pass `--scene` |
| `game_quit` | something calls `get_tree().quit()` |
| `timeout` | it took longer than `--timeout`. Mostly a loop without an end; otherwise allow more time |
| `engine_stopped` | the engine crashed or was stopped. The end of its output is in the message |
| `crash_when_quitting` | all work was done, and then the engine crashed. Often a thread that still runs |
| `harness_failed` | the part of Bouldercat inside the game couldn't do its work. The message says why |
| `no_graphics_card` | drawn with a simpler renderer, so 3D can look different: `docs/playing.md` |

## Stopping at a line

About `debug`: `docs/debugging.md`.

| Code | What it means, and what to do |
|---|---|
| `line_not_reached` | the game never came to that line. The message says whether its function was called |
| `condition_never_held` | it came there, but never with what `--when` asks |
| `place_unknown` | there is no such script, function or line. The hint lists the right ones |

## Conversations

About a file of `BcTalk`: `docs/gameplay.md`.

| Code | What it means, and what to do |
|---|---|
| `talk_wrong` | a line that can't be read. The message says why |
| `talk_leads_nowhere` | `-> name` or `visits(name)` of a place that isn't in the file |
| `talk_unreachable` | a warning: the conversation never gets to this line or place |
| `talk_loose_end` | a warning: it ends here because nothing says where it goes on. Write `-> end` if that is right |
| `talk_unknown_value` | a warning: nothing ever sets this name. Mostly a typing error |

## Playing and pictures

| Code | What it means, and what to do |
|---|---|
| `bad_step` | a step of `play` has an unknown field or a wrong value. Nothing was done for it |
| `not_reached` | `until` didn't hold within the frames of the step |
| `not_as_expected` | `expect` doesn't hold after the step |
| `unknown_action`, `unknown_key`, `unknown_button` | there is no such input action, key, or button of a gamepad |
| `not_the_same` | something in `same` or `agent_same()` differs between the players: `docs/multiplayer.md` |
| `net_ended` | the game still uses a connection that is over. After `server_disconnected`, `connection_failed` and `close()`: `multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()` |
| `net_large` | more than 1392 bytes at once that may get lost. In pieces it gets lost more often: send less, or reliably |
| `net_two_servers` | two games host. Only the one with `--host` may |
| `no_focus` | `type` was used while no field had the focus. Click on it first in the same step |
| `state_twice` | two nodes of the group `agent` give the same name in `agent_state()`. Only the first counts |
| `layout_outside`, `layout_cut_off`, `layout_overlap`, `layout_button_covered` | a text or button is off the screen, doesn't fit, lies over another, or can't be clicked |
| `layout_missing_letters` | a text has letters or signs that the font doesn't have. Another font of this computer helps out here, but not everywhere: write it in words, or give the game a font that has them |
| `layout_contrast`, `layout_small_text` | a text is hard to read: too much like what is behind it, or too small |
| `other_window_size` | the window became another size than `--size` |
| `plain_picture` | the picture has one color. Is there a current camera, a light, and something to see? |
| `no_picture` | no window: start `play` with `--window` |
| `no_baseline`, `baseline_unreadable`, `other_size`, `other_renderer` | the earlier picture is missing, can't be read, or was made in another way. Make it again |
| `picture_changed` | more is different from the earlier picture than is allowed |

## Tests

| Code | What it means, and what to do |
|---|---|
| `test_failed` | a check of a test doesn't hold |
| `test_not_loaded`, `recording_not_loaded` | the file of the test has a mistake in it |
| `test_skipped` | `before_each` went wrong, so the test didn't run |
| `test_checks_nothing` | a warning: this test only notices errors of scripts |
| `no_tests` | there is no `test_*.gd` or `*.play.json`, or `--filter` fits none |

## Commands

| Code | What it means, and what to do |
|---|---|
| `usage` | the command was called wrongly. The message names what is wrong |
| `project_not_found` | there is no `project.godot` in that folder |
| `folder_not_empty` | choose another folder, so that nothing is overwritten |
| `template_unknown`, `feature_unknown`, `task_unknown`, `input_unknown`, `action_unknown` | that name doesn't exist. The hint lists the right ones |
| `scene_not_found`, `scene_not_read`, `outside_project` | `tree` or `scene` can't use that file |
| `path_broken` | a warning of `scene`: a path to a node still points to its old name or place |
| `nothing_found`, `old_name` | `api` or `docs` has nothing by that name, or it is one of Godot 3 |
| `program_unknown`, `config_unreadable`, `server_silent` | `connect` doesn't know that program, can't read its file, or got no answer from the server: `docs/mcp.md` |
| `root_not_found`, `outside_root`, `no_session`, `too_many_sessions` | about the MCP server: `docs/mcp.md` |
| `system_error` | the computer refused something, such as writing a file |
| `internal_error` | a mistake in Bouldercat itself. Please report it with `data.traceback` |

## The engine and finished games

| Code | What it means, and what to do |
|---|---|
| `engine_not_found` | `./bouldercat setup`, or set `BOULDERCAT_ENGINE` |
| `engine_not_working` | the engine is there and doesn't start. The message has its own words |
| `no_download`, `download_failed`, `checksum_wrong` | nothing for this computer, no network, or a damaged download |
| `no_reference` | this engine can't tell about its classes. `api` needs an editor build |
| `no_screen` | pictures need a screen or `xvfb` |
| `needs_bouldercat` | only in Bouldercat Engine itself, not in the official Godot |
| `export_failed`, `export_doesnt_run` | no finished game was made, or it stops by itself or doesn't start in a browser: `docs/export.md` |
| `browser_failed` | a warning: the web version was made, but no browser here could open it and draw. Set `BOULDERCAT_BROWSER` to one that works |
| `build_error`, `build_result_missing`, `scons_missing`, `zstandard_missing`, `git_failed`, `needs_clone`, `source_changed` | about building the engine: `docs/engine/building.md` |

## Measuring and learning

| Code | What it means, and what to do |
|---|---|
| `not_running` | a technique was chosen that doesn't run on this computer; the message tells why: `docs/graphics.md` |
| `nothing_for_rays` | ray tracing is on, but the `Environment` asks for no effect that it does: `docs/graphics.md` |
| `slower`, `heavier` | worse than the baseline of `bench`, by more than `--tolerance` |
| `not_comparable` | the baseline was measured with another engine, size or computer |
| `not_drawn` | measured without drawing, so it says nothing about the graphics card |
| `no_measurement` | no frames were measured. `run` tells why |
| `no_adapt` | `bench --adapt` needs `adapt.gd` in the game: `docs/every-computer.md` |
| `no_agent`, `state_unknown`, `state_not_numbers` | `train` and `Env` need `agent_state()` with numbers: `docs/neural-networks.md` |
| `game_ended`, `worker_stopped` | a game stopped while learning. `run` shows why; when memory is short, use fewer `--workers` |
| `goal_not_reached` | learning ended below `--goal`. `--continue` goes on |
| `nothing_learned` | learning was stopped before its first generation was done: more time, or a smaller `--population` |
| `nothing_to_continue`, `policy_differs` | `--continue` needs a file that `train` wrote, with the same `--axes`, `--observe`, `--hidden` and `--frames` |
