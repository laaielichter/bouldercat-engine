# Everything around a game

A finished game is more than a level: a start menu, settings that are kept, a pause, saving, an end, and credits.
`./bouldercat new my_game --template complete` has all of that around a small example. It works with mouse, keys and a gamepad,
on a wide screen and on a phone held upright, in English and Dutch. It needs no picture or sound files.

## What is where

| File | |
|---|---|
| `menu.tscn` | the start menu: go on, new game, settings, credits, quit |
| `level.tscn` | the game itself. Put your own here, or change `GAME` in `menu.gd` |
| `bot.gd` | plays the example level by itself, for `agent_play()` in `level.gd` and `menu.gd`: `docs/playing.md` |
| `pause.tscn` | stops the game and shows a menu. Put it in the scene of your own game; it needs nothing else |
| `settings.gd` | an autoload: what the player chose, what it does, and the file it is kept in |
| `settings_panel.tscn` | the page with the settings, used by both menus |
| `credits.gd` | who made it, and the licenses of Godot and its parts. The license of Godot asks for that, so keep it |
| `sounds.gd` | an autoload: short sounds and music, made in the script. Every button makes a sound by itself |
| `theme.tres` | the look of all buttons, sliders and panels |
| `texts/nl.po` | the texts in Dutch |

## Putting your own game in it

1. Make your game in `level.tscn`, and keep the node `Pause` in it. Write its own `agent_play()`, and `ready` plays it from the menu
   to the end: `docs/finished.md`.
2. Give what has to be saved `save_state()`, see "Saving and loading a game" in `docs/gameplay.md`. "Save and stop" and closing
   the window save the game; closing a page in a browser doesn't. "Continue" is only there when there is something to go on with.
3. Call `BcSave.remove("game")` when the game is over, as `_finish()` in `level.gd` does.
4. Write your names in `MADE_BY` in `credits.gd`.
5. Run `test`. The tests go through all menus as a player does, so they fail when a page can't be left any more.

## One more setting

1. A line in `START` in `settings.gd`, with the value it begins with.
2. What it does, in `_apply()` there.
3. A name and a slider or button in `settings_panel.tscn`, under `General`, and its signal in `settings_panel.gd`.

It is then kept by itself. An action that the player may give another key goes in `CONTROLS`, and its name in `NAMES` in
`settings_panel.gd`.

## One more language

The texts in scenes and scripts are English, and `texts/nl.po` says what each is in Dutch. For another language copy that file,
change `Language:` and every `msgstr`, and add the file to `locale/translations` in `project.godot`. The button for the
language finds it by itself. In scripts, write `tr("Stars %d") % stars`: first translate, then fill in the numbers.

A table does the same: a `.csv` file with a first line `keys,en,nl`, and a line for every text. The engine makes a
`.translation` file for each language out of it, and those go in `locale/translations`.

A missing translation gives no error, the player just sees the other language. As soon as a game has one `.po` file or such a
table, `check` looks for them in scenes, scripts, and the conversations and quests of `BcTalk` and `BcQuests`. All are warnings:

| Code | What is wrong |
|---|---|
| `translation_missing` | texts that one language has and another lacks |
| `text_not_translated` | texts that a player sees and no language has. For a name that stays the same, set `auto_translate_mode = 2` on its node |
| `translation_never_found` | `label.text = "Score: %d" % score`: the engine looks up `Score: 7`, and no language has that. The hint gives the line with `tr()` |
| `translation_filled_in_wrongly` | `%d` or `{name}` in one language and not in the other: filling it in goes wrong there |
| `translation_not_used` | a file with translations that `project.godot` doesn't name. The hint gives the whole line |

It leaves out what a script fills in, numbers, addresses and the name of the game.

## What a menu needs

These go wrong the most, and are right here:

- Something always has the focus: `grab_focus()` when a page opens, and back on the same button when it closes. Without it a
  gamepad can't choose anything.
- `ui_accept` and `ui_cancel` have a button of the gamepad. Godot gives them none.
- The pause menu has `process_mode = 3` (always), or it stops with the game.
- `get_tree().paused` becomes `false` before another scene opens.
- `Escape` closes a page of the menu before it lets the game go on.
- When the gamepad falls out, the game stops.
