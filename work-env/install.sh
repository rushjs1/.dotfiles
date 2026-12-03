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
bundle_failed=0
brew bundle --no-upgrade --file="$DOTFILES_DIR/Brewfile" || bundle_failed=1

# Apps write their own files into these folders: Herdr and VS Code logs and caches, and skills
# that agents install. With real directories in place, Stow links only the files from this
# repository, so the rest stays out of it.
mkdir -p "$HOME/.config/herdr" "$HOME/Library/Application Support/Code/User" \
  "$HOME/.agents/skills" "$HOME/.claude/skills"

# Stow refuses to replace existing files, so move each file it would replace into a dated backup
# folder first. Links that already point into this repository are left alone.
BACKUP_DIR="$HOME/.dotfiles-backups/$(date +%Y%m%d-%H%M%S)"
while IFS= read -r -d '' file; do
  relative="${file#"$DOTFILES_DIR/home/"}"
  target="$HOME/$relative"

  if [[ -e "$target" || -L "$target" ]] &&
    [[ "$(realpath "$target" 2>/dev/null || true)" != "$(realpath "$file")" ]]; then
    mkdir -p "$(dirname "$BACKUP_DIR/$relative")"
    mv "$target" "$BACKUP_DIR/$relative"
    echo "Backed up: $target -> $BACKUP_DIR/$relative"
  fi
done < <(find "$DOTFILES_DIR/home" \( -type f -o -type l \) -print0)

echo "Linking config files"
stow --dir="$DOTFILES_DIR" --target="$HOME" home

if ((bundle_failed)); then
  echo "Some Homebrew packages did not install. The settings are linked. Fix the errors above, then run this script again." >&2
  exit 1
fi

echo "Completed"
