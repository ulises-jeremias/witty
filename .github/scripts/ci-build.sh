#!/usr/bin/env bash
set -euo pipefail

if [[ -n "${RELEASE_TAG:-}" ]]; then
  # Optimized FastC panics on terminal input on both Linux architectures.
  if [[ "${RUNNER_OS:-$(uname -s)}" == Linux ]]; then
    export WITTY_BACKEND=c
  fi
  set -- "$@" "-Dversion-string=${RELEASE_TAG#v}" -Doptimize=ReleaseFast -Dstrip=true
fi

# On Linux the build tool compiles with V's bundled TinyCC; it is short-lived, so it runs
# without the garbage collector, which TinyCC does not compile.
tool_cc=()
v_root=$(dirname "$(readlink -f "$(command -v v)")")
if [[ "$(uname -s)" == Linux && -x "$v_root/thirdparty/tcc/tcc.exe" ]]; then
  tool_cc=(-cc tcc -gc none)
fi

v -b c ${tool_cc[@]+"${tool_cc[@]}"} -path "$PWD|@vlib|@vmodules" run tools/build "$@" --prefix "$RUNNER_TEMP/witty"
