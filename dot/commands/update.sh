#!/usr/bin/env bash
# `dot update [personal|omarchy|client] [--skip-pull] [--skip-packages] [--dry-run] [--target DIR]`
# Safe fast-forward pull, post-pull preflight, package refresh, restow, and post-update doctor.

_check_ignored_incoming_collisions() {
  local repo_dir="$1" upstream="$2" work_tmp="$3"
  local tmp_ign="$work_tmp/ign" tmp_inc="$work_tmp/inc" tmp_hits="$work_tmp/hits" perl_rc=0

  GIT_OPTIONAL_LOCKS=0 git -C "$repo_dir" ls-files --others --ignored --exclude-standard -z >"$tmp_ign" \
    || { print_err "Failed to inspect ignored files in $repo_dir."; return 2; }
  GIT_OPTIONAL_LOCKS=0 git -C "$repo_dir" diff --name-only -z HEAD "$upstream" >"$tmp_inc" \
    || { print_err "Failed to inspect incoming upstream paths in $repo_dir."; return 2; }

  perl -e '
    my ($f1, $f2) = @ARGV; local $/;
    open my $h1, "<", $f1 or exit 2; my @ign = grep { length } split /\0/, <$h1>;
    open my $h2, "<", $f2 or exit 2; my @inc = grep { length } split /\0/, <$h2>;
    exit 0 unless @ign && @inc;
    my (%seen, @hits);
    for my $a (@ign) {
      for my $b (@inc) {
        push @hits, $a if ($a eq $b || index("$b/", "$a/") == 0 || index("$a/", "$b/") == 0) && !$seen{$a}++;
      }
    }
    exit 0 unless @hits;
    for my $h (@hits) { (my $d = $h) =~ s/\n/\\n/g; print "$d\n"; }
    exit 3;
  ' -- "$tmp_ign" "$tmp_inc" >"$tmp_hits" || perl_rc=$?

  if [[ $perl_rc -eq 3 ]]; then
    print_err "Incoming upstream changes would overwrite ignored local file(s) in $repo_dir:"
    cat "$tmp_hits" >&2
    print_err "Move or remove those ignored file(s), or rerun with --skip-pull."; return 1
  elif [[ $perl_rc -ne 0 ]]; then
    print_err "Failed to compare ignored files against incoming upstream paths in $repo_dir."; return 2
  fi
}

cmd_update() {
  local explicit_profile="" skip_pull=0 skip_packages=0 dry_run=0
  TARGET_ARG="$HOME"
  while [[ $# -gt 0 ]]; do
    parse_target_opt "$@" || return $?
    if ((PARSE_SHIFT > 0)); then shift "$PARSE_SHIFT"; continue; fi
    case "$1" in
      help|--help|-h)  dot_usage update; return 0 ;;
      --skip-pull)     skip_pull=1; shift ;;
      --skip-packages) skip_packages=1; shift ;;
      --dry-run|-n)    dry_run=1; shift ;;
      -*) print_err "Unknown option: $1"; dot_usage update >&2; return 2 ;;
      *)
        [[ -z "$explicit_profile" ]] || { print_err "Unexpected argument: $1"; dot_usage update >&2; return 2; }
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

  dot_mktemp_dir update || return 1
  local cmd_tmp="$_DOT_CMD_TMP"

  # 1. Fast-forward pull with strict dirty, deleted-branch, and ignored-collision guards.
  local head_advanced=0 new_head=""
  if ((skip_pull)); then
    print_skip "Skipping git pull (--skip-pull)"
  elif ! command -v git >/dev/null 2>&1; then
    print_err "git is required to update the repository. Install git or pass --skip-pull."; return 1
  elif [[ ! -e "$repo_dir/.git" && ! -L "$repo_dir/.git" ]]; then
    print_warn "$repo_dir is not the root of a Git checkout; skipping pull and refreshing from local files"
  else
    local top_raw top_dir git_status branch_ref upstream_ref=""
    if ! top_raw="$(GIT_OPTIONAL_LOCKS=0 git -C "$repo_dir" rev-parse --show-toplevel 2>&1 && printf x)"; then
      print_err "Failed to inspect Git checkout at $repo_dir:"; printf '%s\n' "$top_raw" >&2; return 1
    fi
    top_dir="$(resolve_dir_x "${top_raw%$'\nx'}")" || return 1
    top_dir="${top_dir%$'\nx'}"
    if [[ "$top_dir" != "$repo_dir" ]]; then
      print_err "Failed to verify Git checkout root at $repo_dir (resolved to $top_dir)."; return 1
    fi
    if ! git_status="$(GIT_OPTIONAL_LOCKS=0 git -C "$repo_dir" status --porcelain --untracked-files=normal 2>&1)"; then
      print_err "Failed to inspect Git status in $repo_dir:"; printf '%s\n' "$git_status" >&2; return 1
    fi
    if [[ -n "$git_status" ]]; then
      print_err "Dotfiles repository has uncommitted or untracked changes in $repo_dir:"
      printf '%s\n' "$git_status" >&2
      print_err "Commit or stash them, or rerun with: dot/bin/dot update $profile --skip-pull$target_flag"; return 1
    fi

    branch_ref="$(GIT_OPTIONAL_LOCKS=0 git -C "$repo_dir" symbolic-ref -q HEAD 2>/dev/null || true)"
    if [[ -n "$branch_ref" ]]; then
      upstream_ref="$(GIT_OPTIONAL_LOCKS=0 git -C "$repo_dir" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)"
    fi

    if [[ -z "$branch_ref" || -z "$upstream_ref" ]]; then
      print_warn "Detached HEAD or no upstream tracking branch; skipping pull and refreshing local checkout"
    elif ((dry_run)); then
      if ! GIT_OPTIONAL_LOCKS=0 git -C "$repo_dir" merge-base --is-ancestor "$upstream_ref" HEAD 2>/dev/null \
        && GIT_OPTIONAL_LOCKS=0 git -C "$repo_dir" merge-base --is-ancestor HEAD "$upstream_ref" 2>/dev/null; then
        _check_ignored_incoming_collisions "$repo_dir" "$upstream_ref" "$cmd_tmp" || return 1
      fi
      print_plan "Would run: git -C $repo_dir fetch && git -C $repo_dir merge --ff-only $upstream_ref"
    else
      local old_head branch_name up_remote up_merge merge_target="$upstream_ref" fetch_args=()
      old_head="$(git -C "$repo_dir" rev-parse HEAD)"
      branch_name="${branch_ref#refs/heads/}"
      up_remote="$(git -C "$repo_dir" config --get "branch.${branch_name}.remote" 2>/dev/null || true)"
      up_merge="$(git -C "$repo_dir" config --get "branch.${branch_name}.merge" 2>/dev/null || true)"
      print_step "Updating dotfiles checkout (fast-forward from $upstream_ref)"

      if [[ "$up_remote" != "." ]]; then
        if [[ -n "$up_remote" && -n "$up_merge" ]]; then
          fetch_args=(-- "$up_remote" "$up_merge"); merge_target="FETCH_HEAD"
        elif [[ -n "$up_remote" ]]; then
          fetch_args=(-- "$up_remote")
        fi
        if ! git -C "$repo_dir" fetch "${fetch_args[@]+"${fetch_args[@]}"}"; then
          print_err "git fetch failed (remote unreachable or upstream ref deleted). Resolve Git state or rerun with --skip-pull."; return 1
        fi
      fi

      if git -C "$repo_dir" merge-base --is-ancestor "$merge_target" HEAD 2>/dev/null; then
        new_head="$old_head"; print_ok "Checkout already up to date (${new_head:0:7})"
      elif git -C "$repo_dir" merge-base --is-ancestor HEAD "$merge_target" 2>/dev/null; then
        _check_ignored_incoming_collisions "$repo_dir" "$merge_target" "$cmd_tmp" || return 1
        if ! git -C "$repo_dir" merge --no-overwrite-ignore --ff-only "$merge_target"; then
          print_err "git merge --ff-only failed. Resolve Git state or rerun with --skip-pull."; return 1
        fi
        new_head="$(git -C "$repo_dir" rev-parse HEAD)"
        if [[ "$new_head" != "$old_head" ]]; then
          head_advanced=1; print_ok "Updated checkout: ${old_head:0:7} -> ${new_head:0:7}"
        else
          print_ok "Checkout already up to date (${new_head:0:7})"
        fi
      else
        print_err "Branch has diverged from $upstream_ref (cannot fast-forward). Resolve Git state or rerun with --skip-pull."; return 1
      fi
    fi
  fi

  # 2. Repeat preflight AFTER pull and BEFORE packages or restow.
  dot_inspect "$cmd_tmp/legacy" legacy-config "$repo_dir" "$target" || return 1
  dot_inspect "$cmd_tmp/preflight" preflight "$repo_dir" "$target" "$profile" 1 || return 1
  local legacy_links=() b_kinds=() b_rels=() b_details=() leg_rel k r d
  while IFS= read -r -d '' leg_rel; do legacy_links+=("$leg_rel"); done < "$cmd_tmp/legacy"
  while IFS= read -r -d '' k && IFS= read -r -d '' r && IFS= read -r -d '' d; do
    b_kinds+=("$k"); b_rels+=("$r"); b_details+=("$d")
  done < "$cmd_tmp/preflight"

  if [[ ${#legacy_links[@]} -gt 0 || ${#b_kinds[@]} -gt 0 ]]; then
    if ((head_advanced)); then print_err "Checkout advanced to ${new_head:0:7}, but conflicts block updating $target (target was left untouched):"
    else print_err "Conflicts block updating $target (target was left untouched):"; fi
    for leg_rel in "${legacy_links[@]+"${legacy_links[@]}"}"; do
      printf '  Legacy symlink: %s -> %s\n' "$leg_rel" "$(readlink "$target/$leg_rel")" >&2
    done
    local only_backupable=1 idx
    if [[ ${#legacy_links[@]} -gt 0 ]]; then only_backupable=0; fi
    for ((idx = 0; idx < ${#b_kinds[@]}; idx++)); do
      printf '  %s\n' "$(format_preflight_blocker "${b_kinds[$idx]}" "${b_rels[$idx]}" "${b_details[$idx]}")" >&2
      case "${b_kinds[$idx]}" in conflict_file|conflict_symlink|parent_file|parent_symlink) ;; *) only_backupable=0 ;; esac
    done
    if [[ ${#legacy_links[@]} -gt 0 ]]; then print_err "Run dot/bin/dot migrate --apply$target_flag, then rerun dot/bin/dot update."
    elif ((only_backupable));           then print_err "Move conflicting paths aside or run: dot/bin/dot init $profile --backup-conflicts$target_flag"
    else                                     print_err "Resolve the conflicts above, then rerun dot/bin/dot update."; fi
    if ((dry_run == 0)); then printf '\n'; run_sub_dot doctor "$profile" --target "$target" || true; fi
    return 1
  fi

  # 3. Refresh packages and verify Stow prerequisite.
  run_platform_packages update "$profile" "$repo_dir" "$target" "$alt_target" "$skip_packages" "$dry_run" || return $?
  if ! command -v stow >/dev/null 2>&1; then
    if ((dry_run && skip_packages == 0 && alt_target == 0)); then
      print_plan "GNU Stow is not installed yet (pending package step); showing prospective links"
      dot_inspect - prospective "$repo_dir" "$target" "$profile" || return 1
      print_ok "Dry run complete (no files changed)"; return 0
    fi
    print_err "GNU Stow is required (unmet prerequisite). Install stow and rerun."; return 1
  fi

  # 4. Restow configs/skills and run post-update doctor (each in a fresh Bash process).
  if ((dry_run)); then
    run_sub_dot restow "$profile" --dry-run --target "$target" || return 1
    print_ok "Dry run complete (no files changed)"; return 0
  fi

  print_step "Refreshing $profile links (dot restow)"
  local restow_failed=0 doctor_failed=0
  run_sub_dot restow "$profile" --target "$target" || restow_failed=1
  if ((alt_target == 0 && restow_failed == 0)) && [[ "$profile" == "omarchy" ]]; then refresh_omarchy_fonts "$target"; fi

  print_step "Running post-update dot doctor"
  run_sub_dot doctor "$profile" --target "$target" || doctor_failed=1

  if ((BUNDLE_FAILED)); then print_err "Update encountered Homebrew package errors above."; fi
  if ((restow_failed)); then print_err "Update failed while restowing links."; fi
  if ((doctor_failed)); then print_err "Post-update dot doctor reported failures."; fi
  if ((BUNDLE_FAILED || restow_failed || doctor_failed)); then return 1; fi
  print_ok "Update completed"
}
