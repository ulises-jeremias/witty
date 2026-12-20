A translated fork of Ghostty

`Copyright (c) 2024 Mitchell Hashimoto, Ghostty contributors`


<img width="749" height="491" alt="Witty showing its build configuration and recent commits" src="docs/witty.png" />

## Building on Linux

Witty uses V UI for its Linux desktop interface. Install `make` and the Linux dependencies from CI, and build V from an upstream source checkout. [V compiler setup](.github/scripts/install-v.sh) · [Linux dependencies](.github/workflows/ci.yml)

From the Witty repository root, patch and rebuild V before building Witty. This fixes generated C errors such as `unknown type name '_fn_ptr_...'`.

```sh
make patch-v && make
```

Set `V=/path/to/v/v` on both commands to use a V source checkout outside your `PATH`. Run `make patch-v` again after updating or resetting that checkout.

The build fetches a pinned upstream V UI revision and builds its native libraries before compiling Witty. It includes the bundled glslang shader compiler. The `libslang-devel` package provides the separate S-Lang library.

For a source-only check, run `make check`. To call the build driver directly, run the following command.

```sh
VFLAGS='-cc clang' v -b c -path "$PWD|@vlib|@vmodules" run tools/build install
```

Run the installed application with `./v-out/bin/witty`.

## Building on macOS and Windows

The desktop app uses V UI on macOS, Windows, and Linux. Run `make` with the V compiler CI builds (the commit pinned in `.github/scripts/install-v.sh`, patched by `make patch-v`) and the build dependencies from the corresponding job. On Windows, use Git Bash with the MinGW toolchain and Clang on `PATH`. Use `make` instead of `v -prod -cc clang .` so the build driver selects the C backend and links the native dependencies.

To run the Windows download, extract the entire ZIP and open `witty\bin\witty.exe`. The terminal requires an OpenGL 4.3 driver.

The macOS bundle installs to `v-out/Witty.app`. The Windows desktop executable installs to `v-out/bin/witty.exe`. The Windows release also provides a separate `libwitty-vt.dll` archive for embedders.

## FastC builds

The build driver selects V's FastC backend for supported targets. Native macOS debug builds and Linux debug and release builds of the desktop app use it: debug builds compile with TinyCC (Clang on arm64 Linux) and release builds with Clang. Tests, generators, checks and other targets use the C backend, and `WITTY_BACKEND=c` selects it for the app too.

FastC needs fixes newer than the pinned V, while V UI needs the pinned V's `gg`. CI builds a FastC compiler from the commit pinned as `fastc_ref` in `.github/scripts/install-v.sh`, with the pinned V's `gg`, `sokol` and `fontstash`, and passes it as `FASTC`. Point `FASTC` at such a compiler locally:

```sh
make FASTC=/path/to/vfast
make fastc FASTC=/path/to/vfast   # standalone macOS debug executable with compiler timings
```

Builds are incremental: the build tool, native libraries, generators and host tools are rebuilt only when their sources, flags or compiler change, so the first build takes longest. FastC also keeps the generated C of each source file and, on macOS, the TinyCC object of each of the twelve translation units, so after an edit inside a function only that file's C and its unit are compiled again. `make fastc` prints compiler timings and statistics, and reuses the native libraries of its previous build without checking them; set `WITTY_REFRESH_NATIVE=1` to rebuild them after changing native sources, shaders or toolchains. If the Metal compiler is unavailable, `WITTY_USE_PREBUILT_METALLIB=1` explicitly reuses an existing matching `.witty-build/native/witty.metallib`.

## Building for Vinix

Set `WITTY_VINIX_SOURCE` to a Vinix checkout, or place that checkout at `../vinix`. Point `WITTY_VINIX_CC` and `WITTY_VINIX_CXX` at Clang compiler wrappers for the target's musl sysroot. Use `WITTY_VINIX_AR`, `WITTY_VINIX_STRIP` and `READELF` to select target-compatible tools when cross-compiling.

```sh
make check-vinix
make vinix
```

The default target is `aarch64-vinix`. Use `VINIX_TARGET=x86_64-vinix` with the matching toolchain for x86-64. Vinix defaults to `ReleaseSmall` so the executable embeds its fonts and Unicode tables. The build verifies that it is a static ELF and installs it at `v-out/<target>/bin/witty`.

Vinix hosts the UI2 window and reads software-rendered terminal panes from shared memory. Register the executable with the compositor as a standalone hosted UI2 client with keyboard, pointer and polling enabled. The compositor passes `VINIX_REQUEST_FD` and `VINIX_RESPONSE_FD` to the process. Clipboard text stays within each Witty process. Custom shaders and terminal images require a GPU renderer.

## Capturing the terminal

Witty saves the rendered terminal viewport at backing-pixel resolution and exits.
On macOS, the desktop app opens a window and writes a Display P3 PNG without requesting Screen Recording permission.

```sh
./Witty.app/Contents/MacOS/witty --screenshot=/tmp/witty.png -e /bin/ls -G
```

On Linux, capture reads the terminal surface at the configured grid size. Run it on a desktop or use Xvfb for automation.

```sh
xvfb-run -a ./v-out/bin/witty --screenshot=/tmp/witty.png -e /bin/ls --color=always
```

Set `SCREENSHOT_SETTLE_SECONDS` to change the default two-second wait before capture.

The [render comparison probes](build_support/reference_probes/render_parity/README.md) replay common workloads and compare Witty’s screenshots with freshly captured Ghostty windows on Linux and recorded Ghostty reference hashes on macOS.
