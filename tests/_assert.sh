#!/usr/bin/env bash
# Shared assert helper for code-reviewer bash tests.
PASS=0; FAIL=0
assert() {  # <label> <condition-string>
  if eval "$2"; then echo "  PASS  $1"; PASS=$((PASS+1))
  else echo "  FAIL  $1 (cond: $2)"; FAIL=$((FAIL+1)); fi
}
finish() { echo ""; echo "Passed: $PASS  Failed: $FAIL"; [ "$FAIL" -eq 0 ]; }

# mise looks for its tools under $HOME, so a test that moves HOME would download python3 again.
case "$OSTYPE" in
  darwin*) user_cache_dir="$HOME/Library/Caches" ;;
  *) user_cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}" ;;
esac
export MISE_DATA_DIR="${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}"
export MISE_CONFIG_DIR="${MISE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mise}"
export MISE_CACHE_DIR="${MISE_CACHE_DIR:-$user_cache_dir/mise}"
