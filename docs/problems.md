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
| `script_error` | a mistake in a script. The rest of that function is skipped. `values` and `called_from` tell more, see below |
| `engine_error`, `engine_warning` | the engine refused something. The place is the line of the script that asked for it, if there is one |
| `push_error`, `push_warning` | the game said so itself, with `push_error()` or `push_warning()` |
| `shader_error` | a mistake in a shader. It is found when something is drawn, so by `check`, `shot` and `run --window` |
| `rule_broken` | something in `agent_rules()` didn't hold: `docs/testing.md` |
| `not_loaded`, `scene_not_loaded` | a scene, script or resource can't be loaded. The real mistake is mostly another problem in the same answer |
| `no_main_scene` | set `application/run/main_scene` in `project.godot`, or pass `--scene` |
| `never_freed` | a warning of `run --seconds 10` or longer: of these nodes or objects there are more and more, so the game gets slower by the minute. The four numbers are the lowest in each part of the run. The hint says what to free. A level that is filled once and waves that come and go don't count |
| `game_quit` | something calls `get_tree().quit()` |
| `timeout` | it took longer than `--timeout`. Mostly a loop without an end; otherwise allow more time |
| `engine_stopped` | the engine crashed or was stopped. The end of its output is in the message |
| `crash_when_quitting` | all work was done, and then the engine crashed. Often a thread that still runs |
| `harness_failed` | the part of Bouldercat inside the game couldn't do its work. The message says why |
| `no_graphics_card` | drawn with a simpler renderer, so 3D can look different: `docs/playing.md` |

## What the variables held

An error in a script comes with what a person would look up in a debugger:

```json
{"code": "script_error", "message": "Invalid assignment of property or key 'position' ... on a base object of type 'Nil'.",
 "file": "res://enemy.gd", "line": 20, "called_from": ["_ready (res://enemy.gd:27)"],
 "values": {"amount": 2, "left": 1, "target": null, "health": 3}}
```

`values` has the arguments and local variables of the function, and the variables of the script that it uses, at the moment it went
wrong. `"freed"` is an object that is gone, and `"nan"` a number that is none. Long lists and texts are cut short. With an
error that comes back, they are of the first time. A failed check in a test has the `values` of that test. So there is no need to add
`print()` and run again. `bench` leaves them out, because looking takes time.

## Stopping at a line

About `debug`: `docs/debugging.md`.

| Code | What it means, and what to do |
|---|---|
| `line_not_reached` | the game never came to that line. The message says whether its function was called |
| `condition_never_held` | it came there, but never with what `--when` asks |
| `place_unknown` | there is no such script, function or line. The hint lists the right ones |
| `watch_unknown` | the game never had this node or property |
| `never_changed` | with `--changes`: the value stayed as it was, or the condition never began to hold |
| `change_not_found` | with `--changes`: the second run of the game went another way than the first |
| `not_seen`, `never_touches`, `not_clickable`, `not_heard`, `not_running` | the answers of `why`: what keeps a node from being seen, touched, clicked, heard or run |

## Conversations

About a file of `BcTalk`: `docs/gameplay.md`.

| Code | What it means, and what to do |
|---|---|
| `talk_wrong` | a line that can't be read. The message says why |
| `talk_leads_nowhere` | `-> name` or `visits(name)` of a place that isn't in the file |
| `talk_unreachable` | a warning: the conversation never gets to this line or place |
| `talk_loose_end` | a warning: it ends here because nothing says where it goes on. Write `-> end` if that is right |
| `talk_unknown_value` | a warning: nothing ever sets this name. Mostly a typing error |
| `quest_wrong` | a line in a file with quests that can't be read. The message says why |
| `quest_never` | a warning: this quest never begins, or this goal can't be reached, because no script, scene or conversation has that name |
| `quest_unknown_value` | a warning: nothing ever sets this name |

## Playing and pictures

| Code | What it means, and what to do |
|---|---|
| `bad_step` | a step of `play` has an unknown field or a wrong value. Nothing was done for it |
| `not_reached` | `until` didn't hold within the frames of the step |
| `not_as_expected` | `expect` doesn't hold after the step |
| `unknown_action`, `unknown_key`, `unknown_button` | there is no such input action, key, or button of a gamepad |
| `not_the_same_as_before` | the game does something else than the earlier version: `docs/testing.md` |
| `no_earlier_version` | there is no such commit or folder for `--before` |
| `not_repeatable` | the earlier version isn't the same twice with the same input. Those names were left out |
| `compared_little` | without `agent_state()`, `same` sees only places, texts and errors |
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
| `no_picture` | no window: start `play` with `--window`. From `model` it is a warning: the model is there, and no picture of it |
| `no_baseline`, `baseline_unreadable`, `other_size`, `other_renderer` | the earlier picture is missing, can't be read, or was made in another way. Make it again |
| `sound_nothing`, `sound_unheard`, `sound_silent` | with `--sound`: nothing to hear in the whole run, a sound that is too quiet or on a bus that is off, or a sound with nothing in it |
| `sound_too_loud`, `sound_drowned`, `sound_stopped`, `sound_double` | everything together is louder than a loudspeaker can play, a sound is lost in the rest, was cut off, or plays twice at once: `docs/playing.md` |
| `sound_late`, `sound_clipped`, `sound_cut_off`, `sound_seam` | the sound itself begins with silence, is torn, or ticks at its end or where it goes round |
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
| `nothing_found`, `old_name`, `other_engine` | `api` or `docs` has nothing by that name, or it is one of Godot 3, Unity or Unreal |
| `sprite_unknown`, `bad_recipe`, `sprite_unreadable` | `sprite` doesn't know that kind, can't make something of the recipe, or can't read that picture: `docs/sprites.md` |
| `file_not_found` | that file is not in the project |
| `sprite_empty`, `sprite_loose_point`, `sprite_stands_still`, `sprite_jumps` | a warning about a drawing: an empty frame, a point that nothing touches, frames that are all the same, or feet that go up and down |
| `sprite_many_colors` | a warning: more colors than drawings with large points look good with. `--palette` helps |
| `program_unknown`, `config_unreadable`, `server_silent` | `connect` doesn't know that program, can't read its file, or got no answer from the server: `docs/mcp.md` |
| `root_not_found`, `outside_root`, `no_session`, `too_many_sessions` | about the MCP server: `docs/mcp.md` |
| `system_error` | the computer refused something, such as writing a file |
| `internal_error` | a mistake in Bouldercat itself. Please report it with `data.traceback` |

## The engine and finished games

| Code | What it means, and what to do |
|---|---|
| `engine_not_found` | `./bouldercat setup`, or set `BOULDERCAT_ENGINE` |
| `engine_not_working` | the engine is there and doesn't start. The message has its own words. `./bouldercat setup --official` takes the official Godot instead |
| `no_download`, `download_failed`, `checksum_wrong` | nothing for this computer, no network, or a damaged download |
| `no_reference` | this engine can't tell about its classes. `api` needs an editor build |
| `no_screen` | pictures need a screen or `xvfb` |
| `needs_bouldercat` | only in Bouldercat Engine itself, not in the official Godot: `docs/engine/releasing.md` tells where it is ready-made |
| `export_failed`, `export_doesnt_run` | no finished game was made, or it stops by itself or doesn't start in a browser or on a phone: `docs/export.md` |
| `picture_larger_than_drawn`, `sound_takes_much_room` | warnings of `export`: a file that could be much smaller. The hint tells how: `docs/export.md` |
| `phone_no_touch`, `phone_orientation`, `no_icon` | warnings of `export --platform android`: what the game lacks for a phone. The hint tells how to add it |
| `adb_not_found`, `no_phone`, `phone_refused` | `--install` can't reach a phone, or the phone didn't take the game: `docs/export.md` |
| `browser_failed` | a warning: the web version was made, but no browser here could open it and draw. Set `BOULDERCAT_BROWSER` to one that works |
| `build_error`, `build_result_missing`, `scons_missing`, `zstandard_missing`, `git_failed`, `needs_clone`, `source_changed` | about building the engine: `docs/engine/building.md` |

## Sounds

| Code | What it means, and what to do |
|---|---|
| `sound_silent`, `sound_late`, `sound_clipped`, `sound_cut_off`, `sound_seam`, `sound_loud` | warnings of `sound` about a file: `docs/sound.md` |
| `sound_unknown`, `texture_unknown`, `model_unknown`, `bad_recipe` | there is no such kind or mood, or the recipe has a mistake. The message names it |
| `texture_failed`, `model_failed` | the pictures of a material weren't painted, or the model wasn't built. The message has the words of the engine |
| `part_floats` | a warning of `model`: a part of the recipe touches nothing that stands on the ground, or the whole model begins above it. `at` is the middle of a part |
| `no_addon` | the folder `addons/bouldercat` isn't in the project, and what you asked for needs it |
| `sound_not_found`, `sound_not_read` | the file isn't there, or the engine can't play it |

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
| `not_finished` | `ready`: `agent_play()` didn't get to the end of the game every time. `play` with `"bot": true` and pictures shows where it stops |
| `no_pause`, `no_new_game` | `ready`: Escape does nothing while playing, or nothing begins a new game after the end |
| `no_gamepad`, `no_key`, `no_icon` | `ready`: actions that can't be done with a gamepad, or not with keys and mouse; no `config/icon` in `project.godot` |
| `too_slow` | `ready`: one of 100 frames takes longer than there is for 60 in a second: `docs/every-computer.md` |
| `value_unknown` | `--set` of `tune` names a file, a name or a line that isn't there, or that is there twice: `docs/tuning.md` |
| `no_difference` | `tune`: every game went exactly the same with each value. It may not be used, or a scene sets another one |
| `not_measured` | `measure` in a step names something that isn't there, or that is no number |
| `no_agent_play`, `bad_play` | a step with `bot` needs `agent_play()`, which gives what to hold: `docs/playing.md` |
| `no_agent`, `state_unknown`, `state_not_numbers` | `train` and `Env` need `agent_state()` with numbers: `docs/neural-networks.md` |
| `game_ended`, `worker_stopped` | a game stopped while learning. `run` shows why; when memory is short, use fewer `--workers` |
| `goal_not_reached` | learning ended below `--goal`. `--continue` goes on |
| `nothing_learned` | learning was stopped before its first generation was done: more time, or a smaller `--population` |
| `nothing_to_continue`, `policy_differs` | `--continue` needs a file that `train` wrote, with the same `--axes`, `--observe`, `--hidden` and `--frames` |
