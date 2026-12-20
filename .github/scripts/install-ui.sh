#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
revision=f4e1cfb82d6f304e5b59592506b6f50d58e0083e
modules="${1:-$root/.witty-build/ui-modules}"
destination="$modules/ui"

if [[ -f "$destination/.witty-ui" && $(cat "$destination/.witty-ui") == "$revision" ]]; then
  exit 0
fi

if [[ -e "$destination" && ! -f "$destination/.witty-ui" ]]; then
  printf 'UI cache path already exists: %s\n' "$destination" >&2
  exit 1
fi

mkdir -p "$modules"
temporary=$(mktemp -d "$modules/ui.XXXXXX")
trap 'rm -rf "$temporary"' EXIT
git init --quiet "$temporary"
git -C "$temporary" fetch --quiet --depth 1 "${WITTY_UI_SOURCE:-${WITTY_UI2_SOURCE:-https://github.com/vlang/ui.git}}" "$revision"
git -C "$temporary" -c core.autocrlf=false checkout --quiet --detach FETCH_HEAD
printf '%s\n' "$revision" > "$temporary/.witty-ui"
if [[ -f "$destination/.witty-ui" ]]; then
  rm -rf "$destination"
fi
mv "$temporary" "$destination"
