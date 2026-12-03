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

# Herdr writes its logs and session files next to its config. With this real directory in
# place, Stow links only config.toml, so those files stay out of the repository.
mkdir -p "$HOME/.config/herdr"

echo "Linking config files"
stow --dir="$DOTFILES_DIR" --target="$HOME" home

echo "Completed"
