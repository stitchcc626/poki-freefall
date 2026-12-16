#!/usr/bin/env bash
# Local-build shim for Xcode's metal/metallib tools (no Metal toolchain on Linux). Creates empty outputs.
prev=""
for a in "$@"; do
  case "$prev" in
    -o|-MF|-serialize-diagnostics|-fmodule-map-file) mkdir -p "$(dirname "$a")" 2>/dev/null; : > "$a" ;;
  esac
  case "$a" in
    -o?*) f="${a#-o}"; mkdir -p "$(dirname "$f")" 2>/dev/null; : > "$f" ;;
  esac
  prev="$a"
done
exit 0
