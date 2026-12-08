#!/usr/bin/env bash
# Terminal output helpers for dot: colored glyphs on interactive terminals,
# plain ASCII labels when piped or when NO_COLOR is set (https://no-color.org/).

_dot_emit() {
  local fd="$1" tty_pfx="$2" plain_pfx="$3" msg="$4"
  if [[ -z "${NO_COLOR:-}" ]] && { { [[ "$fd" == 1 && -t 1 ]]; } || { [[ "$fd" == 2 && -t 2 ]]; }; }; then
    if [[ "$fd" == 2 ]]; then printf '%b%s\n' "$tty_pfx" "$msg" >&2
    else printf '%b%s\n' "$tty_pfx" "$msg"; fi
  else
    if [[ "$fd" == 2 ]]; then printf '%s%s\n' "$plain_pfx" "$msg" >&2
    else printf '%s%s\n' "$plain_pfx" "$msg"; fi
  fi
}

print_header() {
  if [[ -z "${NO_COLOR:-}" && -t 1 ]]; then
    printf '\n\033[1;34m==>\033[0m \033[1m%s\033[0m\n' "$1"
  else
    printf '%s\n' "$1"
  fi
}
print_step() { _dot_emit 1 '\033[1;34m==>\033[0m ' '[step] ' "$1"; }
print_ok()   { _dot_emit 1 '\033[0;32m✓\033[0m  '   '[ok]   ' "$1"; }
print_warn() { _dot_emit 1 '\033[0;33m⚠\033[0m  '   '[warn] ' "$1"; }
print_fail() { _dot_emit 1 '\033[0;31m✗\033[0m  '   '[fail] ' "$1"; }
print_info() { _dot_emit 1 '\033[0;36mℹ\033[0m  '   '[info] ' "$1"; }
print_skip() { _dot_emit 1 '\033[2m•\033[0m  '      '[skip] ' "$1"; }
print_plan() { _dot_emit 1 '\033[0;36m→\033[0m  '   '[plan] ' "$1"; }
print_err()  { _dot_emit 2 '\033[0;31m✗\033[0m  '   ''        "$1"; }

# Default-no interactive confirmation prompt. Fails on non-TTY or EOF.
confirm() {
  local reply=""
  [[ -t 0 && -t 1 ]] || return 1
  printf '%s [y/N] ' "$1"
  read -r reply || { printf '\n' >&2; return 1; }
  case "$reply" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}
