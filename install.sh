#!/usr/bin/env bash
set -euo pipefail

case "${BASH_SOURCE[0]}" in
  */*) script_dir_arg="${BASH_SOURCE[0]%/*}" ;;
  *) script_dir_arg="." ;;
esac
[[ -n "$script_dir_arg" ]] || script_dir_arg="/"
DOTFILES_DIR="$(CDPATH= cd -- "$script_dir_arg" && pwd -P && printf x)"
DOTFILES_DIR="${DOTFILES_DIR%$'\nx'}"

exec "$DOTFILES_DIR/dot/bin/dot" init "$@"
