#!/usr/bin/env bash
# `dot migrate [--apply] [--target DIR] [--from DIR]`
# One-time migration helper to back up and detach legacy pre-Stow symlinks and
# materialize a real local ~/.gitconfig.

cmd_migrate() {
  local apply=0 from_arg=""
  TARGET_ARG="$HOME"
  while [[ $# -gt 0 ]]; do
    parse_target_opt "$@" || return $?
    if ((PARSE_SHIFT > 0)); then shift "$PARSE_SHIFT"; continue; fi
    case "$1" in
      help|--help|-h) dot_usage migrate; return 0 ;;
      --apply) apply=1; shift ;;
      --from)
        [[ $# -ge 2 ]] || { print_err "Missing directory for --from"; return 2; }
        from_arg="$2"; shift 2 ;;
      --from=*) from_arg="${1#--from=}"; shift ;;
      *) print_err "Unknown option: $1"; dot_usage migrate >&2; return 2 ;;
    esac
  done
  require_existing_dir "$TARGET_ARG" "Target" || return $?

  local repo_dir="$DOTFILES_DIR" target from_repo=""
  target="$(resolve_dir_x "$TARGET_ARG")" || return 1
  target="${target%$'\nx'}"
  if [[ -z "$from_arg" ]]; then from_repo="$repo_dir"
  elif [[ -d "$from_arg" ]]; then
    from_repo="$(resolve_dir_x "$from_arg")" || return 1
    from_repo="${from_repo%$'\nx'}"
  elif [[ "$from_arg" == /* ]]; then
    from_repo="$(dot_inspect - normalize "$from_arg" && printf x)" || return 1
    from_repo="${from_repo%x}"
  else
    from_repo="$(dot_inspect - normalize "$PWD/$from_arg" && printf x)" || return 1
    from_repo="${from_repo%x}"
  fi
  [[ -n "$from_repo" ]] || { print_err "Failed to normalize --from path: $from_arg"; return 1; }

  dot_mktemp_dir migrate || return 1
  local cmd_tmp="$_DOT_CMD_TMP"
  dot_inspect "$cmd_tmp/scan" migrate-scan "$repo_dir" "$target" "$from_repo" || return 1
  local matches=() conflicts=() tag val
  while IFS= read -r -d '' tag && IFS= read -r -d '' val; do
    if [[ "$tag" == "M" ]]; then matches+=("$val"); else conflicts+=("$val"); fi
  done < "$cmd_tmp/scan"

  if [[ ${#matches[@]} -eq 0 ]]; then
    print_ok "No legacy dotfiles symlinks found in $target (source checkout: $from_repo)"
  else
    local backup_dir="" rel full link_text gc_tmp parent_dir dst
    if ((apply)); then
      backup_dir="$(make_backup_dir "$target" stow-migration)" || return 1
      backup_dir="${backup_dir%x}"
      if [[ -z "$backup_dir" || ! -d "$backup_dir" ]]; then
        print_err "Failed to create backup directory in $target"; return 1
      fi
      print_step "Backing up legacy symlinks to $backup_dir"
    else
      print_plan "Dry run (pass --apply to back up and detach these legacy symlinks from $from_repo):"
    fi

    for rel in "${matches[@]}"; do
      full="$target/$rel"; link_text="$(readlink "$full")"
      if [[ -d "$full" && "$rel" != .agents/skills/* && "$rel" != .claude/skills/* && "$rel" != .gemini/config/skills/* && "$rel" != .pi/agent/skills/* ]]; then
        print_info "Note: $rel is a folded directory symlink -> $link_text (check for untracked app files in source)"
      fi
      if ((apply)); then
        dst="$backup_dir/$rel"
        mkdir -p -- "${dst%/*}" || return 1
        if [[ "$rel" == ".gitconfig" ]]; then
          gc_tmp="$(mktemp "$target/.gitconfig.migrate.XXXXXX")" || return 1
          if [[ -r "$full" ]]; then
            cat "$full" > "$gc_tmp"
          else
            {
              printf '[core]\n\teditor = nvim\n'
              if [[ -f "$target/.gitconfig.work.local" ]]; then printf '\n[include]\n\tpath = ~/.gitconfig.work.local\n'; fi
            } > "$gc_tmp"
            print_err "Warning: $rel was dangling after upgrade; materialized local .gitconfig preserving existing ~/.gitconfig.work.local include when present."
          fi
          mv -- "$full" "$dst" || { rm -f -- "$gc_tmp"; return 1; }
          mv -- "$gc_tmp" "$full" || return 1
          printf 'MIGRATED (materialized local file): %s (backup: %s)\n' "$rel" "$dst"
        else
          mv -- "$full" "$dst"
          printf 'DETACHED: %s -> %s (backup: %s)\n' "$rel" "$link_text" "$dst"
          case "$rel" in
            .agents/skills/*/*|.claude/skills/*/*|.gemini/config/skills/*/*|.pi/agent/skills/*/*)
              parent_dir="${full%/*}"
              while [[ "$parent_dir" != "$target/.agents/skills" && "$parent_dir" != "$target/.claude/skills" && "$parent_dir" != "$target/.gemini/config/skills" && "$parent_dir" != "$target/.pi/agent/skills" && "$parent_dir" != "$target" ]]; do
                rmdir -- "$parent_dir" 2>/dev/null || break
                parent_dir="${parent_dir%/*}"
              done ;;
          esac
        fi
      elif [[ "$rel" == ".gitconfig" ]]; then
        printf 'WOULD MATERIALIZE LOCAL FILE AND BACK UP SYMLINK: %s -> %s\n' "$rel" "$link_text"
      else
        printf 'WOULD BACK UP AND DETACH: %s -> %s\n' "$rel" "$link_text"
      fi
    done
  fi

  if [[ ${#conflicts[@]} -gt 0 ]]; then
    printf '\nManual review required (left untouched):\n'
    for val in "${conflicts[@]}"; do printf '  %s\n' "$val"; done
  fi
}
