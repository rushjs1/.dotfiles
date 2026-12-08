#!/usr/bin/env bash
# Shared CLI helpers: physical paths, quoting, target flags, temp-dir ownership,
# backup root check, checked inspector calls, fresh subcommand exec, and usage.

resolve_dir_x() { [[ -n "${1:-}" && -d "$1" ]] && (CDPATH= cd -- "$1" && pwd -P && printf x); }

quote_shell_arg() {
  local s="$1" q="'" esc="'\\''"
  printf "'%s'" "${s//$q/$esc}"
}

is_alternate_target() {
  local cur="$1" home_dir="${2:-$HOME}" home_phys=""
  if [[ -n "$home_dir" && -d "$home_dir" ]]; then
    home_phys="$(resolve_dir_x "$home_dir" 2>/dev/null || true)"
    home_phys="${home_phys%$'\nx'}"
  fi
  [[ "$cur" != "$home_dir" && ( -z "$home_phys" || "$cur" != "$home_phys" ) ]]
}

format_target_flag() {
  if is_alternate_target "$1" "${2:-$HOME}"; then
    printf ' --target %s' "$(quote_shell_arg "$1")"
  fi
}

require_existing_dir() {
  if [[ ! -d "$1" ]]; then
    print_err "${2:-Target} must be an existing directory: $1"
    return 2
  fi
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

make_backup_dir() {
  local target="$1" prefix="$2" dir=""
  check_backup_root_safe "$target" || return 1
  mkdir -p "$target/.dotfiles-backups" || return 1
  dir="$(mktemp -d "$target/.dotfiles-backups/${prefix}-$(date +%Y%m%d-%H%M%S).XXXXXX")" || return 1
  [[ -n "$dir" && -d "$dir" ]] || return 1
  chmod 700 "$dir" || { rmdir -- "$dir" 2>/dev/null || true; return 1; }
  printf '%sx' "$dir"
}

# Process-owned temp directory so EXIT traps never reference local variables.
_DOT_CMD_TMP=""
_dot_cleanup_tmp() {
  if [[ -n "${_DOT_CMD_TMP:-}" && "$_DOT_CMD_TMP" != "/" && -d "$_DOT_CMD_TMP" ]]; then
    rm -rf -- "$_DOT_CMD_TMP"
  fi
  _DOT_CMD_TMP=""
}
dot_mktemp_dir() {
  local d=""
  d="$(mktemp -d "${TMPDIR:-/tmp}/dot-${1:-tmp}.XXXXXX")" || return 1
  [[ -n "$d" && -d "$d" ]] || return 1
  _DOT_CMD_TMP="$d"
  trap '_dot_cleanup_tmp' EXIT
}

# Parse --target DIR / --target=DIR. Sets PARSE_SHIFT (0 if not matched) and TARGET_ARG.
parse_target_opt() {
  PARSE_SHIFT=0
  case "$1" in
    --target)
      [[ $# -ge 2 ]] || { print_err "Missing directory for --target"; return 2; }
      TARGET_ARG="$2"; PARSE_SHIFT=2 ;;
    --target=*)
      TARGET_ARG="${1#--target=}"; PARSE_SHIFT=1 ;;
  esac
}

dot_inspect() {
  local out="$1"; shift
  if [[ "$out" == "-" ]]; then perl -- "$DOT_ROOT/lib/inspect.pl" "$@"
  else perl -- "$DOT_ROOT/lib/inspect.pl" "$@" >"$out"; fi
}

run_sub_dot() { "${BASH:-bash}" "$DOT_ROOT/bin/dot" "$@"; }

is_backupable_blocker_kind() {
  case "$1" in
    conflict_file|conflict_symlink|conflict_skill_dir|parent_file|parent_symlink) return 0 ;;
    *) return 1 ;;
  esac
}

# Back up authorized conflicting paths from a NUL-delimited (kind, rel) plan file.
# Sets LAST_BACKUP_DIR whenever a backup directory is created.
backup_conflict_paths() {
  local repo_dir="$1" target="$2" profile="$3" prefix="$4" plan_file="$5" count="$6"
  local backup_dir="" moved=0 kind rel status_item dst
  LAST_BACKUP_DIR=""

  backup_dir="$(make_backup_dir "$target" "$prefix")" || return 1
  backup_dir="${backup_dir%x}"
  if [[ -z "$backup_dir" || ! -d "$backup_dir" ]]; then
    print_err "Failed to create backup directory in $target"; return 1
  fi
  LAST_BACKUP_DIR="$backup_dir"
  print_step "Backing up $count conflicting path(s) to $backup_dir"

  while IFS= read -r -d '' kind && IFS= read -r -d '' rel; do
    status_item="$(dot_inspect - check-backup-item "$repo_dir" "$target" "$profile" "$kind" "$rel")" || return 1
    case "$status_item" in
      missing)      continue ;;
      bad_ancestor) print_err "Backup aborted: unexpected blocking parent above $rel (completed $moved backup(s) remain in $backup_dir)"; return 1 ;;
      owned_link)   print_err "Backup aborted: $rel is an owned dotfiles link (completed $moved backup(s) remain in $backup_dir)"; return 1 ;;
      legacy_link)  print_err "Backup aborted: $rel is a legacy dotfiles symlink (completed $moved backup(s) remain in $backup_dir)"; return 1 ;;
      real_dir)     print_err "Backup aborted: $rel is a real directory (completed $moved backup(s) remain in $backup_dir)"; return 1 ;;
      type_changed|disallowed_kind)
                    print_err "Backup aborted: $rel changed state before backup ($status_item; completed $moved backup(s) remain in $backup_dir)"; return 1 ;;
      ok) ;;
      *)            print_err "Backup aborted: unexpected check status ($status_item) for $rel (completed $moved backup(s) remain in $backup_dir)"; return 1 ;;
    esac
    dst="$backup_dir/$rel"
    if [[ -e "$dst" || -L "$dst" ]]; then
      print_err "Backup aborted: backup destination already exists: $dst (completed $moved backup(s) remain in $backup_dir)"; return 1
    fi
    if ! mkdir -p -- "${dst%/*}" || ! mv -- "$target/$rel" "$dst"; then
      print_err "Backup failed while moving $rel ($moved completed backup(s) remain in $backup_dir)"; return 1
    fi
    moved=$((moved + 1))
    printf '  BACKED UP: %s -> %s\n' "$rel" "$dst"
  done < "$plan_file"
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

dot_help() {
  # shellcheck source=./help.sh
  source "$DOT_ROOT/lib/help.sh"
  _dot_render_help "$@"
}
