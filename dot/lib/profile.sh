#!/usr/bin/env bash
# Shared OS, profile, ownership, legacy-link, and preflight helpers for the dot CLI.
# Requires dot/lib/path.sh to be sourced first.

SKILL_ROOTS=(
  .agents/skills
  .claude/skills
  .gemini/config/skills
  .pi/agent/skills
)

ALL_PACKAGES=(
  common
  full
  client
  omarchy
)

# Exact target=old-repo-relative pairs created by main's legacy install.sh.
LEGACY_CONFIG_PAIRS=(
  ".ideavimrc=.ideavimrc"
  ".gitconfig=.gitconfig"
  ".zshrc=.zshrc"
  ".wezterm.lua=.wezterm.lua"
  ".config/ghostty/config=ghostty/config"
  ".config/ghostty/config.linux=ghostty/config.linux"
  ".config/herdr/config.toml=herdr/config.toml"
  ".config/hypr/bindings.lua=hypr/bindings.lua"
  ".config/hypr/input.lua=hypr/input.lua"
  ".config/nvim=nvim-lazy"
  ".config/omarchy/shell.json=omarchy/shell.json"
  ".config/zsh/config.linux=zsh/config.linux"
  ".local/share/fonts/dotfiles-meslo.ttf=assets/mesloNerdFont.ttf"
)

# Subtrees scanned recursively (without crossing symlinked parents) for links
# created by client-env's work-env/install.sh.
CLIENT_LEGACY_DIRS=(
  .config/ghostty
  .config/herdr
  .config/nvim
  .config/zsh
  .agents/skills
  .claude/skills
  "Library/Application Support/Code/User"
)

quote_shell_arg() {
  local s="$1"
  local q="'"
  local esc="'\\''"
  printf "'%s'" "${s//$q/$esc}"
}

resolve_dir_physical_x() {
  (CDPATH= cd -- "$1" && pwd -P && printf x)
}

format_target_flag() {
  local cur_target="$1"
  local home_dir="${2:-$HOME}"
  local home_phys=""
  if [[ -n "$home_dir" && -d "$home_dir" ]]; then
    home_phys="$(resolve_dir_physical_x "$home_dir" 2>/dev/null || true)"
    home_phys="${home_phys%$'\nx'}"
  fi
  if [[ "$cur_target" != "$home_dir" && ( -z "$home_phys" || "$cur_target" != "$home_phys" ) ]]; then
    printf ' --target %s' "$(quote_shell_arg "$cur_target")"
  fi
}

is_alternate_target() {
  local cur_target="$1"
  local home_dir="${2:-$HOME}"
  local home_phys=""
  if [[ -n "$home_dir" && -d "$home_dir" ]]; then
    home_phys="$(resolve_dir_physical_x "$home_dir" 2>/dev/null || true)"
    home_phys="${home_phys%$'\nx'}"
  fi
  [[ "$cur_target" != "$home_dir" && ( -z "$home_phys" || "$cur_target" != "$home_phys" ) ]]
}

detect_host_os() {
  local os_name
  os_name="$(uname -s)"
  case "$os_name" in
    Darwin)
      HOST_OS="Darwin"
      return 0
      ;;
    Linux)
      if [[ ! -r /etc/os-release ]] || ! (
        ID=""
        # shellcheck disable=SC1091
        source /etc/os-release &&
          [[ "${ID:-}" == "omarchy" ]]
      ); then
        printf '%s\n' 'Unsupported Linux distribution. This installer supports macOS and Omarchy.' >&2
        return 1
      fi
      HOST_OS="omarchy"
      return 0
      ;;
    *)
      printf 'Unsupported operating system: %s. This installer supports macOS and Omarchy.\n' "$os_name" >&2
      return 1
      ;;
  esac
}

ensure_brew_on_path() {
  if ! command -v brew >/dev/null 2>&1; then
    if [[ -x "/opt/homebrew/bin/brew" ]]; then
      eval "$(/opt/homebrew/bin/brew shellenv)"
    elif [[ -x "/usr/local/bin/brew" ]]; then
      eval "$(/usr/local/bin/brew shellenv)"
    fi
  fi
}

set_profile_packages() {
  case "$1" in
    personal) packages=(common full) ;;
    omarchy) packages=(common full omarchy) ;;
    client) packages=(common client) ;;
    *)
      printf 'Unknown profile: %s\n' "$1" >&2
      return 2
      ;;
  esac
}

# Derive non-.config managed roots (such as .local/share/fonts and macOS
# Library/Application Support/Code/User) dynamically from home/*/.
# Anything under .config is scanned directly without following directory symlinks.
load_extra_roots() {
  extra_roots=()
  local roots_file
  roots_file="$(mktemp "${TMPDIR:-/tmp}/dot-roots.XXXXXX")"
  local pkg_dir src rel root

  for pkg_dir in "$repo_dir"/home/*; do
    [[ -d "$pkg_dir" ]] || continue
    while IFS= read -r -d '' src; do
      rel="${src#"$pkg_dir"/}"
      [[ "$(basename -- "$rel")" == ".DS_Store" ]] && continue
      [[ "$rel" == */* ]] || continue
      [[ "$rel" == .config/* ]] && continue

      case "$rel" in
        .local/share/*/*)
          root="${rel#.local/share/}"
          root=".local/share/${root%%/*}"
          ;;
        "Library/Application Support/"*/*/*)
          root="${rel#Library/Application Support/}"
          local app="${root%%/*}"
          local rest="${root#*/}"
          root="Library/Application Support/$app/${rest%%/*}"
          ;;
        *)
          root="${rel%%/*}"
          ;;
      esac

      if ! grep -Fxq -- "$root" "$roots_file"; then
        printf '%s\n' "$root" >> "$roots_file"
      fi
    done < <(find "$pkg_dir" \( -type f -o -type l \) -print0)
  done

  while IFS= read -r root; do
    [[ -n "$root" ]] && extra_roots+=("$root")
  done < "$roots_file"
  rm -f -- "$roots_file"
}

load_selected_skills() {
  selected_skills=()
  if [[ "$profile" == "client" ]]; then
    selected_skills=(handoffs incremental-commits simplification)
    return 0
  fi

  local skill_file skill_dir
  for skill_file in "$repo_dir"/skills/*/SKILL.md; do
    [[ -f "$skill_file" ]] || continue
    skill_dir="$(dirname -- "$skill_file")"
    selected_skills+=("$(basename -- "$skill_dir")")
  done
}

is_selected_skill() {
  local needle="$1"
  local item
  for item in "${selected_skills[@]+"${selected_skills[@]}"}"; do
    [[ "$item" == "$needle" ]] && return 0
  done
  return 1
}

# Print the package name in $repo_dir/home/* that owns the relative Stow symlink
# at $target/$rel_path (including dangling links), or return 1 if unowned.
owner_package_for_link() {
  local rel_path="$1"
  local full_path="$target/$rel_path"
  [[ -L "$full_path" ]] || return 1

  local pkg
  for pkg in "${ALL_PACKAGES[@]}"; do
    if link_points_to "$full_path" "$repo_dir/home/$pkg/$rel_path" 1; then
      printf '%s\n' "$pkg"
      return 0
    fi
  done
  return 1
}

# Return 0 if target/$rel_path is a relative Stow symlink owned by one of the
# currently selected packages.
is_owned_config_link() {
  local rel_path="$1"
  local full_path="$target/$rel_path"
  [[ -L "$full_path" ]] || return 1

  local pkg
  for pkg in "${packages[@]}"; do
    if link_points_to "$full_path" "$repo_dir/home/$pkg/$rel_path" 1; then
      return 0
    fi
  done
  return 1
}

# Return 0 if target/$rel_path is an owned config link whose source was deleted
# or replaced by a directory (--no-folding only ever links non-directory leaves).
is_stale_config_link() {
  local rel_path="$1"
  local full_path="$target/$rel_path"
  is_owned_config_link "$rel_path" && { [[ ! -e "$full_path" ]] || [[ -d "$full_path" ]]; }
}

is_owned_skill_link() {
  local root="$1"
  local name="$2"
  link_points_to "$target/$root/$name" "$repo_dir/skills/$name" 0
}

# Print NUL-delimited target-relative paths of all candidate symlinks inside
# managed roots (without crossing symlinked directories).
list_managed_root_symlinks_nul() {
  local entry rel root root_parent

  while IFS= read -r -d '' entry; do
    rel="${entry#"$target"/}"
    printf '%s\0' "$rel"
  done < <(find "$target" -maxdepth 1 -type l -print0 2>/dev/null)

  if is_real_dir_path "$target" ".config"; then
    while IFS= read -r -d '' entry; do
      rel="${entry#"$target"/}"
      printf '%s\0' "$rel"
    done < <(find "$target/.config" -type l -print0 2>/dev/null)
  fi

  for root in "${extra_roots[@]+"${extra_roots[@]}"}"; do
    root_parent="$(dirname -- "$root")"
    if [[ "$root_parent" == "." ]] || is_real_dir_path "$target" "$root_parent"; then
      if [[ -L "$target/$root" ]]; then
        printf '%s\0' "$root"
        continue
      fi
    fi
    is_real_dir_path "$target" "$root" || continue
    while IFS= read -r -d '' entry; do
      rel="${entry#"$target"/}"
      printf '%s\0' "$rel"
    done < <(find "$target/$root" -type l -print0 2>/dev/null)
  done
}

# Print NUL-delimited target-relative paths of owned config links.
list_owned_config_links_nul() {
  local only_stale="$1"
  local rel full

  while IFS= read -r -d '' rel; do
    if is_owned_config_link "$rel"; then
      full="$target/$rel"
      if [[ "$only_stale" == "0" ]] || [[ ! -e "$full" ]] || [[ -d "$full" ]]; then
        printf '%s\0' "$rel"
      fi
    fi
  done < <(list_managed_root_symlinks_nul)
}

# Statelessly detect installed profile evidence from exact relative Stow config
# links in $target (including dangling owned links, never following symlinked
# ancestors). Prints: mixed | omarchy | full | client | none.
detect_installed_profile() {
  local has_full=0
  local has_client=0
  local has_omarchy=0
  local rel pkg

  while IFS= read -r -d '' rel; do
    pkg="$(owner_package_for_link "$rel" 2>/dev/null || true)"
    case "$pkg" in
      full) has_full=1 ;;
      client) has_client=1 ;;
      omarchy) has_omarchy=1 ;;
    esac
  done < <(list_managed_root_symlinks_nul)

  if ((has_client && (has_full || has_omarchy))); then
    printf 'mixed\n'
  elif ((has_omarchy)); then
    printf 'omarchy\n'
  elif ((has_client)); then
    printf 'client\n'
  elif ((has_full)); then
    printf 'full\n'
  else
    printf 'none\n'
  fi
}

# Return 0 if target/$rel_path is a verified legacy symlink pointing into
# $from_repo's pre-Stow layout (LEGACY_CONFIG_PAIRS or work-env/home/*).
# Never classifies current four-root skills/* links as legacy.
is_legacy_config_link() {
  local rel_path="$1"
  local from_repo="${2:-$repo_dir}"
  local full="$target/$rel_path"
  [[ -L "$full" ]] || return 1

  if link_points_to "$full" "$from_repo/work-env/home/$rel_path" 0; then
    return 0
  fi

  local pair pair_rel old_src
  for pair in "${LEGACY_CONFIG_PAIRS[@]}"; do
    pair_rel="${pair%%=*}"
    old_src="${pair#*=}"
    if [[ "$pair_rel" == "$rel_path" ]] && link_points_to "$full" "$from_repo/$old_src" 0; then
      return 0
    fi
  done

  return 1
}

# Print unique NUL-delimited target-relative paths of verified legacy config or
# work-env/home symlinks pointing into $from_repo (including dangling .gitconfig).
list_legacy_config_links_nul() {
  local from_repo="${1:-$repo_dir}"
  local seen=()
  local pair rel full bad_anc shallow_dir scan_root entry dir item dup

  _emit_unique_legacy() {
    local candidate="$1"
    dup=0
    for item in "${seen[@]+"${seen[@]}"}"; do
      if [[ "$item" == "$candidate" ]]; then
        dup=1
        break
      fi
    done
    if ((dup == 0)); then
      seen+=("$candidate")
      printf '%s\0' "$candidate"
    fi
  }

  for pair in "${LEGACY_CONFIG_PAIRS[@]}"; do
    rel="${pair%%=*}"
    full="$target/$rel"

    if bad_anc="$(find_bad_ancestor "$target" "$rel")"; then
      if [[ -L "$target/$bad_anc" ]] && is_legacy_config_link "$bad_anc" "$from_repo"; then
        _emit_unique_legacy "$bad_anc"
      fi
      continue
    fi

    if [[ -L "$full" ]] && is_legacy_config_link "$rel" "$from_repo"; then
      _emit_unique_legacy "$rel"
    fi
  done

  for shallow_dir in "." ".config"; do
    if [[ "$shallow_dir" == "." ]]; then
      scan_root="$target"
    else
      is_real_dir_path "$target" "$shallow_dir" || continue
      scan_root="$target/$shallow_dir"
    fi
    while IFS= read -r -d '' entry; do
      rel="${entry#"$target"/}"
      if link_points_to "$entry" "$from_repo/work-env/home/$rel" 0; then
        _emit_unique_legacy "$rel"
      fi
    done < <(find "$scan_root" -maxdepth 1 -type l -print0 2>/dev/null)
  done

  for dir in "${CLIENT_LEGACY_DIRS[@]}"; do
    is_real_dir_path "$target" "$dir" || continue
    while IFS= read -r -d '' entry; do
      rel="${entry#"$target"/}"
      if link_points_to "$entry" "$from_repo/work-env/home/$rel" 0; then
        _emit_unique_legacy "$rel"
      fi
    done < <(find "$target/$dir" -type l -print0 2>/dev/null)
  done
}

# Resolve profile for host-aware commands (init, update) using:
# explicit compatible profile > installed evidence > OS default.
# Refuses mixed profiles even when an explicit profile was given.
# Sets HOST_OS, INSTALLED_EVIDENCE, and RESOLVED_PROFILE.
resolve_host_profile() {
  local explicit="${1:-}"
  local target_flag
  target_flag="$(format_target_flag "$target")"

  detect_host_os || return 1

  if [[ -n "$explicit" ]]; then
    case "$HOST_OS" in
      Darwin)
        case "$explicit" in
          personal|client) ;;
          *)
            printf 'Profile %s is not supported on macOS. Use personal or client.\n' "$explicit" >&2
            return 2
            ;;
        esac
        ;;
      omarchy)
        if [[ "$explicit" != "omarchy" ]]; then
          printf 'Profile %s is not supported on Omarchy. Use omarchy.\n' "$explicit" >&2
          return 2
        fi
        ;;
    esac
  fi

  INSTALLED_EVIDENCE="$(detect_installed_profile)"
  if [[ "$INSTALLED_EVIDENCE" == "mixed" ]]; then
    printf 'Mixed profile links detected in %s (both client and full/omarchy links exist).\n' "$target" >&2
    printf 'Unstow one profile first (for example: dot/bin/dot unstow client%s) before continuing.\n' "$target_flag" >&2
    return 1
  fi

  if [[ -n "$explicit" ]]; then
    case "$explicit:$INSTALLED_EVIDENCE" in
      personal:client|omarchy:client)
        printf 'Target %s currently has client links installed.\n' "$target" >&2
        printf 'Run dot/bin/dot unstow client%s before switching to %s.\n' "$target_flag" "$explicit" >&2
        return 1
        ;;
      client:full)
        printf 'Target %s currently has personal links installed.\n' "$target" >&2
        printf 'Run dot/bin/dot unstow personal%s before switching to client.\n' "$target_flag" >&2
        return 1
        ;;
      client:omarchy|personal:omarchy)
        printf 'Target %s currently has omarchy links installed.\n' "$target" >&2
        printf 'Run dot/bin/dot unstow omarchy%s before switching to %s.\n' "$target_flag" "$explicit" >&2
        return 1
        ;;
    esac
    RESOLVED_PROFILE="$explicit"
    return 0
  fi

  case "$HOST_OS:$INSTALLED_EVIDENCE" in
    Darwin:none|Darwin:full)
      RESOLVED_PROFILE="personal"
      ;;
    Darwin:client)
      RESOLVED_PROFILE="client"
      ;;
    Darwin:omarchy)
      printf 'Target %s currently has omarchy links installed, which is not supported on macOS.\n' "$target" >&2
      printf 'Run dot/bin/dot unstow omarchy%s before running on macOS.\n' "$target_flag" >&2
      return 1
      ;;
    omarchy:none|omarchy:full|omarchy:omarchy)
      RESOLVED_PROFILE="omarchy"
      ;;
    omarchy:client)
      printf 'Target %s currently has client links installed, which is not supported on Omarchy.\n' "$target" >&2
      printf 'Run dot/bin/dot unstow client%s before running on Omarchy.\n' "$target_flag" >&2
      return 1
      ;;
  esac
  return 0
}

# Emit NUL-delimited 3-field blocker records (<kind>\0<rel_path>\0<detail>\0)
# for the currently selected packages and selected_skills.
# Kinds:
#   fatal_missing_pkg | fatal_duplicate | fatal_missing_skill
#   legacy | other_profile
#   parent_symlink | parent_file
#   conflict_symlink | conflict_file | conflict_dir
collect_preflight_blockers_nul() {
  local allow_dangling_owned="$1"
  local seen_file
  seen_file="$(mktemp "${TMPDIR:-/tmp}/dot-seen.XXXXXX")"
  local emitted_anc=()
  local pkg pkg_root src rel dest expected bad_anc owner_pkg root name item dup

  _emit_blocker() {
    printf '%s\0%s\0%s\0' "$1" "$2" "$3"
  }

  _anc_already_emitted() {
    local needle="$1"
    for item in "${emitted_anc[@]+"${emitted_anc[@]}"}"; do
      [[ "$item" == "$needle" ]] && return 0
    done
    return 1
  }

  for pkg in "${packages[@]}"; do
    pkg_root="$repo_dir/home/$pkg"
    if [[ ! -d "$pkg_root" ]]; then
      _emit_blocker "fatal_missing_pkg" "$pkg" "$pkg_root"
      continue
    fi

    while IFS= read -r -d '' src; do
      rel="${src#"$pkg_root"/}"
      [[ "$(basename -- "$rel")" == ".DS_Store" ]] && continue

      if grep -Fxq -- "$rel" "$seen_file"; then
        _emit_blocker "fatal_duplicate" "$rel" "$pkg"
        continue
      fi
      printf '%s\n' "$rel" >> "$seen_file"

      if bad_anc="$(find_bad_ancestor "$target" "$rel")"; then
        if [[ "$allow_dangling_owned" == "1" ]] && is_stale_config_link "$bad_anc"; then
          continue
        fi
        if _anc_already_emitted "$bad_anc"; then
          continue
        fi
        emitted_anc+=("$bad_anc")
        if [[ -L "$target/$bad_anc" ]]; then
          if is_legacy_config_link "$bad_anc" "$repo_dir"; then
            _emit_blocker "legacy" "$bad_anc" "$(readlink "$target/$bad_anc")"
          else
            owner_pkg="$(owner_package_for_link "$bad_anc" 2>/dev/null || true)"
            if [[ -n "$owner_pkg" ]]; then
              _emit_blocker "other_profile" "$bad_anc" "$owner_pkg"
            else
              _emit_blocker "parent_symlink" "$bad_anc" "$(readlink "$target/$bad_anc")"
            fi
          fi
        else
          _emit_blocker "parent_file" "$bad_anc" "not a directory"
        fi
        continue
      fi

      dest="$target/$rel"
      expected="$repo_dir/home/$pkg/$rel"
      if [[ -L "$dest" ]]; then
        if ! link_points_to "$dest" "$expected" 1; then
          if [[ "$allow_dangling_owned" == "1" ]] && is_stale_config_link "$rel"; then
            continue
          fi
          if is_legacy_config_link "$rel" "$repo_dir"; then
            _emit_blocker "legacy" "$rel" "$(readlink "$dest")"
          else
            owner_pkg="$(owner_package_for_link "$rel" 2>/dev/null || true)"
            if [[ -n "$owner_pkg" ]]; then
              _emit_blocker "other_profile" "$rel" "$owner_pkg"
            else
              _emit_blocker "conflict_symlink" "$rel" "$(readlink "$dest")"
            fi
          fi
        fi
      elif [[ -d "$dest" ]]; then
        _emit_blocker "conflict_dir" "$rel" "existing directory"
      elif [[ -e "$dest" ]]; then
        _emit_blocker "conflict_file" "$rel" "existing file"
      fi
    done < <(find "$pkg_root" \( -type f -o -type l \) -print0)
  done

  rm -f -- "$seen_file"

  for root in "${SKILL_ROOTS[@]}"; do
    if bad_anc="$(find_bad_ancestor "$target" "$root/placeholder")"; then
      if ! _anc_already_emitted "$bad_anc"; then
        emitted_anc+=("$bad_anc")
        if [[ -L "$target/$bad_anc" ]]; then
          if is_legacy_config_link "$bad_anc" "$repo_dir"; then
            _emit_blocker "legacy" "$bad_anc" "$(readlink "$target/$bad_anc")"
          else
            _emit_blocker "parent_symlink" "$bad_anc" "$(readlink "$target/$bad_anc")"
          fi
        else
          _emit_blocker "parent_file" "$bad_anc" "not a directory"
        fi
      fi
      continue
    fi

    for name in "${selected_skills[@]+"${selected_skills[@]}"}"; do
      expected="$repo_dir/skills/$name"
      if [[ ! -f "$expected/SKILL.md" ]]; then
        _emit_blocker "fatal_missing_skill" "$root/$name" "$expected/SKILL.md"
        continue
      fi

      dest="$target/$root/$name"
      if [[ -L "$dest" ]]; then
        if ! link_points_to "$dest" "$expected" 0; then
          if is_legacy_config_link "$root/$name" "$repo_dir"; then
            _emit_blocker "legacy" "$root/$name" "$(readlink "$dest")"
          else
            _emit_blocker "conflict_symlink" "$root/$name" "$(readlink "$dest")"
          fi
        fi
      elif [[ -d "$dest" ]]; then
        _emit_blocker "conflict_dir" "$root/$name" "existing directory"
      elif [[ -e "$dest" ]]; then
        _emit_blocker "conflict_file" "$root/$name" "existing file"
      fi
    done
  done
}

format_preflight_blocker() {
  local kind="$1"
  local rel="$2"
  local detail="$3"
  case "$kind" in
    fatal_missing_pkg)
      printf 'Missing package directory: %s\n' "$detail"
      ;;
    fatal_duplicate)
      printf 'Conflict: duplicate target path across selected packages: %s\n' "$rel"
      ;;
    fatal_missing_skill)
      printf 'Missing canonical skill: %s\n' "$detail"
      ;;
    legacy)
      printf 'Conflict: legacy dotfiles symlink: %s -> %s\n' "$target/$rel" "$detail"
      ;;
    other_profile)
      printf 'Conflict: target path belongs to another profile package (%s): %s\n' "$detail" "$target/$rel"
      ;;
    parent_symlink)
      printf 'Conflict: parent path is a symlink: %s -> %s\n' "$target/$rel" "$detail"
      ;;
    parent_file)
      printf 'Conflict: parent path is not a directory: %s\n' "$target/$rel"
      ;;
    conflict_symlink)
      printf 'Conflict: symlink points elsewhere: %s -> %s\n' "$target/$rel" "$detail"
      ;;
    conflict_dir)
      printf 'Conflict: existing directory at target path: %s\n' "$target/$rel"
      ;;
    conflict_file)
      printf 'Conflict: existing target path: %s\n' "$target/$rel"
      ;;
  esac
}

print_prospective_links() {
  local pkg pkg_root src rel dest expected root name
  for pkg in "${packages[@]}"; do
    pkg_root="$repo_dir/home/$pkg"
    [[ -d "$pkg_root" ]] || continue
    while IFS= read -r -d '' src; do
      rel="${src#"$pkg_root"/}"
      [[ "$(basename -- "$rel")" == ".DS_Store" ]] && continue
      dest="$target/$rel"
      expected="$repo_dir/home/$pkg/$rel"
      if ! link_points_to "$dest" "$expected" 1; then
        printf 'LINK: %s => %s\n' "$rel" "$expected"
      fi
    done < <(find "$pkg_root" \( -type f -o -type l \) -print0)
  done

  for root in "${SKILL_ROOTS[@]}"; do
    for name in "${selected_skills[@]+"${selected_skills[@]}"}"; do
      expected="$repo_dir/skills/$name"
      if ! is_owned_skill_link "$root" "$name"; then
        printf 'LINK: %s/%s => %s\n' "$root" "$name" "$expected"
      fi
    done
  done
}
