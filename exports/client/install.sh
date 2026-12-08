#!/usr/bin/env bash
set -euo pipefail

case "${BASH_SOURCE[0]}" in
  */*) dotfiles_dir_arg="${BASH_SOURCE[0]%/*}" ;;
  *) dotfiles_dir_arg="." ;;
esac
[[ -n "$dotfiles_dir_arg" ]] || dotfiles_dir_arg="/"
DOTFILES_DIR="$(CDPATH= cd -- "$dotfiles_dir_arg" && pwd -P && printf x)"
DOTFILES_DIR="${DOTFILES_DIR%$'\nx'}"

if ! command -v brew >/dev/null 2>&1; then
  if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [[ -x /usr/local/bin/brew ]]; then
    eval "$(/usr/local/bin/brew shellenv)"
  fi
fi

if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew is not installed. Install it from https://brew.sh, then run this script again." >&2
  exit 1
fi

echo "Installing Homebrew packages"
bundle_failed=0
brew bundle --no-upgrade --file="$DOTFILES_DIR/Brewfile" || bundle_failed=1

if ! command -v stow >/dev/null 2>&1; then
  echo "Stow did not install, so no settings were changed. Fix the errors above, then run this script again." >&2
  exit 1
fi

TARGET_HOME="$HOME"
stow_sandbox="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-stow.XXXXXX")"
trap 'rm -rf -- "$stow_sandbox"' EXIT

stow_home() {
  # Isolate GNU Stow from ambient ./.stowrc, ~/.stowrc, and ~/.stow-global-ignore so an
  # inherited --adopt option cannot overwrite files in this checkout.
  (
    cd -- "$stow_sandbox"
    HOME="$stow_sandbox" stow --dir="$DOTFILES_DIR" --target="$TARGET_HOME" \
      '--ignore=(^|/)\.DS_Store$' "$@" home
  )
}

# Stow won't replace anything it didn't create. Check with a dry run first, so that nothing changes
# when something is in the way.
if ! conflicts="$(stow_home --no 2>&1)"; then
  echo "$conflicts" >&2
  echo "No settings were linked because of the conflicts above. Each path is inside your home folder. Move each one aside, for example with 'mv ~/.zshrc ~/.zshrc.backup', then run this script again." >&2
  exit 1
fi

# Apps write their own files into these folders: Herdr and VS Code logs and caches, and skills
# that agents install. With real directories in place, Stow links only the files from this
# repository, so the rest stays out of it.
mkdir -p "$HOME/.config/herdr" "$HOME/Library/Application Support/Code/User" \
  "$HOME/.agents/skills" "$HOME/.claude/skills"

echo "Linking config files"
stow_home

if ((bundle_failed)); then
  echo "Some Homebrew packages did not install. The settings are linked. Fix the errors above, then run this script again." >&2
  exit 1
fi

echo "Completed"
