# Ready-made engines

`engine/downloads.json` lists the engines that `setup` and `export` download: the editor and the engine that goes into a game,
each with its checksum. What isn't in it comes from the official Godot: the web, macOS, Linux on ARM, and everything as long as
the lists there are empty.

For the maintainer:

1. Start the workflow `Engine` with a name such as `engine-4.8-1`: the version of Godot, and a number that goes up. It builds the
   editor and the release template for Windows and Linux, and puts them in a draft release that visitors don't see. Then it runs
   `setup`, `export` and all tests with them, on both systems. The graphics card there is imitated by the processor.
2. Try the files of the draft on a real computer with Windows and a graphics card. Nothing is published before that.
3. Start `Engine` again on `main`, with the same name, and in `tried` one line about how it did on that computer. That line goes in the
   text of the release, so nothing private in it. This publishes the draft. Its files stay the same from then on; for a repair
   there is a new number.
4. Write the checksums, and make a pull request of it:

   ```sh
   python3 tools/release_engine.py pin <folder with the four archives> --tag engine-4.8-1
   ```

## What they are built with

Both have the options that Godot uses for its own releases, with optimization over the whole program. They start on the
same computers as the official Godot: an x86-64 processor with SSE4.2 (2008 or newer). No `--march`, so nothing is made for one kind.

- **Linux**: the compiler of Godot's own releases, against glibc 2.28.
- **Windows**: llvm-mingw, with mimalloc. Without Direct3D 12: a game that asks for it gets Vulkan. Old computers without Vulkan get
  OpenGL, or Direct3D 11 through ANGLE.

The licenses of Godot and what is in it are in every archive. Files of NVIDIA, AMD and Intel never are.
