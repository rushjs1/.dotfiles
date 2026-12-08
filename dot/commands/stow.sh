#!/usr/bin/env bash
# `dot stow|restow|unstow <profile> [--backup-conflicts] [--dry-run] [--target DIR]`
# Platform-neutral GNU Stow runner with isolated HOME/CWD and direct 4-root skill links.

_stow_apply_skills() {
  local repo_dir="$1" target="$2" profile="$3" dry_run="$4" out="$5" root name exp
  dot_inspect "$out" missing-skills "$repo_dir" "$target" "$profile" || return $?
  while IFS= read -r -d '' root && IFS= read -r -d '' name && IFS= read -r -d '' exp; do
    if ((dry_run)); then printf 'LINK: %s/%s => %s\n' "$root" "$name" "$exp"
    else
      mkdir -p "$target/$root" || return $?
      ln -s "$exp" "$target/$root/$name" || return $?
    fi
  done < "$out"
}

_run_isolated_stow() {
  local sandbox="$1" repo_dir="$2" target="$3" dry_run="$4"; shift 4
  local stow_args=(--dir="$repo_dir/home" --target="$target" --no-folding '--ignore=(^|/)\.DS_Store$')
  if ((dry_run)); then stow_args+=(--simulate --verbose); fi
  mkdir -p "$sandbox" || return $?
  ( cd -- "$sandbox" && HOME="$sandbox" stow "${stow_args[@]}" --stow "$@" )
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
  require_existing_dir "$TARGET_ARG" "Target" || return $?
  local repo_dir="$DOTFILES_DIR" target target_flag
  target="$(resolve_dir_x "$TARGET_ARG")" || return 1
  target="${target%$'\nx'}"
  target_flag="$(format_target_flag "$target")"

  dot_mktemp_dir stow || return 1
  local cmd_tmp="$_DOT_CMD_TMP" rel stale_cfg=0 backup_dir=""
  local hard_msgs=() backup_rels=() backup_kinds=() all_msgs=()

  if [[ "$action" != "unstow" ]]; then
    if ! command -v stow >/dev/null 2>&1; then
      print_err "GNU Stow is not installed. Install it with 'brew install stow' or 'omarchy pkg add stow'."; return 1
    fi
    local allow_dangling=0
    if [[ "$action" == "restow" ]]; then allow_dangling=1; fi
    dot_inspect "$cmd_tmp/preflight" preflight "$repo_dir" "$target" "$profile" "$allow_dangling" || return 1
    if [[ -s "$cmd_tmp/preflight" ]]; then
      local kind detail msg idx
      : > "$cmd_tmp/backup-plan"
      while IFS= read -r -d '' kind && IFS= read -r -d '' rel && IFS= read -r -d '' detail; do
        msg="$(format_preflight_blocker "$kind" "$rel" "$detail")"
        all_msgs+=("$msg")
        if is_backupable_blocker_kind "$kind"; then
          backup_rels+=("$rel"); backup_kinds+=("$kind")
          printf '%s\0%s\0' "$kind" "$rel" >> "$cmd_tmp/backup-plan"
        else
          hard_msgs+=("$msg")
        fi
      done < "$cmd_tmp/preflight"

      if [[ "$action" == "restow" ]] && ((backup_conflicts)); then
        if [[ ${#hard_msgs[@]} -gt 0 ]]; then
          for msg in "${hard_msgs[@]}"; do print_err "$msg"; done
          print_err "Blocking paths above require manual review (not backed up automatically)."
          return 1
        fi
        check_backup_root_safe "$target" || return 1
        if ((dry_run)) && [[ ${#backup_rels[@]} -gt 0 ]]; then
          print_plan "Would back up ${#backup_rels[@]} conflicting path(s) to $target/.dotfiles-backups/restow-conflicts-<timestamp>/"
          for ((idx = 0; idx < ${#backup_rels[@]}; idx++)); do
            printf '  WOULD BACK UP: %s (%s)\n' "${backup_rels[$idx]}" "${backup_kinds[$idx]}"
          done
        fi
      else
        for msg in "${all_msgs[@]}"; do print_err "$msg"; done
        if [[ "$action" == "restow" && ${#hard_msgs[@]} -eq 0 && ${#backup_rels[@]} -gt 0 ]]; then
          print_err "No files were changed. Move the conflicting paths aside or rerun with: dot/bin/dot restow $profile --backup-conflicts$target_flag"
        fi
        return 1
      fi
    fi
  fi

  case "$action" in
    stow)
      _run_isolated_stow "$cmd_tmp/sandbox" "$repo_dir" "$target" "$dry_run" "${packages[@]}" || return $?
      _stow_apply_skills "$repo_dir" "$target" "$profile" "$dry_run" "$cmd_tmp/skills" || return $?
      ;;
    restow)
      if ((dry_run == 0)) && [[ ${#backup_rels[@]} -gt 0 ]]; then
        backup_conflict_paths "$repo_dir" "$target" "$profile" restow-conflicts "$cmd_tmp/backup-plan" "${#backup_rels[@]}" || return 1
        backup_dir="$LAST_BACKUP_DIR"
      fi
      dot_inspect "$cmd_tmp/pruned" remove-owned "$repo_dir" "$target" "$profile" cfg 1 "$dry_run" || return $?
      if [[ -s "$cmd_tmp/pruned" ]]; then stale_cfg=1; cat "$cmd_tmp/pruned"; fi
      dot_inspect - remove-owned "$repo_dir" "$target" "$profile" skills 1 "$dry_run" || return $?
      if ((dry_run)) && { ((stale_cfg)) || [[ ${#backup_rels[@]} -gt 0 ]]; }; then
        dot_inspect - prospective "$repo_dir" "$target" "$profile" || return $?
      else
        local link_rc=0
        _run_isolated_stow "$cmd_tmp/sandbox" "$repo_dir" "$target" "$dry_run" "${packages[@]}" || link_rc=$?
        if ((link_rc == 0)); then
          _stow_apply_skills "$repo_dir" "$target" "$profile" "$dry_run" "$cmd_tmp/skills" || link_rc=$?
        fi
        if ((link_rc != 0)); then
          if [[ -n "$backup_dir" ]]; then print_err "Linking failed; backed-up files remain preserved in $backup_dir"; fi
          return "$link_rc"
        fi
      fi
      ;;
    unstow)
      dot_inspect - remove-owned "$repo_dir" "$target" "$profile" cfg 0 "$dry_run" || return $?
      dot_inspect - remove-owned "$repo_dir" "$target" "$profile" skills 0 "$dry_run" || return $?
      ;;
  esac
}
