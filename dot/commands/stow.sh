#!/usr/bin/env bash
# `dot stow|restow|unstow <profile> [--dry-run] [--target DIR]`
# Platform-neutral GNU Stow runner with isolated HOME/CWD and direct 4-root skill links.

_stow_apply_skills() {
  local repo_dir="$1" target="$2" profile="$3" dry_run="$4" out="$5" root name exp
  dot_inspect "$out" missing-skills "$repo_dir" "$target" "$profile" || return 1
  while IFS= read -r -d '' root && IFS= read -r -d '' name && IFS= read -r -d '' exp; do
    if ((dry_run)); then printf 'LINK: %s/%s => %s\n' "$root" "$name" "$exp"
    else mkdir -p "$target/$root"; ln -s "$exp" "$target/$root/$name"; fi
  done < "$out"
}

_run_isolated_stow() {
  local sandbox="$1" repo_dir="$2" target="$3" dry_run="$4"; shift 4
  local stow_args=(--dir="$repo_dir/home" --target="$target" --no-folding '--ignore=(^|/)\.DS_Store$')
  if ((dry_run)); then stow_args+=(--simulate --verbose); fi
  mkdir -p "$sandbox"
  ( cd -- "$sandbox" && HOME="$sandbox" stow "${stow_args[@]}" --stow "$@" )
}

cmd_stow() {
  local action="$1"; shift
  case "${1:-}" in help|--help|-h) dot_usage stow; return 0 ;; esac
  if [[ $# -lt 1 ]]; then dot_usage stow >&2; return 2; fi

  local profile="$1" dry_run=0; TARGET_ARG="$HOME"; shift
  while [[ $# -gt 0 ]]; do
    parse_target_opt "$@" || return $?
    if ((PARSE_SHIFT > 0)); then shift "$PARSE_SHIFT"; continue; fi
    case "$1" in
      --dry-run|-n)   dry_run=1; shift ;;
      help|--help|-h) dot_usage stow; return 0 ;;
      *) print_err "Unknown option: $1"; dot_usage stow >&2; return 2 ;;
    esac
  done

  set_profile_packages "$profile" || return $?
  require_existing_dir "$TARGET_ARG" "Target" || return $?
  local repo_dir="$DOTFILES_DIR" target
  target="$(resolve_dir_x "$TARGET_ARG")"; target="${target%$'\nx'}"

  dot_mktemp_dir stow
  local cmd_tmp="$_DOT_CMD_TMP" rel stale_cfg=0

  if [[ "$action" != "unstow" ]]; then
    if ! command -v stow >/dev/null 2>&1; then
      print_err "GNU Stow is not installed. Install it with 'brew install stow' or 'omarchy pkg add stow'."; return 1
    fi
    local allow_dangling=0
    if [[ "$action" == "restow" ]]; then allow_dangling=1; fi
    dot_inspect "$cmd_tmp/preflight" preflight "$repo_dir" "$target" "$profile" "$allow_dangling" || return 1
    if [[ -s "$cmd_tmp/preflight" ]]; then
      local kind detail
      while IFS= read -r -d '' kind && IFS= read -r -d '' rel && IFS= read -r -d '' detail; do
        print_err "$(format_preflight_blocker "$kind" "$rel" "$detail")"
      done < "$cmd_tmp/preflight"
      return 1
    fi
  fi

  case "$action" in
    stow)
      _run_isolated_stow "$cmd_tmp/sandbox" "$repo_dir" "$target" "$dry_run" "${packages[@]}" || return 1
      _stow_apply_skills "$repo_dir" "$target" "$profile" "$dry_run" "$cmd_tmp/skills" || return 1
      ;;
    restow)
      dot_inspect "$cmd_tmp/stale-cfg" owned-links "$repo_dir" "$target" "$profile" 1 || return 1
      while IFS= read -r -d '' rel; do
        stale_cfg=1
        if ((dry_run)); then printf 'PRUNE: %s\n' "$rel"; else rm -- "$target/$rel"; fi
      done < "$cmd_tmp/stale-cfg"
      dot_inspect "$cmd_tmp/stale-sk" owned-skills "$repo_dir" "$target" "$profile" 1 || return 1
      while IFS= read -r -d '' rel; do
        if ((dry_run)); then printf 'PRUNE: %s\n' "$rel"; else rm -- "$target/$rel"; fi
      done < "$cmd_tmp/stale-sk"

      if ((dry_run && stale_cfg)); then
        dot_inspect - prospective "$repo_dir" "$target" "$profile" || return 1
      else
        _run_isolated_stow "$cmd_tmp/sandbox" "$repo_dir" "$target" "$dry_run" "${packages[@]}" || return 1
        _stow_apply_skills "$repo_dir" "$target" "$profile" "$dry_run" "$cmd_tmp/skills" || return 1
      fi
      ;;
    unstow)
      dot_inspect "$cmd_tmp/owned-cfg" owned-links "$repo_dir" "$target" "$profile" 0 || return 1
      dot_inspect "$cmd_tmp/owned-sk" owned-skills "$repo_dir" "$target" "$profile" 0 || return 1
      for f in "$cmd_tmp/owned-cfg" "$cmd_tmp/owned-sk"; do
        while IFS= read -r -d '' rel; do
          if ((dry_run)); then printf 'UNLINK: %s\n' "$rel"; else rm -- "$target/$rel"; fi
        done < "$f"
      done
      ;;
  esac
}
