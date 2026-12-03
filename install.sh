#!/usr/bin/env bash
set -euo pipefail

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

if [[ "$INSTALL_OS" == "Linux" ]]; then
  if ! command -v stow >/dev/null 2>&1; then
    omarchy pkg add stow
  fi

  "$DOTFILES_DIR/dot/bin/dot" stow omarchy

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

if ! command -v stow >/dev/null 2>&1; then
  brew install stow
fi

"$DOTFILES_DIR/dot/bin/dot" stow personal

echo "Installing Homebrew packages"
brew bundle --file="$DOTFILES_DIR/packages/Brewfile"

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
