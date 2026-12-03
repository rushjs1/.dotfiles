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

if ! command -v stow >/dev/null 2>&1; then
  echo "Stow did not install, so no settings were changed. Fix the errors above, then run this script again." >&2
  exit 1
fi

stow_home() {
  stow --dir="$DOTFILES_DIR" --target="$HOME" "$@" home
}

# Apps write their own files into these folders: Herdr and VS Code logs and caches, and skills
# that agents install. With real directories in place, Stow links only the files from this
# repository, so the rest stays out of it.
mkdir -p "$HOME/.config/herdr" "$HOME/Library/Application Support/Code/User" \
  "$HOME/.agents/skills" "$HOME/.claude/skills"

# Stow won't replace anything it didn't create. Its dry run names each conflicting path, so move those
# into a backup folder first. Links move as links, so the files they point to stay where they are.
BACKUP_DIR="$HOME/.dotfiles-backups/$(date +%Y%m%d-%H%M%S)-$$"
moved=()
while IFS= read -r relative; do
  mkdir -p "$(dirname "$BACKUP_DIR/$relative")"
  mv "$HOME/$relative" "$BACKUP_DIR/$relative"
  moved+=("$relative")
  echo "Backed up: ~/$relative -> $BACKUP_DIR/$relative"
done < <(stow_home --no 2>&1 | sed -n \
  -e 's/^  \* cannot stow .* over existing target \(.*\) since .*/\1/p' \
  -e 's/^  \* existing target is not owned by stow: //p')

echo "Linking config files"
if ! stow_home; then
  for ((i = ${#moved[@]} - 1; i >= 0; i--)); do
    mv "$BACKUP_DIR/${moved[i]}" "$HOME/${moved[i]}"
  done
  echo "Linking failed, so the backed-up files were moved back. See the errors above." >&2
  exit 1
fi

if ((bundle_failed)); then
  echo "Some Homebrew packages did not install. The settings are linked. Fix the errors above, then run this script again." >&2
  exit 1
fi

echo "Completed"
