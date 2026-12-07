#!/usr/bin/env bash
set -euo pipefail

usage() {
  printf '%s\n' 'Usage: ./install.sh [personal|omarchy|client]'
}

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" || "${1:-}" == "help" ]]; then
  usage
  exit 0
fi

if [[ $# -gt 1 ]]; then
  usage >&2
  exit 2
fi

INSTALL_OS="$(uname -s)"
profile="${1:-}"

case "$INSTALL_OS" in
  Darwin)
    profile="${profile:-personal}"
    case "$profile" in
      personal|client) ;;
      *)
        printf 'Profile %s is not supported on macOS. Use personal or client.\n' "$profile" >&2
        exit 2
        ;;
    esac
    ;;
  Linux)
    if [[ ! -r /etc/os-release ]] || ! (
      ID=""
      source /etc/os-release &&
        [[ "${ID:-}" == "omarchy" ]]
    ); then
      printf '%s\n' 'Unsupported Linux distribution. This installer supports macOS and Omarchy.' >&2
      exit 1
    fi
    profile="${profile:-omarchy}"
    if [[ "$profile" != "omarchy" ]]; then
      printf 'Profile %s is not supported on Omarchy. Use omarchy.\n' "$profile" >&2
      exit 2
    fi
    ;;
  *)
    printf 'Unsupported operating system: %s. This installer supports macOS and Omarchy.\n' "$INSTALL_OS" >&2
    exit 1
    ;;
esac

DOTFILES_DIR="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

if [[ "$profile" == "omarchy" ]]; then
  # Install Stow and shell plugins before linking ~/.zshrc so the shell loads cleanly.
  omarchy pkg add stow omarchy-zsh zsh-autosuggestions
  "$DOTFILES_DIR/dot/bin/dot" restow omarchy
  fc-cache "$HOME/.local/share/fonts"
  printf '%s\n' 'Completed'
  exit 0
fi

if ! command -v brew >/dev/null 2>&1; then
  if [[ -x "/opt/homebrew/bin/brew" ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [[ -x "/usr/local/bin/brew" ]]; then
    eval "$(/usr/local/bin/brew shellenv)"
  fi
fi

if ! command -v brew >/dev/null 2>&1; then
  if [[ "$profile" == "client" ]]; then
    printf '%s\n' 'Homebrew is not installed. Install it from https://brew.sh, then run this script again.' >&2
    exit 1
  fi
  printf '%s\n' 'Installing Homebrew'
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  if [[ -x "/opt/homebrew/bin/brew" ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [[ -x "/usr/local/bin/brew" ]]; then
    eval "$(/usr/local/bin/brew shellenv)"
  fi
fi

printf 'Installing Homebrew packages (%s)\n' "$profile"
bundle_failed=0
brew bundle --no-upgrade --file="$DOTFILES_DIR/packages/Brewfile.$profile" || bundle_failed=1

if ! command -v stow >/dev/null 2>&1; then
  printf '%s\n' 'GNU Stow did not install, so no settings were linked. Fix the errors above and rerun.' >&2
  exit 1
fi

"$DOTFILES_DIR/dot/bin/dot" restow "$profile"

if [[ "$profile" == "personal" ]]; then
  export NVM_DIR="$HOME/.nvm"
  NVM_VERSION="v0.40.4"

  if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
    printf 'Installing NVM %s\n' "$NVM_VERSION"
    curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/$NVM_VERSION/install.sh" |
      PROFILE=/dev/null bash
  fi

  # shellcheck disable=SC1091
  source "$NVM_DIR/nvm.sh"
  nvm install --lts
  nvm alias default 'lts/*'

  if [[ "${INSTALL_VALET:-0}" == "1" ]]; then
    printf '%s\n' 'Installing Valet'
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
    printf '%s\n' 'Skipping Valet install. Run with INSTALL_VALET=1 to enable it.'
  fi
fi

if ((bundle_failed)); then
  printf '%s\n' 'Some Homebrew packages did not install. Settings are linked; fix the errors above and rerun.' >&2
  exit 1
fi

printf '%s\n' 'Completed'
