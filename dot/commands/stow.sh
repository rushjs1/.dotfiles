#!/usr/bin/env bash
# `dot stow|restow|unstow <profile> [--backup-conflicts] [--dry-run] [--target DIR]`
# Platform-neutral GNU Stow runner with isolated HOME/CWD and direct 4-root skill links.

_stow_link() {
  local repo_dir="$1" target="$2" profile="$3" dry_run="$4" tmp="$5"; shift 5
  local stow_args=(--dir="$repo_dir/home" --target="$target" --no-folding '--ignore=(^|/)\.DS_Store$') root name exp
  if ((dry_run)); then stow_args+=(--simulate --verbose); fi
  mkdir -p "$tmp/sandbox" || return $?
  # Replace Stow's built-in ignore list so only .DS_Store is skipped (matching inspect.pl).
  printf '\\.DS_Store\n' > "$tmp/sandbox/.stow-global-ignore" || return $?
  ( cd -- "$tmp/sandbox" && HOME="$tmp/sandbox" stow "${stow_args[@]}" --stow "$@" ) || return $?

  dot_inspect missing-skills "$repo_dir" "$target" "$profile" >"$tmp/skills" || return $?
  while IFS= read -r -d '' root && IFS= read -r -d '' name && IFS= read -r -d '' exp; do
    if ((dry_run)); then printf 'LINK: %s/%s => %s\n' "$root" "$name" "$exp"
    else mkdir -p "$target/$root" && ln -s "$exp" "$target/$root/$name" || return $?; fi
  done < "$tmp/skills"
}

cmd_stow() {
  local action="$1"; shift
  case "${1:-}" in help|--help|-h) dot_help "$action"; return 0 ;; esac
  if [[ $# -lt 1 ]]; then dot_usage "$action" >&2; return 2; fi

  local profile="$1" dry_run=0 backup_conflicts=0; TARGET_ARG="$HOME"; shift
  while [[ $# -gt 0 ]]; do
    parse_target_opt "$@" || return $?
    if ((PARSE_SHIFT > 0)); then shift "$PARSE_SHIFT"; continue; fi
    case "$1" in
      --backup-conflicts)
        if [[ "$action" != "restow" ]]; then
          print_err "Unknown option: $1"; dot_usage "$action" >&2; return 2
        fi
        backup_conflicts=1; shift ;;
      --dry-run|-n)   dry_run=1; shift ;;
      help|--help|-h) dot_help "$action"; return 0 ;;
      *) print_err "Unknown option: $1"; dot_usage "$action" >&2; return 2 ;;
    esac
  done

  set_profile_packages "$profile" || return $?
  local repo_dir="$DOTFILES_DIR" target target_flag alt_target
  resolve_target "$TARGET_ARG" || return $?

  dot_mktemp_dir stow || return 1
  local cmd_tmp="$_DOT_CMD_TMP" backup_dir="" verified_client=0 installed_ev conflict msg
  local all_msgs=() hard_kinds=() hard_msgs=() backup_kinds=() backup_rels=()

  if [[ "$action" != "unstow" ]]; then
    if ! command -v stow >/dev/null 2>&1; then
      print_err "GNU Stow is not installed. Install it with 'brew install stow' or 'omarchy pkg add stow'."; return 1
    fi
    if ((backup_conflicts)); then
      refuse_legacy_links "$repo_dir" "$target" "$cmd_tmp/legacy" || {
        (($? == 2)) || print_err "Run dot/bin/dot migrate --apply$target_flag before restowing with --backup-conflicts."
        return 1
      }
      installed_ev="$(dot_inspect profile "$repo_dir" "$target")" || return 1
      if [[ "$installed_ev" == "mixed" ]]; then
        print_err "Mixed profile links detected in $target (both client and full/omarchy links exist)."
        print_err "Unstow one profile first before restowing with --backup-conflicts."
        return 1
      fi
      conflict="$(installed_profile_conflict "$profile" "$installed_ev")"
      if [[ -n "$conflict" ]]; then
        print_err "Target $target currently has $conflict links installed."
        print_err "Run dot/bin/dot unstow $conflict$target_flag before restowing $profile."
        return 1
      fi
    fi

    local allow_dangling=0
    if [[ "$action" == "restow" ]]; then allow_dangling=1; fi
    dot_inspect preflight "$repo_dir" "$target" "$profile" "$allow_dangling" >"$cmd_tmp/preflight" || return 1
    if [[ -s "$cmd_tmp/preflight" ]]; then
      load_preflight_blockers "$cmd_tmp/preflight" "$cmd_tmp/backup-plan"
      if ((backup_conflicts)); then
        if [[ ${#hard_msgs[@]} -gt 0 ]]; then
          for msg in "${hard_msgs[@]}"; do print_err "$msg"; done
          print_err "Blocking paths above require manual review (not backed up automatically)."
          return 1
        fi
        check_backup_root_safe "$target" || return 1
      else
        for msg in "${all_msgs[@]}"; do print_err "$msg"; done
        if [[ "$action" == "restow" && ${#hard_msgs[@]} -eq 0 && ${#backup_rels[@]} -gt 0 ]]; then
          print_err "No files were changed. Move the conflicting paths aside or rerun with: dot/bin/dot restow $profile --backup-conflicts$target_flag"
        fi
        return 1
      fi
    fi
  fi

  if [[ "$action" == "stow" ]]; then
    _stow_link "$repo_dir" "$target" "$profile" "$dry_run" "$cmd_tmp" "${packages[@]}" || return $?
    return 0
  fi

  verified_client="$(dot_inspect verified-client "$repo_dir" "$target")" || return $?
  if [[ "$action" == "unstow" ]]; then
    dot_inspect remove-owned "$repo_dir" "$target" "$profile" cfg 0 "$dry_run" "$verified_client" || return $?
    dot_inspect remove-owned "$repo_dir" "$target" "$profile" skills 0 "$dry_run" "$verified_client" || return $?
    return 0
  fi
  dot_inspect remove-owned "$repo_dir" "$target" "$profile" cfg 1 1 "$verified_client" >"$cmd_tmp/pruned_cfg" || return $?
  dot_inspect remove-owned "$repo_dir" "$target" "$profile" skills 1 1 "$verified_client" >"$cmd_tmp/pruned_sk" || return $?

  if ((dry_run)); then
    if [[ ${#backup_rels[@]} -gt 0 ]]; then print_backup_plan "$target" restow-conflicts; fi
    cat "$cmd_tmp/pruned_cfg" "$cmd_tmp/pruned_sk"
    if [[ -s "$cmd_tmp/pruned_cfg" || ${#backup_rels[@]} -gt 0 ]]; then
      dot_inspect prospective "$repo_dir" "$target" "$profile" || return $?
    else
      _stow_link "$repo_dir" "$target" "$profile" 1 "$cmd_tmp" "${packages[@]}" || return $?
    fi
    return 0
  fi

  if [[ ${#backup_rels[@]} -gt 0 ]]; then
    backup_conflict_paths "$repo_dir" "$target" "$profile" restow-conflicts "$cmd_tmp/backup-plan" "${#backup_rels[@]}" || return 1
    backup_dir="$LAST_BACKUP_DIR"
  fi
  dot_inspect remove-owned "$repo_dir" "$target" "$profile" cfg 1 0 "$verified_client" || return $?
  dot_inspect remove-owned "$repo_dir" "$target" "$profile" skills 1 0 "$verified_client" || return $?
  _stow_link "$repo_dir" "$target" "$profile" 0 "$cmd_tmp" "${packages[@]}" || {
    local link_rc=$?
    if [[ -n "$backup_dir" ]]; then print_err "Linking failed; backed-up files remain preserved in $backup_dir"; fi
    return "$link_rc"
  }
}
