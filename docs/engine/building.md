# Building the engine

```sh
./bouldercat build                                  # the editor, for this computer
./bouldercat build --target template_release        # what players get
./bouldercat build --prepare-only                   # only the source, in .bouldercat/source
```

`build` downloads Godot 4.8, mimalloc and the headers of Streamline at a fixed commit, adds the changes in `engine/`, and
runs SCons. Errors come back as problems; the whole log is `.bouldercat/build.log`.

## What you need

Git, Python, `pip install scons zstandard`, about 10 GB of disk, and:

- **Linux**: a C++ compiler and the packages in
  [Godot's list](https://docs.godotengine.org/en/stable/engine_details/development/compiling/compiling_for_linuxbsd.html).
- **Windows**: a compiler. [llvm-mingw](https://github.com/mstorsjo/llvm-mingw/releases) works without installing: unpack it,
  and give its folder to `build`:

  ```sh
  py bouldercat build -- use_mingw=yes use_llvm=yes mingw_prefix=C:/llvm-mingw accesskit=no angle=no
  ```

`ccache` is used when it is there and makes a second build much quicker.

## What was tried

| Build | State |
|---|---|
| Linux x86-64, editor, GCC 13 | builds, and passes the tests of this repository |
| Windows x86-64, release template, made on Linux with Clang 20 | builds, and draws the test scene under Wine 9 |
| Windows x86-64, debug template, made on Windows with llvm-mingw (Clang 23) | builds, and draws the measuring scene on an NVIDIA RTX card |
| Windows with Visual Studio | not tried |
| macOS, ARM, Android, web | not tried |

## Only for your own processor

`--march native` lets the compiler use everything your processor can. The result may not start on another computer.
