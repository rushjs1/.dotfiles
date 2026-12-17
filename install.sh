#!/usr/bin/env bash
set -euo pipefail

# Check platform support before creating symlinks or installing anything.
INSTALL_OS="$(uname -s)"

case "$INSTALL_OS" in
  Darwin) ;;
  Linux)
    if [[ ! -r /etc/os-release ]] || ! (
      ID=""
      source /etc/os-release &&
        [[ "${ID:-}" == "omarchy" ]]
    ); then
      echo "Unsupported Linux distribution. This installer supports macOS and Omarchy." >&2
      exit 1
    fi
    ;;
  *)
    echo "Unsupported operating system: $INSTALL_OS. This installer supports macOS and Omarchy." >&2
    exit 1
    ;;
esac

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="$HOME/.dotfiles-backups/$(date +%Y%m%d-%H%M%S)"

link_dotfile() {
  local source="$1"
  local target="$2"

  mkdir -p "$(dirname "$target")"

  if [[ -L "$target" && "$(readlink "$target")" == "$source" ]]; then
    printf 'Already linked: %s\n' "$target"
    return 0
  fi

  if [[ -e "$target" || -L "$target" ]]; then
    local relative_target="${target#"$HOME"/}"
    local backup_target="$BACKUP_DIR/$relative_target"

    mkdir -p "$(dirname "$backup_target")"
    mv "$target" "$backup_target"
    printf 'Backed up: %s -> %s\n' "$target" "$backup_target"
  fi

  ln -s "$source" "$target"
  printf 'Linked: %s -> %s\n' "$target" "$source"
}

ensure_real_directory() {
  local target="$1"

  if [[ -d "$target" && ! -L "$target" ]]; then
    return 0
  fi

  if [[ -e "$target" || -L "$target" ]]; then
    local relative_target="${target#"$HOME"/}"
    local backup_target="$BACKUP_DIR/$relative_target"

    mkdir -p "$(dirname "$backup_target")"
    mv "$target" "$backup_target"
    printf 'Backed up: %s -> %s\n' "$target" "$backup_target"
  fi

  mkdir -p "$target"
  printf 'Created directory: %s\n' "$target"
}

echo "Creating symlinks"

link_dotfile "$DOTFILES_DIR/.ideavimrc" "$HOME/.ideavimrc"
link_dotfile "$DOTFILES_DIR/.gitconfig" "$HOME/.gitconfig"
link_dotfile "$DOTFILES_DIR/ghostty/config" "$HOME/.config/ghostty/config"
link_dotfile "$DOTFILES_DIR/herdr/config.toml" "$HOME/.config/herdr/config.toml"
link_dotfile "$DOTFILES_DIR/nvim-lazy" "$HOME/.config/nvim"
link_dotfile "$DOTFILES_DIR/.zshrc" "$HOME/.zshrc"
link_dotfile "$DOTFILES_DIR/.wezterm.lua" "$HOME/.wezterm.lua"

ensure_real_directory "$HOME/.agents/skills"
ensure_real_directory "$HOME/.claude/skills"
ensure_real_directory "$HOME/.pi/agent/skills"

for skill_file in "$DOTFILES_DIR"/skills/*/SKILL.md; do
  skill_dir="$(dirname "$skill_file")"
  skill_name="$(basename "$skill_dir")"

  link_dotfile "$skill_dir" "$HOME/.agents/skills/$skill_name"
  link_dotfile "$skill_dir" "$HOME/.claude/skills/$skill_name"
  link_dotfile "$skill_dir" "$HOME/.pi/agent/skills/$skill_name"
done

link_dotfile "$DOTFILES_DIR/claude/rules/capture-annotations.md" "$HOME/.claude/rules/capture-annotations.md"

if [[ "$INSTALL_OS" == "Linux" ]]; then
  link_dotfile "$DOTFILES_DIR/omarchy/shell.json" "$HOME/.config/omarchy/shell.json"
  link_dotfile "$DOTFILES_DIR/hypr/bindings.lua" "$HOME/.config/hypr/bindings.lua"
  link_dotfile "$DOTFILES_DIR/hypr/input.lua" "$HOME/.config/hypr/input.lua"
  link_dotfile "$DOTFILES_DIR/ghostty/config.linux" "$HOME/.config/ghostty/config.linux"
  link_dotfile "$DOTFILES_DIR/zsh/config.linux" "$HOME/.config/zsh/config.linux"
  link_dotfile "$DOTFILES_DIR/assets/mesloNerdFont.ttf" "$HOME/.local/share/fonts/dotfiles-meslo.ttf"

  fc-cache "$HOME/.local/share/fonts"

  omarchy pkg add omarchy-zsh zsh-autosuggestions

  if [[ ! -d "$HOME/.local/share/powerlevel10k" ]]; then
    git clone --depth=1 https://github.com/romkatv/powerlevel10k.git "$HOME/.local/share/powerlevel10k"
  fi

  echo "Completed"
  exit 0
fi

if ! command -v brew >/dev/null 2>&1; then
  echo "Installing Homebrew"
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
else
  echo "Homebrew is already installed"
fi

if [[ -x "/opt/homebrew/bin/brew" ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [[ -x "/usr/local/bin/brew" ]]; then
  eval "$(/usr/local/bin/brew shellenv)"
fi

echo "Installing Homebrew packages"
brew bundle --file="$DOTFILES_DIR/Brewfile"

export NVM_DIR="$HOME/.nvm"
NVM_VERSION="v0.40.4"

if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
  echo "Installing NVM $NVM_VERSION"
  curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/$NVM_VERSION/install.sh" |
    PROFILE=/dev/null bash
else
  echo "NVM is already installed"
fi

source "$NVM_DIR/nvm.sh"
nvm install --lts
nvm alias default 'lts/*'

if [[ "${INSTALL_VALET:-0}" == "1" ]]; then
  echo "Installing Valet"

  composer global require laravel/valet
  valet install

  DEFAULT_SITES_DIR="$HOME/sites"

  if [[ -z "${SITES_DIR:-}" && -t 0 ]]; then
    read -r -p "Where should Valet park sites? [$DEFAULT_SITES_DIR] " sites_dir_input
    SITES_DIR="${sites_dir_input:-$DEFAULT_SITES_DIR}"
  else
    SITES_DIR="${SITES_DIR:-$DEFAULT_SITES_DIR}"
  fi

  mkdir -p "$SITES_DIR"

  (
    cd "$SITES_DIR"
    valet park
  )
else
  echo "Skipping Valet install. Run with INSTALL_VALET=1 to enable it."
fi

echo "Completed"
