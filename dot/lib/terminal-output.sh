#!/usr/bin/env bash
# Terminal output helpers for dot: colored glyphs on interactive terminals,
# plain ASCII labels when piped or when NO_COLOR is set (https://no-color.org/).

use_color() { [[ -z "${NO_COLOR:-}" && -t "${1:-1}" ]]; }

_dot_emit() {
  local fd="$1" pfx="$3"
  if use_color "$fd"; then printf -v pfx '%b' "$2"; fi
  printf '%s%s\n' "$pfx" "$4" >&"$fd"
}

print_header() {
  if use_color; then printf '\n\033[1;34m==>\033[0m \033[1m%s\033[0m\n' "$1"
  else printf '%s\n' "$1"; fi
}
print_step() { _dot_emit 1 '\033[1;34m==>\033[0m ' '[step] ' "$1"; }
print_ok()   { _dot_emit 1 '\033[0;32m✓\033[0m  '   '[ok]   ' "$1"; }
print_warn() { _dot_emit 1 '\033[0;33m⚠\033[0m  '   '[warn] ' "$1"; }
print_fail() { _dot_emit 1 '\033[0;31m✗\033[0m  '   '[fail] ' "$1"; }
print_info() { _dot_emit 1 '\033[0;36mℹ\033[0m  '   '[info] ' "$1"; }
print_skip() { _dot_emit 1 '\033[2m•\033[0m  '      '[skip] ' "$1"; }
print_plan() { _dot_emit 1 '\033[0;36m→\033[0m  '   '[plan] ' "$1"; }
print_err() {
  local message
  for message in "$@"; do _dot_emit 2 '\033[0;31m✗\033[0m  ' '' "$message"; done
}

# Default-no interactive confirmation prompt. Fails on non-TTY or EOF.
confirm() {
  local reply=""
  [[ -t 0 && -t 1 ]] || return 1
  printf '%s [y/N] ' "$1"
  read -r reply || { printf '\n' >&2; return 1; }
  case "$reply" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}
