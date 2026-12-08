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
  # Replace Stow's built-in ignore list so only .DS_Store is skipped (matching inspect.pl).
  printf '\\.DS_Store\n' > "$sandbox/.stow-global-ignore" || return $?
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
  local cmd_tmp="$_DOT_CMD_TMP" rel stale_cfg=0 backup_dir="" verified_client=0
  local hard_msgs=() backup_rels=() backup_kinds=() all_msgs=()

  if [[ "$action" != "unstow" ]]; then
    if ! command -v stow >/dev/null 2>&1; then
      print_err "GNU Stow is not installed. Install it with 'brew install stow' or 'omarchy pkg add stow'."; return 1
    fi
    if [[ "$action" == "restow" ]] && ((backup_conflicts)); then
      dot_inspect "$cmd_tmp/legacy" legacy-config "$repo_dir" "$target" || return 1
      local legacy_links=() leg_rel
      while IFS= read -r -d '' leg_rel; do legacy_links+=("$leg_rel"); done < "$cmd_tmp/legacy"
      if [[ ${#legacy_links[@]} -gt 0 ]]; then
        print_err "Legacy dotfiles symlinks detected in $target:"
        for leg_rel in "${legacy_links[@]}"; do printf '  %s -> %s\n' "$leg_rel" "$(readlink "$target/$leg_rel")" >&2; done
        print_err "Run dot/bin/dot migrate --apply$target_flag before restowing with --backup-conflicts."
        return 1
      fi
      local installed_ev installed_name=""
      installed_ev="$(dot_inspect - profile "$repo_dir" "$target")" || return 1
      if [[ "$installed_ev" == "mixed" ]]; then
        print_err "Mixed profile links detected in $target (both client and full/omarchy links exist)."
        print_err "Unstow one profile first before restowing with --backup-conflicts."
        return 1
      fi
      case "$profile:$installed_ev" in
        personal:client|omarchy:client) installed_name="client" ;;
        client:full)                    installed_name="personal" ;;
        client:omarchy|personal:omarchy) installed_name="omarchy" ;;
      esac
      if [[ -n "$installed_name" ]]; then
        print_err "Target $target currently has $installed_name links installed."
        print_err "Run dot/bin/dot unstow $installed_name$target_flag before restowing $profile."
        return 1
      fi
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
      # Capture client profile evidence and verify stale-link readability BEFORE moving any backup.
      verified_client="$(dot_inspect - verified-client "$repo_dir" "$target")" || return $?
      dot_inspect "$cmd_tmp/pruned_cfg" remove-owned "$repo_dir" "$target" "$profile" cfg 1 1 "$verified_client" || return $?
      dot_inspect "$cmd_tmp/pruned_sk" remove-owned "$repo_dir" "$target" "$profile" skills 1 1 "$verified_client" || return $?
      if [[ -s "$cmd_tmp/pruned_cfg" ]]; then stale_cfg=1; fi

      if ((dry_run)); then
        if [[ ${#backup_rels[@]} -gt 0 ]]; then
          print_plan "Would back up ${#backup_rels[@]} conflicting path(s) to $target/.dotfiles-backups/restow-conflicts-<timestamp>/"
          for ((idx = 0; idx < ${#backup_rels[@]}; idx++)); do
            printf '  WOULD BACK UP: %s (%s)\n' "${backup_rels[$idx]}" "${backup_kinds[$idx]}"
          done
        fi
        if ((stale_cfg)); then cat "$cmd_tmp/pruned_cfg"; fi
        if [[ -s "$cmd_tmp/pruned_sk" ]]; then cat "$cmd_tmp/pruned_sk"; fi
        if ((stale_cfg)) || [[ ${#backup_rels[@]} -gt 0 ]]; then
          dot_inspect - prospective "$repo_dir" "$target" "$profile" || return $?
        else
          _run_isolated_stow "$cmd_tmp/sandbox" "$repo_dir" "$target" 1 "${packages[@]}" || return $?
          _stow_apply_skills "$repo_dir" "$target" "$profile" 1 "$cmd_tmp/skills" || return $?
        fi
      else
        if [[ ${#backup_rels[@]} -gt 0 ]]; then
          backup_conflict_paths "$repo_dir" "$target" "$profile" restow-conflicts "$cmd_tmp/backup-plan" "${#backup_rels[@]}" || return 1
          backup_dir="$LAST_BACKUP_DIR"
        fi
        dot_inspect - remove-owned "$repo_dir" "$target" "$profile" cfg 1 0 "$verified_client" || return $?
        dot_inspect - remove-owned "$repo_dir" "$target" "$profile" skills 1 0 "$verified_client" || return $?
        local link_rc=0
        _run_isolated_stow "$cmd_tmp/sandbox" "$repo_dir" "$target" 0 "${packages[@]}" || link_rc=$?
        if ((link_rc == 0)); then
          _stow_apply_skills "$repo_dir" "$target" "$profile" 0 "$cmd_tmp/skills" || link_rc=$?
        fi
        if ((link_rc != 0)); then
          if [[ -n "$backup_dir" ]]; then print_err "Linking failed; backed-up files remain preserved in $backup_dir"; fi
          return "$link_rc"
        fi
      fi
      ;;
    unstow)
      verified_client="$(dot_inspect - verified-client "$repo_dir" "$target")" || return $?
      dot_inspect - remove-owned "$repo_dir" "$target" "$profile" cfg 0 "$dry_run" "$verified_client" || return $?
      dot_inspect - remove-owned "$repo_dir" "$target" "$profile" skills 0 "$dry_run" "$verified_client" || return $?
      ;;
  esac
}
