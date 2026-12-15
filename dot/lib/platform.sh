#!/usr/bin/env bash
# Shared platform helpers: Homebrew discovery, staged remote script downloads,
# Omarchy/Homebrew package install/refresh, and font cache refresh.

ensure_brew_on_path() {
  command -v brew >/dev/null 2>&1 && return 0
  local p
  for p in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [[ -x "$p" ]]; then eval "$("$p" shellenv)"; return 0; fi
  done
}

run_remote_installer() {
  local label="$1" url="$2" interp="$3" tmp_file rc=0
  tmp_file="$(mktemp "${TMPDIR:-/tmp}/dot-dl.XXXXXX")" || return 1
  if ! curl -fsSL "$url" -o "$tmp_file"; then rc=1
  elif [[ ! -s "$tmp_file" ]]; then print_err "Downloaded $label installer was empty; aborting."; rc=1
  else "$interp" "$tmp_file" || rc=$?; fi
  rm -f -- "$tmp_file"
  return "$rc"
}

# Install (mode=init) or refresh (mode=update) platform packages. Sets BUNDLE_FAILED=0|1.
run_platform_packages() {
  local mode="$1" profile="$2" repo_dir="$3" target="$4" alt_target="$5" skip_pkg="$6" dry_run="$7"
  local verb="Installing" skip_kind="installation" alt_steps="runtime steps (settings only)"
  local no_omarchy="install packages manually or pass --skip-packages."
  if [[ "$mode" == "update" ]]; then
    verb="Refreshing"; skip_kind="refresh"; alt_steps="font cache steps"
    no_omarchy="pass --skip-packages to refresh links only."
  fi
  BUNDLE_FAILED=0

  if ((alt_target)); then print_skip "Alternate --target specified ($target); skipping host package and $alt_steps"; return 0; fi
  if ((skip_pkg)); then print_skip "Skipping platform package $skip_kind (--skip-packages)"; return 0; fi
  if ((dry_run)); then
    if [[ "$profile" == "omarchy" ]]; then print_plan "Would run: omarchy pkg add stow omarchy-zsh zsh-autosuggestions"
    else print_plan "Would run: brew bundle --no-upgrade --file=$repo_dir/packages/Brewfile.$profile"; fi
    return 0
  fi

  if [[ "$profile" == "omarchy" ]]; then
    command -v omarchy >/dev/null 2>&1 || { print_err "omarchy command not found on PATH; $no_omarchy"; return 1; }
    print_step "$verb Omarchy packages"
    omarchy pkg add stow omarchy-zsh zsh-autosuggestions
    return $?
  fi

  ensure_brew_on_path
  if ! command -v brew >/dev/null 2>&1; then
    if [[ "$mode" == "update" ]]; then
      print_err "Homebrew is not installed. Install it from https://brew.sh or pass --skip-packages."; return 1
    elif [[ "$profile" == "client" ]]; then
      print_err "Homebrew is not installed. Install it from https://brew.sh, then run this script again."; return 1
    elif ! command -v curl >/dev/null 2>&1; then
      print_err "curl is required to install Homebrew. Install curl or Homebrew first, then rerun."; return 1
    fi
    print_step "Installing Homebrew"
    run_remote_installer "Homebrew" "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh" /bin/bash || return $?
    ensure_brew_on_path
    command -v brew >/dev/null 2>&1 || { print_err "Homebrew did not become available on PATH after installation."; return 1; }
  fi

  print_step "$verb Homebrew packages ($profile)"
  brew bundle --no-upgrade --file="$repo_dir/packages/Brewfile.$profile" || BUNDLE_FAILED=1
}

refresh_omarchy_fonts() {
  if command -v fc-cache >/dev/null 2>&1; then fc-cache "$1/.local/share/fonts"
  else print_warn "fc-cache not found on PATH; skipping font cache refresh"; fi
}
