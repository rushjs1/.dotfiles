#!/usr/bin/env bash
# `dot init [personal|omarchy|client] [--backup-conflicts] [--skip-packages] [--skip-git] [--with-valet] [--dry-run] [--target DIR]`
# Idempotent new-machine bootstrap: preflight, safe conflict backups, packages, links, runtime, and local Git setup.

cmd_init() {
  local explicit_profile="" backup_conflicts=0 skip_packages=0 skip_git=0 with_valet=0 dry_run=0
  TARGET_ARG="$HOME"
  while [[ $# -gt 0 ]]; do
    parse_target_opt "$@" || return $?
    if ((PARSE_SHIFT > 0)); then shift "$PARSE_SHIFT"; continue; fi
    case "$1" in
      help|--help|-h)     dot_usage init; return 0 ;;
      --backup-conflicts) backup_conflicts=1; shift ;;
      --skip-packages)    skip_packages=1; shift ;;
      --skip-git)         skip_git=1; shift ;;
      --with-valet)       with_valet=1; shift ;;
      --dry-run|-n)       dry_run=1; shift ;;
      -*) print_err "Unknown option: $1"; dot_usage init >&2; return 2 ;;
      *)
        [[ -z "$explicit_profile" ]] || { print_err "Unexpected argument: $1"; dot_usage init >&2; return 2; }
        explicit_profile="$1"; shift ;;
    esac
  done
  require_existing_dir "$TARGET_ARG" "Target" || return $?

  local repo_dir="$DOTFILES_DIR" target target_flag alt_target=0 profile
  target="$(resolve_dir_x "$TARGET_ARG")" || return 1
  target="${target%$'\nx'}"
  target_flag="$(format_target_flag "$target")"
  if is_alternate_target "$target"; then alt_target=1; fi

  resolve_host_profile "$repo_dir" "$target" "$explicit_profile" || return $?
  profile="$RESOLVED_PROFILE"

  dot_mktemp_dir init || return 1
  local cmd_tmp="$_DOT_CMD_TMP"

  # 0. Pre-flight inventory BEFORE any package call or target mutation.
  dot_inspect "$cmd_tmp/legacy" legacy-config "$repo_dir" "$target" || return 1
  local legacy_links=() leg_rel
  while IFS= read -r -d '' leg_rel; do legacy_links+=("$leg_rel"); done < "$cmd_tmp/legacy"
  if [[ ${#legacy_links[@]} -gt 0 ]]; then
    print_err "Legacy dotfiles symlinks detected in $target:"
    for leg_rel in "${legacy_links[@]}"; do printf '  %s -> %s\n' "$leg_rel" "$(readlink "$target/$leg_rel")" >&2; done
    printf 'Preview with: dot/bin/dot migrate%s\nApply with:   dot/bin/dot migrate --apply%s\nThen rerun:   dot/bin/dot init %s%s\n' \
      "$target_flag" "$target_flag" "$profile" "$target_flag" >&2
    return 1
  fi

  dot_inspect "$cmd_tmp/preflight" preflight "$repo_dir" "$target" "$profile" 1 || return 1
  local fatal_msgs=() other_msgs=() manual_msgs=() backup_rels=() backup_kinds=()
  local b_kind b_rel b_detail msg idx
  while IFS= read -r -d '' b_kind && IFS= read -r -d '' b_rel && IFS= read -r -d '' b_detail; do
    msg="$(format_preflight_blocker "$b_kind" "$b_rel" "$b_detail")"
    case "$b_kind" in
      fatal_*)       fatal_msgs+=("$msg") ;;
      other_profile) other_msgs+=("$msg") ;;
      legacy)        legacy_links+=("$b_rel") ;;
      conflict_dir)  manual_msgs+=("$msg") ;;
      conflict_file|conflict_symlink|parent_file|parent_symlink)
        backup_rels+=("$b_rel"); backup_kinds+=("$b_kind") ;;
    esac
  done < "$cmd_tmp/preflight"

  if [[ ${#fatal_msgs[@]} -gt 0 ]];  then for msg in "${fatal_msgs[@]}";  do print_err "$msg"; done; return 1; fi
  if [[ ${#other_msgs[@]} -gt 0 ]];  then for msg in "${other_msgs[@]}";  do print_err "$msg"; done; print_err "Unstow the existing profile before initializing $profile."; return 1; fi
  if [[ ${#legacy_links[@]} -gt 0 ]]; then print_err "Legacy dotfiles symlinks block initialization. Run dot/bin/dot migrate --apply$target_flag first."; return 1; fi
  if [[ ${#manual_msgs[@]} -gt 0 ]]; then for msg in "${manual_msgs[@]}"; do print_err "$msg"; done; print_err "Existing directories at managed target paths require manual review (not backed up automatically)."; return 1; fi

  if [[ ${#backup_rels[@]} -gt 0 ]]; then
    if ((dry_run && backup_conflicts)); then
      check_backup_root_safe "$target" || return 1
      print_plan "Would back up ${#backup_rels[@]} conflicting path(s) to $target/.dotfiles-backups/init-conflicts-<timestamp>/"
      for ((idx = 0; idx < ${#backup_rels[@]}; idx++)); do
        printf '  WOULD BACK UP: %s (%s)\n' "${backup_rels[$idx]}" "${backup_kinds[$idx]}"
      done
    elif ((backup_conflicts == 0)); then
      print_err "Conflicting paths found in $target:"
      for ((idx = 0; idx < ${#backup_rels[@]}; idx++)); do
        printf '  %s (%s)\n' "$target/${backup_rels[$idx]}" "${backup_kinds[$idx]}" >&2
      done
      if ((dry_run == 0)) && [[ -t 0 && -t 1 ]]; then
        if confirm "Back up these ${#backup_rels[@]} path(s) to $target/.dotfiles-backups/ and continue?"; then
          backup_conflicts=1
        else
          print_err "Aborted; no files were changed."; return 1
        fi
      else
        print_err "No files were changed. Move the conflicting paths aside or rerun with: dot/bin/dot init $profile --backup-conflicts$target_flag"
        return 1
      fi
    fi
    if ((dry_run == 0)); then check_backup_root_safe "$target" || return 1; fi
  fi

  # 1. Platform packages.
  run_platform_packages init "$profile" "$repo_dir" "$target" "$alt_target" "$skip_packages" "$dry_run" || return $?

  # 2. Verify GNU Stow before moving any backups.
  if ! command -v stow >/dev/null 2>&1; then
    if ((dry_run && skip_packages == 0 && alt_target == 0)); then
      print_plan "GNU Stow is not installed yet (would be installed in package step); showing prospective links"
    else
      print_err "GNU Stow did not install, so no settings were linked. Fix the errors above and rerun."; return 1
    fi
  fi

  # 3. Back up conflicting regular files and foreign symlinks safely.
  local backup_dir="" moved=0 rel status_item dst
  if ((dry_run == 0)) && [[ ${#backup_rels[@]} -gt 0 ]]; then
    backup_dir="$(make_backup_dir "$target" init-conflicts)" || return 1
    backup_dir="${backup_dir%x}"
    if [[ -z "$backup_dir" || ! -d "$backup_dir" ]]; then
      print_err "Failed to create backup directory in $target"; return 1
    fi
    print_step "Backing up ${#backup_rels[@]} conflicting path(s) to $backup_dir"

    for rel in "${backup_rels[@]}"; do
      status_item="$(dot_inspect - check-backup-item "$repo_dir" "$target" "$rel")" || return 1
      case "$status_item" in
        missing)      continue ;;
        bad_ancestor) print_err "Backup aborted: unexpected blocking parent above $rel (completed $moved backup(s) remain in $backup_dir)"; return 1 ;;
        owned_link)   print_err "Backup aborted: $rel is an owned Stow link (completed $moved backup(s) remain in $backup_dir)"; return 1 ;;
        real_dir)     print_err "Backup aborted: $rel is a real directory (completed $moved backup(s) remain in $backup_dir)"; return 1 ;;
      esac
      dst="$backup_dir/$rel"
      if ! mkdir -p -- "${dst%/*}" || ! mv -- "$target/$rel" "$dst"; then
        print_err "Backup failed while moving $rel ($moved completed backup(s) remain in $backup_dir)"; return 1
      fi
      moved=$((moved + 1))
      printf '  BACKED UP: %s -> %s\n' "$rel" "$dst"
    done
  fi

  # 4. Link configs and agent skills.
  if ((dry_run)); then
    if [[ ${#backup_rels[@]} -gt 0 ]] || ! command -v stow >/dev/null 2>&1; then
      dot_inspect - prospective "$repo_dir" "$target" "$profile" || return 1
    else
      run_sub_dot restow "$profile" --dry-run --target "$target" || return 1
    fi
    print_ok "Dry run complete (no files changed)"
    return 0
  fi

  print_step "Linking $profile configs and agent skills"
  if ! run_sub_dot restow "$profile" --target "$target"; then
    if [[ -n "$backup_dir" ]]; then print_err "Linking failed; backed-up files remain preserved in $backup_dir"; fi
    return 1
  fi
  print_ok "Linked $profile configs and agent skills"
  if ((BUNDLE_FAILED)); then
    print_err "Some Homebrew packages did not install. Settings are linked; fix the errors above and rerun."; return 1
  fi

  # 5. Platform post-link steps.
  if ((alt_target == 0)); then
    if [[ "$profile" == "omarchy" ]]; then
      refresh_omarchy_fonts "$target"
    elif [[ "$profile" == "personal" ]]; then
      export NVM_DIR="$target/.nvm"
      local nvm_ver="v0.40.4"
      if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
        if ! command -v curl >/dev/null 2>&1; then
          print_err "curl is required to install NVM. Settings are linked; install curl and rerun."; return 1
        fi
        print_step "Installing NVM $nvm_ver"
        ( export PROFILE=/dev/null; run_remote_installer "NVM" "https://raw.githubusercontent.com/nvm-sh/nvm/$nvm_ver/install.sh" bash ) || return $?
      fi
      # shellcheck disable=SC1091
      source "$NVM_DIR/nvm.sh"
      nvm install --lts
      nvm alias default 'lts/*'

      if ((with_valet)) || [[ "${INSTALL_VALET:-0}" == "1" ]]; then
        print_step "Installing Valet"
        composer global require laravel/valet
        valet install
        local default_sites="$target/sites" sites_in=""
        if [[ -z "${SITES_DIR:-}" && -t 0 ]]; then
          read -r -p "Where should Valet park sites? [$default_sites] " sites_in || sites_in=""
          SITES_DIR="${sites_in:-$default_sites}"
        else
          SITES_DIR="${SITES_DIR:-$default_sites}"
        fi
        mkdir -p "$SITES_DIR"
        ( cd -- "$SITES_DIR" && valet park )
      else
        print_skip "Skipping Valet install. Run with --with-valet or INSTALL_VALET=1 to enable it."
      fi
    fi
  fi

  # 6. Local Git identity setup.
  if ((skip_git)); then print_skip "Skipping local Git identity check (--skip-git)"
  else setup_local_git_identity "$repo_dir" "$target"; fi
  print_ok "Completed"
}
