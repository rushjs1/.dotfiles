#!/usr/bin/env bash
set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [[ -x /usr/local/bin/brew ]]; then
  eval "$(/usr/local/bin/brew shellenv)"
fi

if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew is not installed. Install it from https://brew.sh, then run this script again." >&2
  exit 1
fi

echo "Installing Homebrew packages"
brew bundle --no-upgrade --file="$DOTFILES_DIR/Brewfile"

# Herdr and VS Code write logs, caches, and session files next to their settings. With these
# real directories in place, Stow links only the settings file, so those files stay out of the
# repository.
mkdir -p "$HOME/.config/herdr" "$HOME/Library/Application Support/Code/User"

echo "Linking config files"
stow --dir="$DOTFILES_DIR" --target="$HOME" home

echo "Completed"
