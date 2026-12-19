#!/usr/bin/env bash
set -euo pipefail

# Build upstream V at a pinned commit, using its own bootstrap for vc and
# TinyCC. The pin keeps CI reproducible: V master changes semantics often
# (e.g. implicit slice clones). Bump it after a green run with
# WITTY_V_REF=master (the CI workflow's `v_ref` input).
v_ref=${WITTY_V_REF:-e83d5a08c41121a418b345bf2a88f47d84eef025}
temp_root="$RUNNER_TEMP"
if [[ "$RUNNER_OS" == Windows ]]; then
  temp_root=$(cygpath -u "$temp_root")
fi
v_root=$(mktemp -d "$temp_root/v.XXXXXX")

# V's build fetches the latest vlang/vc, whose compiler can reject older V sources. Give a
# checkout the vc snapshot of its era: `vc` clones a local mirror that holds only that
# commit, so the build's `git pull` in it changes nothing.
pin_vc() {
  local mirror
  mirror=$(mktemp -d "$temp_root/vc-mirror.XXXXXX")
  git init --quiet --bare "$mirror"
  git -C "$mirror" fetch --quiet --depth 1 https://github.com/vlang/vc "${2}:refs/heads/master"
  git clone --quiet --branch master "file://$mirror" "$1/vc"
}
git init --quiet "$v_root"
git -C "$v_root" remote add origin https://github.com/vlang/v.git
git -C "$v_root" fetch --quiet --depth 1 origin "$v_ref"
git -C "$v_root" checkout --quiet --detach FETCH_HEAD
git -C "$v_root" log -1 --format='V source %H'

"$(dirname "${BASH_SOURCE[0]}")/patch-v.sh" "$v_root" "$RUNNER_OS"
pin_vc "$v_root" "${WITTY_VC_REF:-dcf7c6cafab57381d087aa7d63de2e22e229cf6f}"

unset VEXE
if [[ "$RUNNER_OS" == Windows ]]; then
  # V_BOOTSTRAP_CC selects makev.bat's compiler: gcc (MinGW) or clang (LLVM MinGW).
  (cd "$v_root" && cmd.exe //d //c "makev.bat -${V_BOOTSTRAP_CC:-gcc}")
  v_root=$(cygpath -am "$v_root")
  v_exe="$v_root/v.exe"
else
  make -C "$v_root" CC=clang VFLAGS='-cc clang'
  v_exe="$v_root/v"
fi

"$v_exe" version
echo "VEXE=$v_exe" >> "$GITHUB_ENV"

# v.mod selects FastC for native macOS debug and Linux executables. Witty needs FastC
# fixes newer than the pinned V, while the UI still needs the pinned gg. Build FastC
# from a newer V with the pinned, patched graphics and font libraries.
fastc_ref=${WITTY_FASTC_REF:-10509e3c67c8087a491a1d6ed6ab5476e9cf27f6}
if [[ "$RUNNER_OS" != Windows && "$fastc_ref" != none ]]; then
  fastc_root=$(mktemp -d "$temp_root/vfastc.XXXXXX")
  git init --quiet "$fastc_root"
  git -C "$fastc_root" remote add origin https://github.com/vlang/v.git
  git -C "$fastc_root" fetch --quiet --depth 1 origin "$fastc_ref"
  git -C "$fastc_root" checkout --quiet --detach FETCH_HEAD
  git -C "$fastc_root" log -1 --format='FastC source %H'
  pin_vc "$fastc_root" "${WITTY_FASTC_VC_REF:-9002ea40aa64d6f2f1b110f4a37c61d433e571b7}"
  for library in vlib/gg vlib/sokol vlib/fontstash thirdparty/fontstash thirdparty/sokol; do
    rm -rf "${fastc_root:?}/$library"
    cp -R "$v_root/$library" "$fastc_root/$library"
  done
  make -C "$fastc_root" CC=clang VFLAGS='-cc clang'
  # An optimized compiler with every backend generates C faster than the plain build, which
  # would also build its full FastC compiler on first use, inside the first timed build.
  (cd "$fastc_root" && ./v -prod -no-prod-options -cflags -O2 -all-backends -o vfast cmd/v)
  "$fastc_root/vfast" version
  echo "FASTC=$fastc_root/vfast" >> "$GITHUB_ENV"
fi
echo "$v_root" >> "$GITHUB_PATH"
