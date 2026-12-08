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
      help|--help|-h)     dot_help init; return 0 ;;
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

  local repo_dir="$DOTFILES_DIR" target target_flag alt_target profile
  resolve_target "$TARGET_ARG" || return $?
  resolve_host_profile "$repo_dir" "$target" "$target_flag" "$explicit_profile" || return $?
  profile="$RESOLVED_PROFILE"

  dot_mktemp_dir init || return 1
  local cmd_tmp="$_DOT_CMD_TMP"

  # 0. Pre-flight inventory BEFORE any package call or target mutation.
  refuse_legacy_links "$repo_dir" "$target" "$cmd_tmp/legacy" || {
    (($? == 2)) || printf 'Preview with: dot/bin/dot migrate%s\nApply with:   dot/bin/dot migrate --apply%s\nThen rerun:   dot/bin/dot init %s%s\n' \
      "$target_flag" "$target_flag" "$profile" "$target_flag" >&2
    return 1
  }

  local all_msgs hard_kinds hard_msgs backup_kinds backup_rels idx msg fatal_msgs=() other_msgs=() manual_msgs=() legacy=0
  dot_inspect preflight "$repo_dir" "$target" "$profile" 1 >"$cmd_tmp/preflight" || return 1
  load_preflight_blockers "$cmd_tmp/preflight" "$cmd_tmp/backup-plan"
  for ((idx = 0; idx < ${#hard_kinds[@]}; idx++)); do
    case "${hard_kinds[$idx]}" in
      fatal_*)       fatal_msgs+=("${hard_msgs[$idx]}") ;;
      other_profile) other_msgs+=("${hard_msgs[$idx]}") ;;
      legacy)        legacy=1 ;;
      *)             manual_msgs+=("${hard_msgs[$idx]}") ;;
    esac
  done
  if [[ ${#fatal_msgs[@]} -gt 0 ]];  then for msg in "${fatal_msgs[@]}";  do print_err "$msg"; done; return 1; fi
  if [[ ${#other_msgs[@]} -gt 0 ]];  then for msg in "${other_msgs[@]}";  do print_err "$msg"; done; print_err "Unstow the existing profile before initializing $profile."; return 1; fi
  if ((legacy)); then print_err "Legacy dotfiles symlinks block initialization. Run dot/bin/dot migrate --apply$target_flag first."; return 1; fi
  if [[ ${#manual_msgs[@]} -gt 0 ]]; then for msg in "${manual_msgs[@]}"; do print_err "$msg"; done; print_err "Blocking directories or shared parent paths above require manual review (not backed up automatically)."; return 1; fi

  # Verify stale-link scan readability BEFORE prompts, packages, or any backup moves.
  local init_verified_client
  init_verified_client="$(dot_inspect verified-client "$repo_dir" "$target")" || return 1
  dot_inspect remove-owned "$repo_dir" "$target" "$profile" cfg 1 1 "$init_verified_client" >/dev/null || return 1
  dot_inspect remove-owned "$repo_dir" "$target" "$profile" skills 1 1 "$init_verified_client" >/dev/null || return 1

  if [[ ${#backup_rels[@]} -gt 0 ]]; then
    if ((backup_conflicts == 0)); then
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
    check_backup_root_safe "$target" || return 1
    if ((dry_run)); then print_backup_plan "$target" init-conflicts; fi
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

  # 3. Back up conflicting files, foreign symlinks, and real skill directories safely.
  local backup_dir=""
  if ((dry_run == 0)) && [[ ${#backup_rels[@]} -gt 0 ]]; then
    backup_conflict_paths "$repo_dir" "$target" "$profile" init-conflicts "$cmd_tmp/backup-plan" "${#backup_rels[@]}" || return 1
    backup_dir="$LAST_BACKUP_DIR"
  fi

  # 4. Link configs and agent skills.
  if ((dry_run)); then
    if [[ ${#backup_rels[@]} -gt 0 ]] || ! command -v stow >/dev/null 2>&1; then
      dot_inspect prospective "$repo_dir" "$target" "$profile" || return 1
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
        local sites_in=""
        if [[ -z "${SITES_DIR:-}" && -t 0 ]]; then
          read -r -p "Where should Valet park sites? [$target/sites] " sites_in || sites_in=""
        fi
        SITES_DIR="${SITES_DIR:-${sites_in:-$target/sites}}"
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
