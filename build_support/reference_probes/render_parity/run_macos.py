import argparse
import base64
import csv
from functools import partial
import hashlib
import math
import os
from pathlib import Path
import platform
import shlex
import shutil
import subprocess
import sys
import tempfile
import time

from PIL import Image

from applications import (
    NEOVIM_FIXTURES, TMUX_ACTIVE, prepare_applications, prepare_neovim, tmux_fixture_command,
    tmux_session_command, write_pager_fixture,
)
from capture import capture_witty, output_directory, write_versions
from fixtures import CLEAR as CLEAR_FRAME
from fixtures import (
    RESIZE_WRAP_COLOR, SHADER_RELOAD_STAGES, TERMINAL_COLOR_CONFIGURED, TERMINAL_COLOR_PALETTE,
    TERMINAL_COLOR_RESET, TERMINAL_COLOR_SCREEN,
    WALLPAPER_OPTIONS, WALLPAPER_RELOAD_MARKER, WALLPAPER_RELOAD_STAGES,
    colored_line_erase, font_zoom_frame, grapheme_sequences, kitty_animation,
    kitty_chunked_frames, kitty_cursor, kitty_delete_selection, kitty_delete_visible, kitty_history,
    kitty_layers, kitty_layout, kitty_relative, kitty_retransmit, kitty_scroll, kitty_unicode,
    kitty_unicode_pinned, prepare_raster_effects, shader_fixture_options, shader_reload_configs,
    shader_reload_frame, terminal_color_config, terminal_color_updates, wallpaper_reload_configs, wide_selection_frame,
    wrapped_wide_edits, wrapped_wide_glyphs,
)


REFERENCE = Path(__file__).with_name("ghostty-1.4.0-macos.tsv")
WINDOW_COLUMNS, WINDOW_ROWS = 56, 15
OPTIONS = (
    "--config-default-files=false",
    "--window-save-state=never",
    f"--window-width={WINDOW_COLUMNS}",
    f"--window-height={WINDOW_ROWS}",
    "--shell-integration=none",
    "--window-colorspace=display-p3",
    "--window-theme=dark",
    "--background=161820",
    "--foreground=e4e5e9",
    "--cursor-color=ffeeaa",
    "--cursor-style-blink=false",
)
DEFAULT_WINDOW = ("--window-width=0", "--window-height=0")
TMUX_COPY_FIXTURES = ("tmux-copy-search", "tmux-copy-selection")
TMUX_COPY_MATCH = "needle: first"
TMUX_FIXTURES = ("tmux", "tmux-switch-pane", *TMUX_COPY_FIXTURES)
OPTIONAL_APPLICATIONS = {"tmux": TMUX_FIXTURES, "nvim": NEOVIM_FIXTURES}
FONT_ZOOM_KEYS = {
    "font-zoom-larger": ("f7",),
    "font-zoom-restored": ("f7", "f8"),
    "font-zoom-smaller": ("f8",),
    "font-zoom-reset": ("f8", "f9"),
    "font-zoom-fractional": ("f10",),
    "font-zoom-pty": ("f7",),
}
WINDOW_RESIZES = {
    "resize-cursor-in-blanks": ((320, 160), "9;39"),
    "resize-cursor-near-bottom": ((320, 160), "9;39"),
    "resize-pending-wrap": ((528, 263), "15;65"),
    "resize-prompt-last": ((320, 160), "9;39"),
}
SCROLLBACK_KEYS = {
    "scrollback-page-up": ("f10",),
    "scrollback-keep-position": ("f10", "space"),
    "scrollback-follow-output": ("f10", "space"),
    "scrollback-search": ("f7",),
    "scrollback-search-selected": ("f7", "f8"),
    "scrollback-search-wrap": ("f7", "f8", "f9"),
    "scrollback-search-return": ("f7", "f8", "f9", "f8"),
}
SCROLLBACK_OUTPUT_OPTIONS = {
    "scrollback-keep-position": "--scroll-to-bottom=no-keystroke,no-output",
    "scrollback-follow-output": "--scroll-to-bottom=no-keystroke,output",
}
RELOAD_STEPS = {
    f"{fixture}{suffix}": (fixture, step)
    for fixture, stages in (
        ("wallpaper-reload", WALLPAPER_RELOAD_STAGES),
        ("shader-reload", (*SHADER_RELOAD_STAGES, "-invalid", "-recover")),
    )
    for step, suffix in enumerate(stages)
}
TERMINAL_COLOR_RELOAD_CASES = {
    f"terminal-colors-reload{suffix}{'-translucent' if translucent else ''}": (frame, keys, translucent)
    for translucent in (False, True)
    for suffix, frame, keys in (
        ("-initial", "initial", ()),
        ("-overrides", "overrides", ()),
        ("", "overrides", ("f7",)),
        ("-reset", "overrides", ("f7", "space")),
    )
}
SELECTION_DRAGS = {
    # The emoji spans columns 13 and 14. Begin the drag on the second cell.
    "selection-wide": (14.25, 3.5, 19.8, 3.5),
    "selection-wide-translucent": (14.25, 3.5, 19.8, 3.5),
    # Drag from the continuation line back across the trailing cell at the right edge.
    "selection-wrap-backward": (5.8, 7.5, 55.2, 6.5),
    "selection-rectangle": (12.25, 2.5, 20.75, 4.5),
}
TRANSLUCENT_WINDOW = (
    "--background-opacity=0.5", "--window-padding-x=7,5", "--window-padding-y=3,8",
)
CLEAR = r'printf "\033[2J\033[H"'
CLEAR_AND_HIDE_CURSOR = r'printf "\033[2J\033[H\033[?25l"'
CURSOR = r'printf "\033[2J\033[H\033[4G\033[38;2;151;249;164mabc\033[0m"'
TEXT = "ordinary text 0123456789 -+=>\r\nASCII ilI1O0 fi ffi => != ->\r\n"
ANSI = (
    "\x1b[1;31mBold red\x1b[0m / \x1b[3;32mItalic green\x1b[0m / \x1b[4;34mUnderline blue\x1b[0m\r\n"
    "\x1b[7mReverse\x1b[0m / \x1b[9mStrike\x1b[0m / \x1b[2mFaint\x1b[0m / "
    "\x1b[38;2;123;89;245;48;2;17;24;37mTrue Color\x1b[0m\r\n"
    "\x1b[48;5;24m     indexed background     \x1b[0m\r\n"
)
UNICODE = (
    "┌─────┬─────┐ ╭────╮ ░▒▓█\r\n"
    "│ ▄▆▀ └→←↕  │ │ ▖▚▝ │\r\n"
    "└─────┴─────┘ ╰────╯ \ue0b0 \ue0b2\r\n"
    "café cafe\u0301 漢字 😀 🚀 ❤️ 👩‍💻\r\n"
)
KITTY_FIXTURES = {
    "kitty-layers": kitty_layers,
    "kitty-layout": kitty_layout,
    "kitty-retransmit": kitty_retransmit,
    "kitty-unicode": kitty_unicode,
}
KITTY_GRID_FIXTURES = {
    "kitty-scroll-up": partial(kitty_scroll, down=False),
    "kitty-scroll-down": partial(kitty_scroll, down=True),
    "kitty-history": partial(kitty_history, rows=WINDOW_ROWS),
    "kitty-cursor": partial(kitty_cursor, columns=WINDOW_COLUMNS),
    "kitty-relative": kitty_relative,
    "kitty-delete-selection": kitty_delete_selection,
    "kitty-delete-visible": partial(kitty_delete_visible, rows=WINDOW_ROWS),
    "kitty-animation": kitty_animation,
    "kitty-unicode-pinned": kitty_unicode_pinned,
}
WAIT_FOR_PTY_GRID = r'''while :; do
    size=$(/bin/stty size) || exit 1
    case "$size" in
        "0 "*|*" 0") ;;
        *)
            if [ -z "$2" ] || [ "$size" = "$2" ]; then
                break
            fi
            ;;
    esac
    /bin/sleep 0.01
done
'''
LESS = WAIT_FOR_PTY_GRID + r'''
case "$1" in
    search) set -- -R '+/needle' pager-search.txt ;;
    next) set -- -R "$(printf '+/needle\nn')" pager-search.txt ;;
    *) set -- pager.txt ;;
esac
printf '\033[?25l'
exec /usr/bin/env -i TERM=xterm-256color LC_ALL=en_US.UTF-8 LESSHISTFILE=- LESSSECURE=1 \
    /usr/bin/less -N -PsPager "$@"
'''
GRID_FRAME_START = WAIT_FOR_PTY_GRID + r'''
/bin/stty -icanon -echo -opost || exit 1
/bin/cat "$1.bin" || exit 1
shift 2
'''
GRID_FRAME = GRID_FRAME_START + r'''
for frame in "$@"; do
    # Let the previous frame render before sending the next update.
    /bin/sleep 0.18
    /bin/cat "$frame.bin" || exit 1
done
exec /bin/sleep 20
'''
VIM_RETURN = GRID_FRAME_START + r'''
/bin/sleep 0.18
"$@" -c 'redraw!' -c 'sleep 180m' -c 'qa!' || exit 1
printf 'ready'
exec /bin/sleep 20
'''
INPUT_FRAME_START = GRID_FRAME_START + r'''
: > "$1" || exit 1
'''
FONT_ZOOM_PTY = "initial_grid=$2\n" + INPUT_FRAME_START + r'''
while :; do
    size=$(/bin/stty size) || exit 1
    case "$size" in
        "0 "*|*" 0") ;;
        *) [ "$size" = "$initial_grid" ] || break ;;
    esac
    /bin/sleep 0.01
done
set -- $size
printf '\033[6;1H\033[38;2;106;201;170mPTY grid: %s rows, %s columns ┌─┐\033[0m' "$1" "$2"
exec /bin/sleep 20
'''
RESIZE_FRAME = "initial_grid=${2/ /;}\n" + GRID_FRAME_START + r'''
prefix=$(printf '\033[48;')
printf '\033[?2048h'
IFS= read -r -d t -t 5 report || exit 1
[[ $report == "$prefix$initial_grid;"* ]] || exit 1
: > "$1" || exit 1
# The terminal sends this report after updating its grid and reflowing the screen.
while IFS= read -r -d t -t 5 report; do
    [[ $report == "$prefix$2;"* ]] || continue
    printf '\033[?2048l'
    if [ -n "$3" ]; then
        printf '\033[48;2;%smX\033[0m' "$3"
    fi
    exec /bin/sleep 20
done
exit 1
'''
SCROLLBACK = INPUT_FRAME_START + r'''
if /bin/dd bs=1 count=1 of=/dev/null 2>/dev/null; then
    printf '\033]4;42;#a94376\007\r\n\033[1mNew output, row 49\033[0m'
fi
exec /bin/sleep 20
'''
ZSH = r'''stty -echo
printf '\033[2J\033[H\033[1;32malex\033[0m files %%\r\n'
whence -v printf
exec /bin/sleep 20
'''


def alternate_screen_frames():
    rows = "".join(
        f"\x1b[38;2;{120 + line * 10};154;227m {line:02d}  café 日本語\x1b[0m\r\n"
        for line in range(1, 9)
    )
    return {
        "alternate-screen-primary": CLEAR_FRAME + (
            "\x1b[48;2;53;73;104m Shell before full-screen program\x1b[K\x1b[0m"
            "\x1b[3;1H\x1b[38;2;120;208;166;48;2;34;61;53m$ echo "
            f"\x1b[{WINDOW_COLUMNS}G>\x1b[2 q\x1b[?25h"
        ).encode(),
        "alternate-screen": (
            "\x1b[?1049h\x1b[0m\x1b[H\x1b[48;2;45;68;94m Full-screen header\x1b[K\x1b[0m"
            "\x1b[8;1H\x1b[48;2;82;53;78m [q] Return to shell\x1b[K\x1b[0m"
            "\x1b[2;6r\x1b[2;1H" + rows + "\x1b[r\x1b[8;38H\x1b[38;2;247;165;128m"
        ).encode(),
        "alternate-screen-return": b"\x1b[?1049lready",
        "alternate-screen-reenter": b"\x1b[?1049h\x1b[0m\x1b[HSecond full-screen session",
    }


def prepare_resize_fixtures(work):
    full_line = ("Full line before widening " + "1234567890" * WINDOW_COLUMNS)[:WINDOW_COLUMNS]
    frames = {
        "resize-cursor-in-blanks": b"shell % \r\nabc\x1b[1;56H",
        "resize-cursor-near-bottom": (
            b"line 1 before resize\r\n\x1b[12;1Hbottom "
            b"\x1b[33mline that should remain visible after resize\x1b[0m"
        ),
        "resize-pending-wrap": full_line.encode(),
        "resize-prompt-last": (
            b"Previous command output\r\n\x1b]133;A;redraw=last\x07bash$ \x1b]133;B\x07"
            b"printf '%s\\n' 'a long command waiting for redraw'"
        ),
    }
    for name, frame in frames.items():
        (work / f"{name}.bin").write_bytes(CLEAR_FRAME + frame)
    (work / "resize.sh").write_text(RESIZE_FRAME)


def kitty_file_frames(work):
    first = work / "kitty-first.png"
    replacement = work / "kitty-replacement.png"
    for path, colors in ((first, ((245, 142, 96, 255), (138, 83, 208, 120))),
                         (replacement, ((65, 208, 154, 255), (69, 108, 216, 104)))):
        picture = Image.new("RGBA", (4, 4))
        picture.putdata([colors[(x + y) % 2] for y in range(picture.height) for x in range(picture.width)])
        picture.save(path)

    def transfer(path, action, layout=""):
        header = f"\x1b_Ga={action},t=f,f=100,i=811,q=2{layout};"
        return header.encode() + base64.b64encode(os.fsencode(path)) + b"\x1b\\"

    # The first placement overlaps styled cells, and both use the same image ID.
    initial = (
        b"Kitty PNG reload\x1b[3;4H\x1b[48;2;60;74;94m        \x1b[0m\x1b[3;4H"
        + transfer(first, "T", ",c=8,r=2,C=1,p=1")
        + b"\x1b[6;21H\x1b_Ga=p,i=811,p=2,c=8,r=2,C=1,q=2;\x1b\\"
    )
    # Replacing the image clears its placements. Place the new pixels on the
    # styled cells again and in a new location, leaving the old second slot empty.
    updated = (
        transfer(replacement, "t")
        + b"\x1b[3;4H\x1b_Ga=p,i=811,p=1,c=8,r=2,C=1,q=2;\x1b\\"
        + b"\x1b[9;12H\x1b_Ga=p,i=811,p=2,c=8,r=2,C=1,q=2;\x1b\\"
    )
    return initial, updated


def prepare_fixtures(work):
    work.mkdir()
    files = work / "files"
    files.mkdir()
    (files / "subdir").mkdir()
    executable = files / "execute"
    executable.touch()
    executable.chmod(0o755)
    source = (
        "from pathlib import Path\n\n"
        "# A compact terminal fixture.\n"
        "def read(input_path: Path) -> str:\n"
    )
    (files / "terminal.py").write_text(source + '    return input_path.read_text(encoding="utf-8")\n')
    (work / "patch.py").write_text(source + "    return input_path.read_bytes()\n")
    (work / "zsh-fixture.sh").write_text(ZSH)
    (work / "pager.txt").write_text(
        "".join(f"Section {section:02d}   Terminal pager fixture\n" for section in range(1, 31))
    )
    (work / "pager.sh").write_text(LESS)
    (work / "vim-return.sh").write_text(VIM_RETURN)
    write_pager_fixture(work / "pager-search.txt")
    for name, payload in (("text", TEXT), ("ansi", ANSI), ("unicode", UNICODE)):
        (work / f"{name}.bin").write_bytes(("\x1b[2J\x1b[H" + payload).encode("utf-8"))
    (work / "grid-frame.sh").write_text(GRID_FRAME)
    (work / "grapheme-sequences.bin").write_bytes(CLEAR_FRAME + grapheme_sequences(WINDOW_COLUMNS))
    (work / "font-zoom.bin").write_bytes(CLEAR_FRAME + font_zoom_frame())
    (work / "colored-line-erase.bin").write_bytes(CLEAR_FRAME + colored_line_erase(WINDOW_ROWS))
    (work / "wide-edit-before.bin").write_bytes(CLEAR_FRAME + wrapped_wide_glyphs(WINDOW_COLUMNS))
    (work / "wide-edit.bin").write_bytes(wrapped_wide_edits())
    (work / "terminal-colors.bin").write_bytes(CLEAR_FRAME + TERMINAL_COLOR_SCREEN)
    overrides = b""
    for name, update in terminal_color_updates().items():
        overrides += update
        (work / f"terminal-colors-{name}.bin").write_bytes(overrides)
    (work / "terminal-colors-reset.bin").write_bytes(TERMINAL_COLOR_RESET)
    (work / "terminal-colors-reverse.bin").write_bytes(overrides + b"\x1b[?5h")
    for name, payload in alternate_screen_frames().items():
        (work / f"{name}.bin").write_bytes(payload)

    width, height = 32, 24
    pixels = bytes(
        channel
        for y in range(height)
        for x in range(width)
        for channel in (y * 8, x * 7, (y * 6) ^ (x * 7), x * 29 % 256)
    )
    header = (
        "\x1b[2J\x1b[H\x1b[?25lKitty graphics\r\n\x1b[3;4H"
        f"\x1b_Ga=T,f=32,s={width},v={height},q=2;"
    )
    (work / "kitty.bin").write_bytes(header.encode() + base64.b64encode(pixels) + b"\x1b\\")
    for name, payload in (KITTY_FIXTURES | KITTY_GRID_FIXTURES).items():
        (work / f"{name}.bin").write_bytes(CLEAR_FRAME + payload())
    initial, pending, complete = kitty_chunked_frames(work)
    (work / "kitty-chunked-initial.bin").write_bytes(CLEAR_FRAME + initial)
    (work / "kitty-chunked.bin").write_bytes(pending)
    (work / "kitty-chunked-complete.bin").write_bytes(complete)
    initial, replacement = kitty_file_frames(work)
    (work / "kitty-file.bin").write_bytes(CLEAR_FRAME + initial)
    (work / "kitty-file-replace.bin").write_bytes(replacement)
    prepare_raster_effects(work)


def terminal_command(script):
    return ("-e", "/bin/sh", "-c", f"stty -echo; {script}; exec /bin/sleep 20")


def fixture_args(work):
    kitty = ("-e", "/bin/sh", "-c", "/bin/cat kitty.bin; exec /bin/sleep 20")
    kitty_commands = {name: terminal_command(f"/bin/cat {name}.bin") for name in KITTY_FIXTURES}
    vim_command = (
        "/usr/bin/vim", "-Nu", "NONE", "-n", "-i", "NONE",
        "--cmd", "set shortmess+=F",
        "-c", "set number laststatus=2 noshowmode noruler",
        "-c", "syntax on", "files/terminal.py",
    )
    vim = ("-e", *vim_command)
    cursor = terminal_command(CURSOR)
    pager = ("-e", "/bin/sh", "pager.sh")
    grid_frame = ("-e", "/bin/sh", "grid-frame.sh")
    grid_size = f"{WINDOW_ROWS} {WINDOW_COLUMNS}"
    kitty_chunked = (*grid_frame, "kitty-chunked-initial", grid_size)
    kitty_pending = (*kitty_chunked, "kitty-chunked")
    kitty_file = (*grid_frame, "kitty-file", grid_size)
    kitty_file_replace = (*kitty_file, "kitty-file-replace")
    terminal_colors = (f"--palette=1={bytes(TERMINAL_COLOR_PALETTE).hex()}",
                       *grid_frame, "terminal-colors", grid_size)
    primary_screen = (*grid_frame, "alternate-screen-primary", grid_size)
    alternate_screen = (*primary_screen, "alternate-screen")
    restored_screen = (*alternate_screen, "alternate-screen-return")
    text = terminal_command("/bin/cat text.bin")
    ansi = terminal_command("/bin/cat ansi.bin")
    ansi_without_cursor = terminal_command(r'/bin/cat ansi.bin; printf "\033[?25l"')
    unicode = terminal_command("/bin/cat unicode.bin")
    wallpaper = f"--background-image={work / 'wallpaper.png'}"
    repeated_wallpaper = (
        wallpaper, *WALLPAPER_OPTIONS["wallpaper-repeat"], "--background-opacity=0.72",
    )
    shader = shader_fixture_options(work)
    linear_blending = "--alpha-blending=linear-corrected"
    return {
        "blank": terminal_command(CLEAR),
        "text": text,
        "text-balanced": (
            "--window-padding-x=0", "--window-padding-y=18", "--window-padding-balance=equal", *text,
        ),
        "ansi": ansi,
        "ansi-translucent": (*TRANSLUCENT_WINDOW, "--background-opacity-cells=true", *ansi),
        "unicode": unicode,
        "unicode-translucent": (*TRANSLUCENT_WINDOW, *unicode),
        "grapheme-sequences": (*grid_frame, "grapheme-sequences", grid_size),
        "font-zoom": (*grid_frame, "font-zoom", grid_size),
        "colored-line-erase": (*grid_frame, "colored-line-erase", grid_size),
        "wide-edit-before": (*grid_frame, "wide-edit-before", grid_size),
        "wide-edit": (*grid_frame, "wide-edit-before", grid_size, "wide-edit"),
        "terminal-colors": terminal_colors,
        "terminal-colors-palette": (*terminal_colors, "terminal-colors-palette"),
        "terminal-colors-foreground": (*terminal_colors, "terminal-colors-foreground"),
        "terminal-colors-background": (*terminal_colors, "terminal-colors-background"),
        "terminal-colors-cursor": (*terminal_colors, "terminal-colors-cursor"),
        "terminal-colors-reset": (*terminal_colors, "terminal-colors-cursor", "terminal-colors-reset"),
        "terminal-colors-reverse": (*terminal_colors, "terminal-colors-reverse"),
        "terminal-colors-translucent": (
            "--background-opacity=0.5", "--background-opacity-cells=true",
            *terminal_colors, "terminal-colors-cursor",
        ),
        "alternate-screen-primary": primary_screen,
        "alternate-screen": alternate_screen,
        "alternate-screen-return": restored_screen,
        "alternate-screen-reenter": (*restored_screen, "alternate-screen-reenter"),
        "kitty": kitty,
        "kitty-translucent": (*TRANSLUCENT_WINDOW, *kitty),
        **kitty_commands,
        **{name: (*grid_frame, name, grid_size) for name in KITTY_GRID_FIXTURES},
        "kitty-layers-translucent": (*TRANSLUCENT_WINDOW, *kitty_commands["kitty-layers"]),
        "kitty-chunked-initial": kitty_chunked,
        "kitty-chunked": kitty_pending,
        "kitty-chunked-complete": (*kitty_pending, "kitty-chunked-complete"),
        "kitty-file": kitty_file,
        "kitty-file-replace": kitty_file_replace,
        "kitty-file-translucent": ("--background-opacity=0.5", *kitty_file_replace),
        "kitty-file-translucent-srgb": (
            "--background-opacity=0.5", "--window-colorspace=srgb", *kitty_file_replace,
        ),
        "wallpaper-stretch": (wallpaper, *WALLPAPER_OPTIONS["wallpaper-stretch"], *ansi_without_cursor),
        "wallpaper-repeat": (*repeated_wallpaper, *ansi_without_cursor),
        "shader-chain": (*shader, *ansi_without_cursor),
        "shader-chain-linear": (*shader, linear_blending, *ansi_without_cursor),
        "shader-wallpaper": (*repeated_wallpaper, *shader, linear_blending, *ansi_without_cursor),
        "vim": vim,
        "vim-return": ("-e", "/bin/sh", "vim-return.sh", "alternate-screen-primary", grid_size, *vim_command),
        "vim-default": (*DEFAULT_WINDOW, *vim),
        # Recreate the reference's saved content size with explicit geometry.
        "vim-saved": (
            "--window-width=75", "--window-height=20", "--window-padding-x=2,3",
            "--window-padding-y=2,7", *vim,
        ),
        "pager": (*pager, "open", grid_size),
        "pager-default": (*DEFAULT_WINDOW, *pager),
        "pager-search": (*pager, "search", grid_size),
        "pager-search-next": (*pager, "next", grid_size),
        "cursor": cursor,
        "cursor-srgb": ("--window-colorspace=srgb", "--alpha-blending=linear-corrected", *cursor),
        "ls": terminal_command(f"{CLEAR_AND_HIDE_CURSOR}; /bin/ls -G -C files"),
        "git": terminal_command(
            f"{CLEAR_AND_HIDE_CURSOR}; GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null "
            "git --no-pager diff --no-index --color=always files/terminal.py patch.py"
        ),
        "zsh": ("-e", "/bin/zsh", "-f", work / "zsh-fixture.sh"),
    }


def prepare_tmux_copy_history(work):
    lines = []
    for i in range(1, 37):
        label = "history in right pane"
        if i == 8:
            label = f"{TMUX_COPY_MATCH} café 🚀"
        elif i in (18, 28):
            label = "needle: café 🚀"
        lines.append(f"\x1b[38;2;{50 + i * 3};175;215m{i:02d}\x1b[0m {label}\n")
    (work / "tmux-copy-history.txt").write_text("".join(lines), encoding="utf-8")


def prepare_scrollback_fixture(work):
    rows = []
    for row in range(1, 49):
        label = "needle" if row in (5, 38, 44) else "normal"
        background = "\x1b[48;5;42m" if row < 48 else "\x1b[48;2;120;200;110m"
        rows.append(f"{background}  \x1b[0m Output {row:02d}  {label} · {'█' * (row % 13)}")
    (work / "scrollback.bin").write_bytes(CLEAR_FRAME + b"\x1b[?25l" + "\r\n".join(rows).encode())
    (work / "scrollback.sh").write_text(SCROLLBACK)


def prepare_selection_fixtures(work):
    frame = CLEAR_FRAME + b"\x1b[?25l" + wide_selection_frame().removesuffix(b"\n").replace(b"\n", b"\r\n")
    wrap = "wide at the right edge".ljust(WINDOW_COLUMNS - 2, "·")
    wrap = f"\x1b[7;1H{wrap}\x1b[3;96m界\x1b[0m next e\u0301 sample"
    (work / "selection-wide.bin").write_bytes(frame)
    (work / "selection-wrap.bin").write_bytes(frame + wrap.encode())
    (work / "selection.sh").write_text(INPUT_FRAME_START + "exec /bin/sleep 20\n")


def prepare_config_reload(work, fixture, frame, configs):
    (work / f"{fixture}.bin").write_bytes(CLEAR_FRAME + frame)
    (work / "reload.sh").write_text(INPUT_FRAME_START + "exec /bin/sleep 20\n")
    for step, settings in enumerate(configs[1:], start=1):
        (work / f"{fixture}.conf.{step}").write_text(settings)


def prepare_wallpaper_reload(work):
    marker = ";".join(map(str, WALLPAPER_RELOAD_MARKER))
    frame = (
        f"\x1b[48;2;{marker}m  Text over the wallpaper  \x1b[0m\r\n"
        "\x1b[38;2;235;174;114mTerminal text that stays visible\x1b[0m"
    )
    prepare_config_reload(work, "wallpaper-reload", frame.encode(), wallpaper_reload_configs(work))


def prepare_shader_reload(work):
    configs = shader_reload_configs(work)
    invalid = work / "invalid.glsl"
    invalid.write_text("void mainImage(out vec4 fragColor, in vec2 uv) { fragColor = missing_color; }\n")
    recovery = configs[SHADER_RELOAD_STAGES.index("-replace")]
    prepare_config_reload(work, "shader-reload", shader_reload_frame(),
                          (*configs, f"custom-shader = {invalid}\n", recovery))


def prepare_terminal_color_reload(work):
    # A second palette entry changes on reload even while the app's OSC overrides remain active.
    initial = (CLEAR_FRAME + TERMINAL_COLOR_SCREEN
               + b"\x1b[7;1H\x1b[42m    \x1b[0m Untouched palette entry\x1b[5;5H")
    (work / "terminal-colors-reload-initial.bin").write_bytes(initial)
    (work / "terminal-colors-reload-overrides.bin").write_bytes(initial + b"".join(terminal_color_updates().values()))
    (work / "terminal-colors-reload-reset.bin").write_bytes(TERMINAL_COLOR_RESET)
    (work / "terminal-colors-reload.sh").write_text(INPUT_FRAME_START + r'''
if /bin/dd bs=1 count=1 of=/dev/null 2>/dev/null; then
    /bin/cat terminal-colors-reload-reset.bin || exit 1
fi
exec /bin/sleep 20
''')
    original = ((228, 229, 233), (22, 24, 32), (255, 238, 170), TERMINAL_COLOR_PALETTE)
    (work / "terminal-colors-reload.conf.0").write_text(terminal_color_config(original) + "palette = 2=5484ab\n")
    (work / "terminal-colors-reload.conf.1").write_text(
        terminal_color_config(TERMINAL_COLOR_CONFIGURED) + "palette = 2=6db4cb\n",
    )


def build_probe_input(output):
    source = Path(__file__).with_name("macos_probe_input.m")
    library = output / "macos-probe-input.dylib"
    subprocess.run(["/usr/bin/xcrun", "clang", "-fobjc-arc", "-dynamiclib", "-framework", "AppKit",
                    source, "-o", library], check=True, timeout=30)
    return library


def capture_with_input(witty, args, prefix, settle, library, script, frame, *, keys=(), drag=(),
                       option_drag=False, resize=(), script_args=(), reload_config=None):
    ready = prefix.with_suffix(".ready")
    env = {
        "DYLD_INSERT_LIBRARIES": str(library),
        "WITTY_VIEWPORT_KEYS": ",".join(keys),
        "WITTY_VIEWPORT_DRAG": ",".join(map(str, drag)),
        "WITTY_VIEWPORT_DRAG_OPTION": "1" if option_drag else "",
        "WITTY_VIEWPORT_RESIZE": "x".join(map(str, resize)),
        "WITTY_VIEWPORT_READY": str(ready),
        "WITTY_VIEWPORT_RELOAD_CONFIG": str(reload_config) if reload_config else "",
    }
    command = (*args, "-e", "/bin/bash", script, frame, f"{WINDOW_ROWS} {WINDOW_COLUMNS}", ready, *script_args)
    capture_witty(witty, command, prefix, settle + 2, env=env)
    log = prefix.with_suffix(".log")
    if "macOS render probe dispatched input" not in log.read_text():
        raise RuntimeError(f"Probe input was not dispatched. Use a standalone Witty build and check {log}")


def capture_config_reload(witty, options, work, prefix, settle, fixture, step, library):
    config = work / f"{fixture}.conf"
    config.write_text("")
    args = (*options, f"--config-file={config}", "--keybind=f7=reload_config",
            "--app-notifications=no-config-reload")
    if fixture == "shader-reload":
        args = (*args, "--custom-shader-animation=false")
    if step == 0:
        capture_witty(witty, (*args, "-e", "/bin/sh", "grid-frame.sh", fixture,
                              f"{WINDOW_ROWS} {WINDOW_COLUMNS}"), prefix, settle)
        return
    capture_with_input(witty, args, prefix, settle + step * 0.45, library, "reload.sh", fixture,
                       keys=("f7",) * step, reload_config=config)


def capture_terminal_color_reload(witty, options, work, prefix, settle, name, library):
    frame, keys, translucent = TERMINAL_COLOR_RELOAD_CASES[name]
    config = work / "terminal-colors-reload.conf"
    shutil.copyfile(work / "terminal-colors-reload.conf.0", config)
    colors = ("--foreground=", "--background=", "--cursor-color=")
    args = (*(option for option in options if not option.startswith(colors)),
            f"--config-file={config}", "--keybind=f7=reload_config", "--app-notifications=no-config-reload")
    if translucent:
        args = (*args, "--background-opacity=0.5", "--background-opacity-cells=true")
    frame = f"terminal-colors-reload-{frame}"
    if not keys:
        capture_witty(witty, (*args, "-e", "/bin/sh", "grid-frame.sh", frame,
                              f"{WINDOW_ROWS} {WINDOW_COLUMNS}"), prefix, settle)
        return
    capture_with_input(witty, args, prefix, settle, library, "terminal-colors-reload.sh", frame,
                       keys=keys, reload_config=config)


def capture_scrollback(witty, options, prefix, settle, name, library):
    output_option = SCROLLBACK_OUTPUT_OPTIONS.get(name)
    args = [
        *options, "--palette=42=176879", "--search-background=ffe082",
        "--search-selected-background=f2a57e", "--keybind=f7=search:needle",
        "--keybind=f8=navigate_search:next", "--keybind=f9=navigate_search:previous",
        "--keybind=f10=scroll_page_up",
    ]
    if output_option:
        args.append(output_option)
    capture_with_input(witty, args, prefix, settle, library, "scrollback.sh", "scrollback",
                       keys=SCROLLBACK_KEYS[name])


def capture_font_zoom(witty, options, prefix, settle, name, library):
    args = (
        *options, "--keybind=f7=increase_font_size:3", "--keybind=f8=decrease_font_size:3",
        "--keybind=f9=reset_font_size", "--keybind=f10=set_font_size:14.5",
    )
    script = "font-zoom-pty.sh" if name == "font-zoom-pty" else "font-zoom.sh"
    capture_with_input(witty, args, prefix, settle, library, script, "font-zoom", keys=FONT_ZOOM_KEYS[name])


def capture_resize(witty, options, prefix, settle, name, library):
    size, grid = WINDOW_RESIZES[name]
    color = ";".join(map(str, RESIZE_WRAP_COLOR)) if name != "resize-prompt-last" else ""
    capture_with_input(witty, (*options, "--resize-overlay=never"), prefix, settle, library, "resize.sh",
                       name, resize=size, script_args=(grid, color))


def capture_selection(witty, options, prefix, settle, name, library):
    args = [
        *options, "--window-padding-x=0", "--window-padding-y=0", "--window-padding-balance=false",
        "--copy-on-select=false", "--selection-foreground=fef1d4", "--selection-background=17516b",
    ]
    if name == "selection-wide-translucent":
        args.extend(("--background-opacity=0.55", "--background-opacity-cells=true"))
    frame = "selection-wrap" if name == "selection-wrap-backward" else "selection-wide"
    x0, y0, x1, y1 = SELECTION_DRAGS[name]
    drag = (x0 / WINDOW_COLUMNS, y0 / WINDOW_ROWS, x1 / WINDOW_COLUMNS, y1 / WINDOW_ROWS)
    capture_with_input(witty, args, prefix, settle, library, "selection.sh", frame, drag=drag,
                       option_drag=name == "selection-rectangle")


def start_tmux_copy_fixture(server, work, *, select):
    command = ["/usr/bin/env", "-u", "TMUX", "-u", "TMUX_PANE", *server]
    history = shlex.quote(str(work / "tmux-copy-history.txt"))
    right = rf"printf '\033[?25l'; /bin/cat {history}; exec /bin/sleep 60"
    subprocess.run(
        tmux_session_command(command, work, WINDOW_COLUMNS, WINDOW_ROWS, right=right),
        check=True, timeout=5,
    )

    def tmux(*args):
        return subprocess.check_output([*command, *args], encoding="utf-8", timeout=5)

    # Keep the detached grid when the client attaches and suppress the focus-dependent cursor.
    tmux("resize-window", "-t", "parity:", "-x", str(WINDOW_COLUMNS), "-y", str(WINDOW_ROWS))
    tmux("set-option", "-as", "terminal-overrides", r",xterm-256color:cnorm=\E[?25l:cvvis=\E[?25l")
    tmux("set-option", "-w", "-t", "parity:", "copy-mode-position-format",
         "#[align=right][#{copy_position}/#{copy_position_limit}]#{?search_count, (#{search_count} results),}")

    pane = "parity:.1"
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        captured = tmux("capture-pane", "-p", "-t", pane, "-S", "-")
        if f"08 {TMUX_COPY_MATCH}" in captured and "36 history in right pane" in captured:
            break
        time.sleep(0.025)
    else:
        raise RuntimeError("tmux copy-mode fixture timed out waiting for pane history")

    tmux("copy-mode", "-t", pane)
    tmux("send-keys", "-t", pane, "-X", "history-top")
    tmux("send-keys", "-t", pane, "-X", "search-forward", TMUX_COPY_MATCH)
    if tmux("display-message", "-p", "-t", pane, "#{search_count}").strip() != "1":
        raise RuntimeError("tmux copy mode did not find the history search match")
    if select:
        tmux("send-keys", "-t", pane, "-X", "begin-selection")
        tmux("send-keys", "-t", pane, "-X", "end-of-line")
    state = tmux("display-message", "-p", "-t", pane,
                 "#{pane_mode} #{scroll_position} #{selection_active}").split()
    if len(state) != 3 or state[0] != "copy-mode" or state[1] == "0" or state[2] != str(int(select)):
        raise RuntimeError(f"tmux did not reach the requested copy-mode state ({' '.join(state)})")


def capture_tmux_frame(witty, tmux, options, work, prefix, settle, name):
    with tempfile.TemporaryDirectory(prefix="witty-tmux-", dir="/tmp") as socket_dir:
        server = [tmux, "-S", f"{socket_dir}/server"]
        try:
            if name in TMUX_COPY_FIXTURES:
                start_tmux_copy_fixture(server, work, select=name == "tmux-copy-selection")
                command = [*server, "attach-session", "-t", "parity"]
            else:
                command = tmux_fixture_command(server, work, WINDOW_COLUMNS, WINDOW_ROWS,
                                               switch_pane=name == "tmux-switch-pane")
            args = [
                *options, "--term=xterm-256color", f"--palette=2={bytes(TMUX_ACTIVE).hex()}",
                "-e", "/usr/bin/env", "-u", "TMUX", "-u", "TMUX_PANE", *command,
            ]
            capture_witty(witty, args, prefix, settle)
        finally:
            subprocess.run([*server, "kill-server"], stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=5)


def run(witty, output, settle, references, programs):
    os.environ.pop("GHOSTTY_RESOURCES_DIR", None)
    os.environ.pop("LSCOLORS", None)
    os.environ.update(LC_ALL="en_US.UTF-8", MTL_DEBUG_LAYER="1")
    work = output / "fixtures"
    prepare_fixtures(work)
    tmux = programs.get("tmux")
    if tmux:
        prepare_applications(work, ("tmux",))
    if any(name in references for name in TMUX_COPY_FIXTURES):
        prepare_tmux_copy_history(work)
    scrollback = any(name in SCROLLBACK_KEYS for name in references)
    selection = any(name in SELECTION_DRAGS for name in references)
    font_zoom = any(name in FONT_ZOOM_KEYS for name in references)
    resize = any(name in WINDOW_RESIZES for name in references)
    reload_fixtures = {RELOAD_STEPS[name][0] for name in references if name in RELOAD_STEPS}
    color_reload = any(name in TERMINAL_COLOR_RELOAD_CASES for name in references)
    if scrollback:
        prepare_scrollback_fixture(work)
    if selection:
        prepare_selection_fixtures(work)
    if font_zoom:
        (work / "font-zoom.sh").write_text(INPUT_FRAME_START + "exec /bin/sleep 20\n")
        (work / "font-zoom-pty.sh").write_text(FONT_ZOOM_PTY, encoding="utf-8")
    if resize:
        prepare_resize_fixtures(work)
    if "wallpaper-reload" in reload_fixtures:
        prepare_wallpaper_reload(work)
    if "shader-reload" in reload_fixtures:
        prepare_shader_reload(work)
    if color_reload:
        prepare_terminal_color_reload(work)
    live_input = scrollback or selection or font_zoom or resize or reload_fixtures or color_reload
    probe_input = build_probe_input(output) if live_input else None
    commands = fixture_args(work)
    if "nvim" in programs:
        commands.update(prepare_neovim(work, programs["nvim"]))
    options = [*OPTIONS, f"--working-directory={work}"]
    write_versions(output, witty)
    with (output / "versions.txt").open("a") as versions:
        versions.write(f"macOS {platform.mac_ver()[0]} {platform.machine()}\n")
        versions.write(f"Reference: {REFERENCE.name}\n")
        for name, executable in programs.items():
            flag = "-V" if name == "tmux" else "--version"
            version = subprocess.check_output([executable, flag], text=True, timeout=5).splitlines()[0]
            versions.write(f"{version}\n")
    print(f"Captures and logs: {output}", flush=True)
    matches = True
    with (output / "results.tsv").open("w") as report:
        header = "fixture\twitty_size\tghostty_size\tstatus\twitty_rgba_sha256\tghostty_rgba_sha256"
        print(header, file=report)
        print(header, flush=True)
        for name, reference in references.items():
            prefix = output / f"{name}-witty"
            if name in TMUX_FIXTURES:
                capture_tmux_frame(witty, tmux, options, work, prefix, settle, name)
            elif name in SCROLLBACK_KEYS:
                capture_scrollback(witty, options, prefix, settle, name, probe_input)
            elif name in SELECTION_DRAGS:
                capture_selection(witty, options, prefix, settle, name, probe_input)
            elif name in FONT_ZOOM_KEYS:
                capture_font_zoom(witty, options, prefix, settle, name, probe_input)
            elif name in WINDOW_RESIZES:
                capture_resize(witty, options, prefix, settle, name, probe_input)
            elif name in RELOAD_STEPS:
                fixture, step = RELOAD_STEPS[name]
                capture_config_reload(witty, options, work, prefix, settle, fixture, step, probe_input)
            elif name in TERMINAL_COLOR_RELOAD_CASES:
                capture_terminal_color_reload(witty, options, work, prefix, settle, name, probe_input)
            else:
                capture_witty(witty, [*options, *commands[name]], prefix, settle)
            with Image.open(prefix.with_suffix(".png")) as png:
                actual_size = f"{png.width}x{png.height}"
                digest = hashlib.sha256(png.convert("RGBA").tobytes()).hexdigest()
            expected_size = reference["size"]
            expected_digest = reference["rgba_sha256"]
            if actual_size != expected_size:
                status = "size-mismatch"
            elif digest != expected_digest:
                status = "pixel-mismatch"
            else:
                status = "match"
            row = "\t".join((name, actual_size, expected_size, status, digest, expected_digest))
            print(row, file=report, flush=True)
            print(row, flush=True)
            matches = matches and status == "match"
    return 0 if matches else 1


def main():
    with REFERENCE.open() as reference:
        references = {row["fixture"]: row for row in csv.DictReader(reference, delimiter="\t")}
    parser = argparse.ArgumentParser(description="Compare offscreen macOS Witty captures with Ghostty 1.4.0.")
    parser.add_argument("witty", type=Path, help="path to the Witty executable")
    parser.add_argument("--output", type=Path, help="new directory for screenshots, logs, and the report")
    parser.add_argument("--settle-seconds", type=float, default=1.1)
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--fixture", choices=references.keys(), action="append",
                           help="run a specific fixture, including optional application cases")
    selection.add_argument("--all-fixtures", action="store_true",
                           help="compare every recorded frame, including interactive, tmux and Neovim cases")
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("run on macOS")
    if not math.isfinite(args.settle_seconds) or args.settle_seconds < 0:
        parser.error("--settle-seconds must be finite and nonnegative")
    if not args.witty.is_file() or not os.access(args.witty, os.X_OK):
        parser.error(f"expected an executable file at {args.witty}")
    optional_fixtures = {name for fixtures in OPTIONAL_APPLICATIONS.values() for name in fixtures}
    optional_fixtures.update(SCROLLBACK_KEYS)
    optional_fixtures.update(SELECTION_DRAGS)
    optional_fixtures.update(FONT_ZOOM_KEYS)
    optional_fixtures.update(WINDOW_RESIZES)
    optional_fixtures.update(RELOAD_STEPS)
    optional_fixtures.update(TERMINAL_COLOR_RELOAD_CASES)
    default_fixtures = [name for name in references if name not in optional_fixtures]
    selected = references if args.all_fixtures else {
        name: references[name] for name in args.fixture or default_fixtures
    }
    programs = {}
    for program, fixtures in OPTIONAL_APPLICATIONS.items():
        if not any(name in selected for name in fixtures):
            continue
        executable = shutil.which(program)
        if executable is None:
            parser.error(f"the {program} fixtures require {program} on PATH")
        programs[program] = Path(executable).resolve()
    try:
        return run(args.witty.resolve(), output_directory(args.output), args.settle_seconds, selected, programs)
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"Render comparison failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
