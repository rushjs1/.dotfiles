#!/usr/bin/env bash
# Shared CLI helpers: physical paths, target flags, temp-dir ownership, conflict
# backups, inspector calls, fresh subcommand exec, and usage.

# phys_dir VAR DIR: set VAR to the physical path of DIR (the x guard keeps trailing newlines).
phys_dir() {
  local _pd
  [[ -n "${2:-}" && -d "$2" ]] || return 1
  _pd="$(CDPATH= cd -- "$2" && pwd -P && printf x)" || return 1
  printf -v "$1" '%s' "${_pd%$'\nx'}"
}

quote_shell_arg() { local q="'" esc="'\\''"; printf "'%s'" "${1//$q/$esc}"; }

require_existing_dir() {
  [[ -d "$1" ]] && return 0
  print_err "${2:-Target} must be an existing directory: $1"; return 2
}

resolve_target() {
  local dir="$1" home_phys=""
  require_existing_dir "$dir" || return $?
  phys_dir target "$dir" || return 1
  phys_dir home_phys "$HOME" || true
  if [[ "$target" == "$HOME" || "$target" == "$home_phys" ]]; then
    alt_target=0; target_flag=""
  else
    alt_target=1; target_flag=" --target $(quote_shell_arg "$target")"
  fi
}

# Bash 3.2 has no namerefs. Each command declares the options it accepts as locals.
parse_options() {
  local command="$1"; shift
  while (($#)); do
    case "$1" in
      help|--help|-h) show_help=1; return 0 ;;
      --target)
        (($# >= 2)) || { print_err "Missing directory for --target"; return 2; }
        target_arg="$2"; shift 2; continue ;;
      --target=*) target_arg="${1#*=}"; shift; continue ;;
    esac
    case "$command:$1" in
      init:--backup-conflicts|restow:--backup-conflicts) backup_conflicts=1 ;;
      init:--skip-packages|update:--skip-packages) skip_packages=1 ;;
      init:--skip-git)   skip_git=1 ;;
      init:--with-valet) with_valet=1 ;;
      update:--skip-pull) skip_pull=1 ;;
      migrate:--apply) apply=1 ;;
      migrate:--from)
        (($# >= 2)) || { print_err "Missing directory for --from"; return 2; }
        from_arg="$2"; shift ;;
      migrate:--from=*) from_arg="${1#*=}" ;;
      init:--dry-run|update:--dry-run|stow:--dry-run|restow:--dry-run|unstow:--dry-run|\
      init:-n|update:-n|stow:-n|restow:-n|unstow:-n) dry_run=1 ;;
      init:-*|update:-*|doctor:-*|migrate:*|stow:*|restow:*|unstow:*)
        print_err "Unknown option: $1"; dot_usage "$command" >&2; return 2 ;;
      *)
        [[ -z "$explicit_profile" ]] || { print_err "Unexpected argument: $1"; dot_usage "$command" >&2; return 2; }
        explicit_profile="$1" ;;
    esac
    shift
  done
}

# Colon-free so it can sit in GIT_CEILING_DIRECTORIES, which is colon-separated.
_DOT_CMD_TMP=""
_dot_cleanup_tmp() {
  if [[ -n "$_DOT_CMD_TMP" && "$_DOT_CMD_TMP" != "/" && -d "$_DOT_CMD_TMP" ]]; then
    rm -rf -- "$_DOT_CMD_TMP"
  fi
  _DOT_CMD_TMP=""
}
dot_mktemp_dir() {
  local base dir
  for base in "${TMPDIR:-/tmp}" /tmp; do
    [[ "$base" != *:* ]] || continue
    dir="$(mktemp -d "$base/dot-$1.XXXXXX")" || return 1
    _DOT_CMD_TMP="$dir"; trap '_dot_cleanup_tmp' EXIT
    phys_dir _DOT_CMD_TMP "$dir" || return 1
    [[ "$_DOT_CMD_TMP" == *:* ]] || return 0
    _dot_cleanup_tmp
  done
  return 1
}

dot_inspect() { perl -- "$DOT_ROOT/lib/inspect.pl" "$@"; }

run_sub_dot() { "${BASH:-bash}" "$DOT_ROOT/bin/dot" "$@"; }

refuse_legacy_links() {
  local repo_dir="$1" target="$2" out="$3" rel found=0
  dot_inspect legacy-config "$repo_dir" "$target" >"$out" || return 2
  while IFS= read -r -d '' rel; do
    ((found)) || print_err "Legacy dotfiles symlinks detected in $target:"
    found=1
    printf '  %s -> %s\n' "$rel" "$(readlink "$target/$rel")" >&2
  done <"$out"
  ((found == 0))
}

load_preflight_blockers() {
  local kind rel detail msg
  all_msgs=(); hard_kinds=(); hard_msgs=(); backup_kinds=(); backup_rels=()
  while IFS= read -r -d '' kind && IFS= read -r -d '' rel && IFS= read -r -d '' detail; do
    msg="$(format_preflight_blocker "$kind" "$rel" "$detail")"
    all_msgs+=("$msg")
    case "$kind" in
      conflict_file|conflict_symlink|conflict_skill_dir|parent_file|parent_symlink)
        backup_kinds+=("$kind"); backup_rels+=("$rel") ;;
      *) hard_kinds+=("$kind"); hard_msgs+=("$msg") ;;
    esac
  done <"$1"
}

print_backup_plan() {
  local target="$1" prefix="$2" idx
  print_plan "Would back up ${#backup_rels[@]} conflicting path(s) to $target/.dotfiles-backups/$prefix-<timestamp>/"
  for ((idx = 0; idx < ${#backup_rels[@]}; idx++)); do
    printf '  WOULD BACK UP: %s (%s)\n' "${backup_rels[$idx]}" "${backup_kinds[$idx]}"
  done
}

check_backup_root_safe() {
  local root_dir="$1/.dotfiles-backups"
  if [[ -L "$root_dir" ]]; then
    print_err "Refusing to write backups through symlinked directory: $root_dir"; return 1
  elif [[ -e "$root_dir" && ! -d "$root_dir" ]]; then
    print_err "Backup root exists and is not a directory: $root_dir"; return 1
  elif [[ -d "$root_dir" && ( ! -r "$root_dir" || ! -w "$root_dir" || ! -x "$root_dir" ) ]]; then
    print_err "Backup root is not readable and writable: $root_dir"; return 1
  fi
}

# make_backup_dir VAR TARGET PREFIX: create a mode-700 timestamped directory under TARGET/.dotfiles-backups.
make_backup_dir() {
  local _bd
  check_backup_root_safe "$2" || return 1
  mkdir -p "$2/.dotfiles-backups" || return 1
  _bd="$(mktemp -d "$2/.dotfiles-backups/$3-$(date +%Y%m%d-%H%M%S).XXXXXX")" || return 1
  chmod 700 "$_bd" || { rmdir -- "$_bd" 2>/dev/null; return 1; }
  printf -v "$1" '%s' "$_bd"
}

# Preview and apply use the same ordered plan. Recheck each path before moving it.
backup_conflict_paths() {
  local repo_dir="$1" target="$2" profile="$3" prefix="$4"
  local i moved=0 kind rel status_item reason dst
  make_backup_dir backup_dir "$target" "$prefix" || return 1
  print_step "Backing up ${#backup_rels[@]} conflicting path(s) to $backup_dir"

  for ((i = 0; i < ${#backup_rels[@]}; i++)); do
    kind="${backup_kinds[i]}"
    rel="${backup_rels[i]}"
    status_item="$(dot_inspect check-backup-item "$repo_dir" "$target" "$profile" "$kind" "$rel")" || return 1
    dst="$backup_dir/$rel"
    case "$status_item" in
      missing)      continue ;;
      ok)           reason="" ;;
      bad_ancestor) reason="unexpected blocking parent above $rel" ;;
      owned_link)   reason="$rel is an owned dotfiles link" ;;
      legacy_link)  reason="$rel is a legacy dotfiles symlink" ;;
      real_dir)     reason="$rel is a real directory" ;;
      type_changed|disallowed_kind) reason="$rel changed state before backup ($status_item)" ;;
      *)            reason="unexpected check status ($status_item) for $rel" ;;
    esac
    if [[ -z "$reason" && ( -e "$dst" || -L "$dst" ) ]]; then
      reason="backup destination already exists: $dst"
    elif [[ -z "$reason" ]] && ! { mkdir -p -- "${dst%/*}" && mv -- "$target/$rel" "$dst"; }; then
      reason="failed while moving $rel"
    fi
    if [[ -n "$reason" ]]; then
      print_err "Backup aborted: $reason ($moved completed backup(s) remain in $backup_dir)"; return 1
    fi
    moved=$((moved + 1))
    printf '  BACKED UP: %s -> %s\n' "$rel" "$dst"
  done
}

format_preflight_blocker() {
  local kind="$1" rel="$2" detail="$3"
  case "$kind" in
    fatal_missing_pkg)     printf 'Missing package directory: %s\n' "$detail" ;;
    fatal_duplicate)       printf 'Conflict: duplicate target path across selected packages: %s\n' "$rel" ;;
    fatal_missing_skill)   printf 'Missing canonical skill: %s\n' "$detail" ;;
    legacy)                printf 'Conflict: legacy dotfiles symlink: %s -> %s\n' "$target/$rel" "$detail" ;;
    other_profile)         printf 'Conflict: target path belongs to another profile package (%s): %s\n' "$detail" "$target/$rel" ;;
    parent_symlink)        printf 'Conflict: parent path is a symlink: %s -> %s\n' "$target/$rel" "$detail" ;;
    parent_file)           printf 'Conflict: parent path is not a directory: %s\n' "$target/$rel" ;;
    parent_special)        printf 'Conflict: parent path is a special file: %s\n' "$target/$rel" ;;
    shared_parent_symlink) printf 'Conflict: shared parent directory is a symlink: %s -> %s\n' "$target/$rel" "$detail" ;;
    shared_parent_file)    printf 'Conflict: shared parent directory is not a directory: %s\n' "$target/$rel" ;;
    skill_parent_symlink)  printf 'Conflict: shared skill directory ancestor is a symlink: %s -> %s\n' "$target/$rel" "$detail" ;;
    skill_parent_file)     printf 'Conflict: shared skill directory ancestor is not a directory: %s\n' "$target/$rel" ;;
    conflict_symlink)      printf 'Conflict: symlink points elsewhere: %s -> %s\n' "$target/$rel" "$detail" ;;
    conflict_skill_dir)    printf 'Conflict: existing skill directory at target path: %s\n' "$target/$rel" ;;
    conflict_dir)          printf 'Conflict: existing directory at target path: %s\n' "$target/$rel" ;;
    conflict_file)         printf 'Conflict: existing target path: %s\n' "$target/$rel" ;;
    conflict_special)      printf 'Conflict: existing special file at target path: %s\n' "$target/$rel" ;;
  esac
}

_dot_cmd_usage() {
  case "$1" in
    init)     printf '%s' 'dot init [personal|omarchy|client] [--backup-conflicts] [--skip-packages] [--skip-git] [--with-valet] [--dry-run] [--target DIR]' ;;
    update)   printf '%s' 'dot update [personal|omarchy|client] [--skip-pull] [--skip-packages] [--dry-run] [--target DIR]' ;;
    doctor)   printf '%s' 'dot doctor [personal|omarchy|client] [--target DIR]' ;;
    stow)     printf '%s' 'dot stow {personal|omarchy|client} [--dry-run] [--target DIR]' ;;
    restow)   printf '%s' 'dot restow {personal|omarchy|client} [--backup-conflicts] [--dry-run] [--target DIR]' ;;
    unstow)   printf '%s' 'dot unstow {personal|omarchy|client} [--dry-run] [--target DIR]' ;;
    stow-all) printf '%s' 'dot {stow|restow|unstow} {personal|omarchy|client} [--dry-run] [--target DIR]' ;;
    migrate)  printf '%s' 'dot migrate [--apply] [--target DIR] [--from DIR]' ;;
    export)   printf '%s' 'dot export DIR' ;;
  esac
}

dot_usage() {
  local cmd="${1:-}"
  case "$cmd" in
    init|update|doctor|stow|restow|unstow|migrate|export)
      printf 'Usage: %s\n' "$(_dot_cmd_usage "$cmd")"
      printf "Run 'dot %s --help' for options and examples.\n" "$cmd" ;;
    *)
      local c pfx="Usage: "
      for c in init update doctor stow-all migrate export; do
        printf '%s%s\n' "$pfx" "$(_dot_cmd_usage "$c")"
        pfx="       "
      done
      printf "Run 'dot --help' for the full guide.\n" ;;
  esac
}
