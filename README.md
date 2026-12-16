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
VFLAGS='-cc clang' v -path "$PWD|@vlib|@vmodules" run tools/build install
```

Run the installed application with `./v-out/bin/witty`.

## Building on macOS and Windows

The desktop app uses V UI on macOS, Windows, and Linux. Run `make` with the V compiler CI builds (the commit pinned in `.github/scripts/install-v.sh`, patched by `make patch-v`) and the build dependencies from the corresponding job. On Windows, use Git Bash with the MinGW toolchain and Clang on `PATH`. The Windows terminal window requires an OpenGL 4.3 driver.

The macOS bundle installs to `v-out/Witty.app`. The Windows desktop executable installs to `v-out/bin/witty.exe`. The Windows release also provides a separate `libwitty-vt.dll` archive for embedders.

## FastC debug builds on macOS

Use the patched V checkout above for the runtime and build driver. Set `PINNED` to its absolute path and ensure it has bundled TinyCC. Build the FastC compiler from [V PR #34538](https://github.com/vlang/v/pull/34538) in a separate checkout. Place both optimized compilers beside the pinned vlib because the UI uses its gg APIs.

```sh
# From the patched, pinned V checkout
export PINNED="$PWD"
./v -prod -o ./vprod cmd/v

# From the V PR checkout
./v -g -keepc -o ./vnew cmd/v
./vnew -prod -all-backends -o "$PINNED/vprod-fastc" cmd/v

# From Witty
make fastc V="$PINNED/vprod" FASTC="$PINNED/vprod-fastc"
.witty-build/artifacts/witty-fastc --version
```

This builds a standalone debug executable and prints compiler timings and statistics. The first build prepares native libraries. Set `WITTY_REFRESH_NATIVE=1` to rebuild them after changing native sources, shaders or toolchains. If the Metal compiler is unavailable, `WITTY_USE_PREBUILT_METALLIB=1` explicitly reuses an existing matching `.witty-build/native/witty.metallib`. Use the regular install target for a complete app bundle.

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
