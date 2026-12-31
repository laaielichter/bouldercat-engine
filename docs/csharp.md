# Games in C#

Every command works for a game with scripts in C# too, and scripts in both languages can be in one game. GDScript needs nothing
extra and starts faster, so choose C# when you know it better, or when code or a library for it is there already.

## Setting it up

```sh
./bouldercat setup --dotnet     # once: the official .NET version of Godot 4.8, checked by checksum
```

The compiler is the .NET SDK 10 or newer, which is free: `apt-get install dotnet-sdk-10.0`, `winget install Microsoft.DotNet.SDK.10`
or `brew install dotnet-sdk`. Both are only used for games that have a `.cs` file or a `.csproj`. What a game itself needs of Godot is in the
download, so compiling needs no network.

## Writing

Put `Player.cs` in the project and run `check`. It makes the `.csproj` and the `.sln` when they aren't there, compiles, and
compares the scenes with the scripts.

```csharp
using Godot;

public partial class Player : CharacterBody2D // The class has the name of the file, and is partial.
{
	[Export] public float Speed = 200f;
	[Export] public int Lives = 3;
	[Signal] public delegate void HitEventHandler(int damage); // The signal is called Hit.

	public override void _PhysicsProcess(double delta)
	{
		Velocity = Input.GetVector("ui_left", "ui_right", "ui_up", "ui_down") * Speed;
		MoveAndSlide();
	}

	public void Hurt(int damage)
	{
		Lives -= damage;
		EmitSignal(SignalName.Hit, damage);
	}

	public Godot.Collections.Dictionary agent_state() => new() { { "x", Position.X }, { "lives", Lives } };
}
```

In a scene, properties, signals and functions of a C# script have the name they have in C#:

```text
[node name="Player" type="CharacterBody2D" parent="." groups=["agent"]]
script = ExtResource("1")
Lives = 5

[connection signal="Hit" from="Player" to="." method="OnHit"]
```

What `./bouldercat` asks of a game keeps its own name: `agent_state()`, `agent_rules()`, `agent_done()` and so on, public, and with
`Godot.Collections.Dictionary` for what is a dictionary in GDScript.

`./bouldercat api MoveAndSlide` finds `move_and_slide()`. The rule: functions, properties and signals are written `LikeThis`, and a function
that the engine calls begins with `_`, such as `_Ready()`.

## Testing

Tests stay in GDScript, and call what is in C# by its own name:

```gdscript
func test_hurt(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	main.get_node("Player").Hurt(2)
	t.eq(main.get_node("Player").Lives, 3)
```

## What is different

| Command | In C# |
|---|---|
| every command that starts the game | compiles first, but only when something changed. Mistakes that the compiler finds stop it |
| `check` | the compiler, the scenes, and `GetNode("...")`, input actions and paths of files that lead nowhere |
| `run`, `test`, `play` | an exception is a `script_error` with its line and who called it, but without the values of variables |
| `debug` | can't stop in C#. `--changes Player:Lives` does work |
| `test --coverage` | counts only GDScript |
| `rename`, `format`, `check --fix` | only GDScript. After a new name in C#, `check` tells every place that has the old one |
| `export` | for Windows, Linux and macOS. The game comes with a folder of about 85 MB with .NET in it, or has it inside on a Mac. Not for the web: Godot has no engine for that |

## What a problem means

| Code | What to do |
|---|---|
| `csharp_error`, `csharp_warning` | what the compiler says, with its own code, such as `CS0103`. The hint often has the name that was meant |
| `dotnet_engine_missing` | the game has C#, and the engine you use can't run that: `./bouldercat setup --dotnet` |
| `dotnet_missing` | there is no .NET SDK 10 or newer. The hint has the command for your computer |
| `csharp_other_name` | the engine looks for one `.csproj`: that with the name in `project/assembly_name`. The hint has the line for `project.godot` |
| `dotnet_failed` | the compiler stopped for another reason. The message is what it said last |
| `coverage_without_csharp` | a warning: lines of C# aren't in the percentage |
| `no_dotnet_export` | there is no engine for C# on that platform |
