import argparse
import os
from pathlib import Path
import subprocess
import time

from PIL import Image

from capture import (
    build_window_reader, capture_witty, configure_xvfb_capture, open_window, output_directory, read_window,
)


COLUMNS = 60
ROWS = 12
PADDING = 2
COMMAND = r'stty size > "$1" || exit; printf "\033[2J\033[H\033[?25l\033[48;2;255;0;0m\033[K\033[0m"; exec /bin/sleep 20'
UNLINKABLE_SHADER = """\
layout(location = 2) in vec4 input_color;
void mainImage(out vec4 color, in vec2 uv) {
    color = input_color;
}
"""


def capture_grid(binary, name, columns, rows, *options):
    pty_size = name.with_suffix(".pty-size")
    capture_witty(
        binary,
        [
            "--config-default-files=false",
            f"--window-padding-x={PADDING}",
            f"--window-padding-y={PADDING}",
            f"--window-width={columns}",
            f"--window-height={rows}",
            "--shell-integration=none",
            *options,
            "-e", "/bin/sh", "-c", COMMAND, "grid-probe", str(pty_size),
        ],
        name,
        1,
    )
    if pty_size.read_text().split() != [str(rows), str(columns)]:
        raise RuntimeError(f"Expected a {columns}×{rows} initial PTY. See {pty_size}")
    with Image.open(name.with_suffix(".png")) as png:
        frame = png.convert("RGB")
        line = frame.crop((PADDING, PADDING, frame.width - PADDING, PADDING + 1))
        if line.getcolors(1) != [(line.width, (255, 0, 0))]:
            raise RuntimeError(f"{name}.png is missing the red background across the first terminal row")
        return frame.size


def wait_for_shader_color(process, helper, window, expected, screenshot):
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline and process.poll() is None:
        with read_window(helper, window) as image:
            center = (image.width // 2, image.height // 2)
            if image.getpixel(center) == expected:
                image.save(screenshot)
                return
        time.sleep(0.1)
    if process.poll() is None:
        with read_window(helper, window) as image:
            image.save(screenshot)
    raise RuntimeError(f"Witty did not render shader color {expected}. See {screenshot.parent}")


def check_shader_reload(binary, output):
    work = output / "shader-reload"
    work.mkdir()
    helper = work / "window_ppm"
    build_window_reader(helper)
    config = work / "config"
    red = work / "red.glsl"
    green = work / "green.glsl"
    for shader, color in [(red, "1, 0, 0"), (green, "0, 1, 0")]:
        shader.write_text(f"void mainImage(out vec4 color, in vec2 uv) {{ color = vec4({color}, 1); }}\n")
    config.write_text(f"custom-shader = {red}\n")
    command = [
        binary, "--config-default-files=false",
        "--window-decoration=none", "--window-save-state=never", "--shell-integration=none",
        f"--config-file={config}", "--keybind=ctrl+alt+9=reload_config",
        "-e", "/bin/sleep", "30",
    ]
    with open_window(command, work / "witty.log") as (process, window):
        wait_for_shader_color(process, helper, window, (255, 0, 0), work / "before.png")
        config.write_text(f"custom-shader = {green}\n")
        subprocess.run(["xdotool", "windowfocus", "--sync", window, "key", "ctrl+alt+9"], check=True, timeout=5)
        wait_for_shader_color(process, helper, window, (0, 255, 0), work / "after.png")



def check_ui_input(binary, output):
    work = output / "terminal-input"
    work.mkdir()
    events = work / "pty.log"
    shell = work / "test-shell"
    shell.write_text(
        "#!/bin/sh\n"
        "printf 'shell\\n' >> \"$WITTY_SMOKE_LOG\"\n"
        "while IFS= read -r line; do printf 'input:%s\\n' \"$line\" >> \"$WITTY_SMOKE_LOG\"; done\n"
    )
    shell.chmod(0o755)
    command = [
        binary, "--config-default-files=false", "--shell-integration=none",
        f"--command=direct:{shell}", "--window-show-tab-bar=auto",
        "--keybind=ctrl+alt+7=start_search", "--keybind=ctrl+alt+8=new_tab", "--keybind=ctrl+alt+9=new_split:right",
    ]

    def wait_for(line, count=1):
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            if events.exists() and events.read_text().splitlines().count(line) >= count:
                return
            time.sleep(0.05)
        raise RuntimeError(f"Expected {count} PTY event(s) {line!r}. See {work}")

    env = dict(os.environ, WITTY_SMOKE_LOG=str(events))
    with open_window(command, work / "witty.log", env=env) as (_, window):
        wait_for("shell")
        subprocess.run(["xdotool", "windowfocus", "--sync", window], check=True, timeout=5)
        def key(*keys):
            subprocess.run(["xdotool", "key", *keys], check=True, timeout=5)

        key("ctrl+alt+7")
        subprocess.run(["xdotool", "type", "find only"], check=True, timeout=5)
        key("Escape")
        for contents, shortcut in [("first", None), ("split", "ctrl+alt+9"), ("tab", "ctrl+alt+8")]:
            if shortcut:
                key(shortcut)
                wait_for("shell", 2 if contents == "split" else 3)
            subprocess.run(["xdotool", "type", contents], check=True, timeout=5)
            key("Return")
            wait_for(f"input:{contents}")


def main():
    parser = argparse.ArgumentParser(description="Check Linux screenshot content and viewport sizing in Xvfb.")
    parser.add_argument("witty", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    configure_xvfb_capture()
    try:
        output = output_directory(args.output)
        binary = args.witty.resolve()
        width, height = capture_grid(binary, output / "grid-60x12", COLUMNS, ROWS)
        wider, taller = capture_grid(binary, output / "grid-61x13", COLUMNS + 1, ROWS + 1)
        expected_width = COLUMNS * (wider - width) + 2 * PADDING
        expected_height = ROWS * (taller - height) + 2 * PADDING
        if (width, height) != (expected_width, expected_height):
            raise RuntimeError(
                f"Expected a {expected_width}x{expected_height} viewport for "
                f"{COLUMNS}x{ROWS} cells, captured {width}x{height}. See {output}"
            )
        with_tabs = capture_grid(
            binary, output / "grid-60x12-tabs", COLUMNS, ROWS,
            "--window-decoration=client",
            "--window-show-tab-bar=always",
        )
        if with_tabs != (width, height):
            raise RuntimeError(f"The configured tabs changed the capture size to {with_tabs}. See {output}")

        shader = output / "missing-vertex-output.glsl"
        shader.write_text(UNLINKABLE_SHADER)
        fallback = output / "shader-fallback"
        # The fragment shader compiles, but its input has no matching vertex output.
        if capture_grid(binary, fallback, COLUMNS, ROWS, f"--custom-shader={shader}") != (width, height):
            raise RuntimeError(f"Post-processing fallback changed the capture size. See {output}")
        log = fallback.with_suffix(".log")
        if "error initializing postprocess shaders" not in log.read_text():
            raise RuntimeError(f"Expected OpenGL to reject the post-processing pipeline. See {log}")
        check_shader_reload(binary, output)
        check_ui_input(binary, output)
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Linux screenshot check failed: {error}\n")
    print(f"Verified initial PTY and screenshot sizing, full-width erase, shader fallback and reload, and input through UI tabs and splits. See {output}")


if __name__ == "__main__":
    main()
