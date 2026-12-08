#!/usr/bin/env bash
# Rich TTY/NO_COLOR-aware help guide for the dot CLI (overview + per-command).
# Loaded lazily by dot_help() in dot/lib/cli.sh so normal runs pay no startup cost.

_h_tty() { [[ -z "${NO_COLOR:-}" && -t 1 ]]; }

_h_banner() {
  if _h_tty; then
    printf '\033[1;34m%s\033[0m \033[2m-\033[0m \033[1m%s\033[0m\n' "$1" "$2"
  else
    printf '%s - %s\n' "$1" "$2"
  fi
}

_h_sec() {
  if _h_tty; then
    printf '\n\033[1;34m%s\033[0m\n' "$1"
  else
    printf '\n%s\n' "$1"
  fi
}

_h_row() {
  local left="$1" right="$2" width="${3:-28}" pad=""
  local pad_len=$((width - ${#left}))
  if ((pad_len < 2)); then pad_len=2; fi
  pad="$(printf '%*s' "$pad_len" '')"
  if _h_tty; then
    printf '  \033[0;36m%s\033[0m%s%s\n' "$left" "$pad" "$right"
  else
    printf '  %s%s%s\n' "$left" "$pad" "$right"
  fi
}

_h_ex_inline() {
  local cmd="$1" note="$2" width="${3:-38}" pad=""
  local pad_len=$((width - ${#cmd}))
  if ((pad_len < 2)); then pad_len=2; fi
  pad="$(printf '%*s' "$pad_len" '')"
  if _h_tty; then
    printf '  \033[1m%s\033[0m%s\033[2m# %s\033[0m\n' "$cmd" "$pad" "$note"
  else
    printf '  %s%s# %s\n' "$cmd" "$pad" "$note"
  fi
}

_h_ex() {
  local cmd="$1" note="$2"
  if _h_tty; then
    printf '  \033[1m$ %s\033[0m\n    \033[2m%s\033[0m\n' "$cmd" "$note"
  else
    printf '  $ %s\n    %s\n' "$cmd" "$note"
  fi
}

_h_note() { printf '  %s\n' "$1"; }

_h_usage() {
  if _h_tty; then
    printf '\033[1;34mUsage:\033[0m %s\n' "$(_dot_cmd_usage "$1")"
  else
    printf 'Usage: %s\n' "$(_dot_cmd_usage "$1")"
  fi
}

_dot_help_overview() {
  _h_banner "dot" "GNU Stow dotfiles CLI for personal macOS, Omarchy Linux, and client macOS"
  if _h_tty; then
    printf '\033[1;34mUsage:\033[0m dot <command> [profile] [options]  \033[2m(also dot help <cmd> / dot --help <cmd>)\033[0m\n'
  else
    printf 'Usage: dot <command> [profile] [options]  (also dot help <cmd> / dot --help <cmd>)\n'
  fi

  _h_sec "LIFECYCLE COMMANDS"
  _h_row "init"    "Bootstrap a machine (preflight, conflict backups, packages, links, Git)" 11
  _h_row "update"  "Fast-forward pull checkout, refresh packages, restow links, run doctor" 11
  _h_row "doctor"  "Read-only health check for links, skills, Git identity, tools, and PATH" 11

  _h_sec "LINKING COMMANDS (LOW-LEVEL, PLATFORM-NEUTRAL)"
  _h_row "stow"    "Link a profile's configs (via isolated GNU Stow) and 4-root agent skills" 11
  _h_row "restow"  "Prune owned stale/dangling links, then relink configs and skills" 11
  _h_row "unstow"  "Remove owned config and skill links for a profile (without calling Stow)" 11

  _h_sec "MIGRATION & EXPORT"
  _h_row "migrate" "One-time backup/detach of legacy pre-Stow symlinks (dry-run by default)" 11
  _h_row "export"  "Rebuild standalone dotfiles-minimal checkout from the client profile" 11
  _h_row "help"    "Show this guide, or detailed help for one command" 11

  _h_sec "PROFILES"
  _h_row "personal" "macOS full setup (common + full, all skills, Homebrew + NVM + optional Valet)" 11
  _h_row "omarchy"  "Omarchy Linux (common + full + omarchy, all skills, omarchy pkg + fonts)" 11
  _h_row "client"   "Minimal macOS (common + client, 3 allowlisted skills, Homebrew only)" 11
  _h_note "init/update/doctor auto-detect (explicit > installed > OS); stow/restow/unstow require a profile."

  _h_sec "COMMON OPTIONS & ENVIRONMENT"
  _h_row "--target DIR, --target=DIR" "Existing alternate home dir (skips host pkgs/fonts; update still pulls without --skip-pull)" 28
  _h_row "--dry-run, -n"              "Preview planned actions without writing (init, update, stow/restow/unstow)" 28
  _h_row "-h, --help, help"           "Show guide; aliases dot-{init,update,doctor,migrate,export} also work" 28
  _h_row "NO_COLOR / TMPDIR"          "Non-empty NO_COLOR disables ANSI; TMPDIR overrides scratch directory" 28
  _h_row "INSTALL_VALET=1, SITES_DIR" "Enable Laravel Valet parking during macOS personal init" 28

  _h_sec "COMMON WORKFLOWS"
  _h_ex_inline "dot/bin/dot init --dry-run"     "Preview first-time setup and stock conflicts safely" 36
  _h_ex_inline "dot init --backup-conflicts"    "Back up conflicting files under <target>/.dotfiles-backups/" 36
  _h_ex_inline "dot update"                     "Pull upstream, refresh packages/links, and run doctor" 36
  _h_ex_inline "dot update --skip-pull"         "Refresh links from local checkout without git fetch/merge" 36
  _h_ex_inline "dot doctor"                     "Audit links, skills, local Git identity, tools, and PATH" 36
  _h_ex_inline "dot migrate"                    "Preview legacy links first (apply separately on legacy homes)" 36
  _h_ex_inline "dot export ~/dotfiles-minimal"  "Sync the standalone minimal client repository" 36

  printf '\nRun '\''dot <command> --help'\'' or '\''dot help <command>'\'' for every flag, rule, and example.\n'
}

_dot_help_init() {
  _h_banner "dot init" "Idempotent new-machine bootstrap (preflight, backups, packages, links, Git)"
  _h_usage init
  _h_sec "ARGUMENTS"
  _h_row "[profile]" "Optional: personal, omarchy, or client (auto-detected if omitted)" 28
  _h_sec "OPTIONS"
  _h_row "--backup-conflicts"         "Back up conflicting files, foreign symlinks, and skill copies to init-conflicts-*" 28
  _h_row "--skip-packages"            "Skip Homebrew/Omarchy package installation" 28
  _h_row "--skip-git"                 "Skip interactive local ~/.gitconfig identity setup" 28
  _h_row "--with-valet"               "Install and park Laravel Valet on macOS personal profile" 28
  _h_row "--dry-run, -n"              "Preview conflicts/plan without writing (pair with --backup-conflicts to plan backups)" 28
  _h_row "--target DIR, --target=DIR" "Existing dir instead of \$HOME; skips host packages/runtimes when DIR != \$HOME" 28
  _h_row "-h, --help, help"           "Show this command guide" 28
  _h_sec "ENVIRONMENT & SAFETY"
  _h_row "INSTALL_VALET=1"            "Same as --with-valet (must be 1; honored via ./install.sh on actual home)" 28
  _h_row "SITES_DIR"                  "Directory where Valet parks sites (prompted or defaults to \$HOME/sites)" 28
  _h_row "NO_COLOR / TMPDIR"          "Non-empty NO_COLOR disables ANSI; TMPDIR overrides scratch space" 28
  printf '\n'
  _h_note "Requires a host-compatible profile even with --target; passing \$HOME explicitly runs host steps."
  _h_note "Plain --dry-run reports conflicts and exits 1; --backup-conflicts --dry-run previews full plan."
  _h_note "Refuses legacy pre-Stow symlinks (run dot migrate --apply), config-file directories, special files, and foreign shared/skill root symlinks."
  _h_sec "EXAMPLES"
  _h_ex "dot/bin/dot init --dry-run" "Check stock /etc/skel or existing conflicts before PATH is configured"
  _h_ex "dot init --backup-conflicts" "Back up conflicting files under ~/.dotfiles-backups/ and initialize"
  _h_ex "dot init client --skip-git" "Initialize minimal macOS client profile without prompting for Git"
  _h_ex "mkdir -p /tmp/test-home && dot init omarchy --target=/tmp/test-home --skip-git" "Test settings-only linking in an existing disposable directory"
}

_dot_help_update() {
  _h_banner "dot update" "Fast-forward pull, package refresh, link restow, and post-update doctor"
  _h_usage update
  _h_sec "ARGUMENTS"
  _h_row "[profile]" "Optional: personal, omarchy, or client (auto-detected if omitted)" 28
  _h_sec "OPTIONS"
  _h_row "--skip-pull"                "Skip git fetch/merge and refresh from the local checkout (works if dirty)" 28
  _h_row "--skip-packages"            "Skip Homebrew/Omarchy package refresh" 28
  _h_row "--dry-run, -n"              "Preview pull (local refs, no fetch), ignored-file checks, packages, and restow" 28
  _h_row "--target DIR, --target=DIR" "Existing alternate dir; skips host packages/fonts (add --skip-pull to skip git pull)" 28
  _h_row "-h, --help, help"           "Show this command guide" 28
  _h_sec "SAFETY GUARDS"
  _h_note "Pull path refuses dirty checkouts, diverged branches, deleted upstream refs, and ignored-file collisions."
  _h_note "Detached HEAD or branches without upstream tracking skip the pull and refresh local files."
  _h_note "Runs full conflict inventory after pull and stops before restow or package changes; fix backupable conflicts with dot restow <profile> --backup-conflicts."
  _h_note "Requires a host-compatible profile even with --target; pass --skip-pull for a local-only refresh."
  _h_sec "EXAMPLES"
  _h_ex "dot update" "Pull upstream changes, refresh packages, restow links, and run doctor"
  _h_ex "dot update --dry-run" "Preview update steps against local refs without mutating repo or target"
  _h_ex "dot update --skip-pull --skip-packages" "Relink and verify local checkout edits without fetching"
  _h_ex "mkdir -p /tmp/test-home && dot update omarchy --target=/tmp/test-home --skip-pull" "Refresh links in an alternate target without touching the Git checkout"
}

_dot_help_doctor() {
  _h_banner "dot doctor" "Strictly read-only health check for links, skills, Git identity, tools, and PATH"
  _h_usage doctor
  _h_sec "ARGUMENTS"
  _h_row "[profile]" "Optional: personal, omarchy, or client (auto-detected if omitted)" 28
  _h_sec "OPTIONS"
  _h_row "--target DIR, --target=DIR" "Inspect an existing DIR instead of \$HOME" 28
  _h_row "-h, --help, help"           "Show this command guide" 28
  _h_sec "WHAT IT CHECKS & EXIT CODES"
  _h_note "Profile/OS consistency (warns on mismatch), mixed or legacy symlinks, and missing or stale links."
  _h_note "Isolated env -i Git syntax, ~/.config/dotfiles/git.inc inclusion, and default or includeIf identity (for includeIf, verify inside a matching repo)."
  _h_note "Required tools (stow, git, zsh, nvim), profile tools, and Graphviz 'dot' PATH shadowing (personal and omarchy; skipped on client)."
  _h_note "Exit codes: 0 when 0 fails (warnings allowed), 1 on health failures, 2 on bad args/profile or missing target."
  _h_sec "EXAMPLES"
  _h_ex "dot doctor" "Audit the current home directory and auto-detected profile"
  _h_ex "mkdir -p /tmp/test-home && dot doctor client --target=/tmp/test-home" "Audit a specific profile against an existing alternate target"
  _h_ex "NO_COLOR=1 dot doctor" "Emit plain ASCII [ok]/[warn]/[fail] lines for scripts or logs"
}

_dot_help_stow() {
  local action="$1"
  case "$action" in
    stow)   _h_banner "dot stow"   "Link a profile's configs (via isolated GNU Stow) and 4-root agent skills" ;;
    restow) _h_banner "dot restow" "Prune owned stale/dangling links, then relink configs and 4-root skills" ;;
    unstow) _h_banner "dot unstow" "Remove owned config and 4-root skill links directly without calling Stow" ;;
  esac
  _h_usage "$action"
  _h_sec "ARGUMENTS"
  _h_row "<profile>" "Required first operational arg: personal, omarchy, or client (platform-neutral)" 28
  _h_sec "OPTIONS"
  if [[ "$action" == "restow" ]]; then
    _h_row "--backup-conflicts"         "Back up conflicting files, foreign symlinks, and skill copies to restow-conflicts-*" 28
  fi
  _h_row "--dry-run, -n"              "Preview planned LINK/PRUNE/UNLINK operations without modifying files" 28
  _h_row "--target DIR, --target=DIR" "Operate on an existing DIR instead of \$HOME" 28
  _h_row "-h, --help, help"           "Show this command guide" 28
  _h_sec "BEHAVIOR"
  case "$action" in
    stow)
      _h_note "Runs GNU Stow with --no-folding, isolated HOME/CWD (ignoring ~/.stowrc), and .DS_Store excluded."
      _h_note "Links canonical skills into .agents/skills, .claude/skills, .gemini/config/skills, and .pi/agent/skills." ;;
    restow)
      _h_note "Prunes owned stale/dangling config and skill links first (including deselected client skills and file-to-directory renames)."
      _h_note "Runs isolated GNU Stow (--no-folding, ~/.stowrc ignored) and links missing 4-root skills; with --backup-conflicts or stale configs, --dry-run prints prospective inspector links."
      _h_note "With --backup-conflicts, backs up conflicting files, foreign symlinks, and real skill directories while still refusing config directories, special files, foreign shared/skill root symlinks, other-profile links, and legacy links." ;;
    unstow)
      _h_note "Removes owned config and 4-root skill symlinks directly via the inspector without invoking GNU Stow."
      _h_note "Re-verifies exact package/skill ownership right before each unlink and never removes foreign files or links." ;;
  esac
  _h_sec "EXAMPLES"
  _h_ex "dot $action personal --dry-run" "Preview $action actions for the personal profile"
  if [[ "$action" == "restow" ]]; then
    _h_ex "dot restow omarchy --backup-conflicts" "Back up conflicting files or real skill copies and relink configs and skills"
  fi
  _h_ex "mkdir -p /tmp/test-home && dot $action omarchy --target=/tmp/test-home" "Run $action in an existing disposable directory"
}

_dot_help_migrate() {
  _h_banner "dot migrate" "One-time helper to back up and detach legacy pre-Stow symlinks"
  _h_usage migrate
  _h_sec "OPTIONS"
  _h_row "--apply"                    "Back up and detach matched legacy links (materialize .gitconfig only if matched)" 28
  _h_row "--target DIR, --target=DIR" "Scan or migrate an existing DIR instead of \$HOME" 28
  _h_row "--from DIR, --from=DIR"     "Match legacy links pointing to old checkout DIR (may be relative or missing)" 28
  _h_row "-h, --help, help"           "Show this command guide" 28
  _h_sec "BEHAVIOR & SAFETY"
  _h_note "Dry-run by default: lists matching legacy links and manual-review conflicts without writing."
  _h_note "Use only on known legacy installs: the scanner also matches canonical 4-root skill links, so review preview output before running --apply and never chain them with &&."
  _h_note "With --apply, writes backups to <target>/.dotfiles-backups/stow-migration-* (mode 700) and materializes a local .gitconfig only if .gitconfig itself is a matched legacy symlink."
  _h_note "After migrating a legacy home, link the Stow layout with 'dot/bin/dot init' (or 'dot stow <profile>')."
  _h_sec "EXAMPLES"
  _h_ex "dot/bin/dot migrate" "Preview legacy symlinks and manual-review conflicts (read-only)"
  _h_ex "dot/bin/dot migrate --apply" "Apply only after reviewing preview on a legacy pre-Stow install"
  _h_ex 'dot/bin/dot migrate --from="$HOME/old-dotfiles" --apply' "Migrate legacy links created from a moved checkout path"
}

_dot_help_export() {
  _h_banner "dot export" "Rebuild the standalone dotfiles-minimal repository from the client profile"
  _h_usage export
  _h_sec "ARGUMENTS"
  _h_row "<DIR>" "Existing, clean, separate Git repository checkout root (e.g. ~/dotfiles-minimal)" 28
  _h_sec "OPTIONS"
  _h_row "-h, --help, help" "Show this command guide (use ./-h to target a directory literally named -h)" 28
  _h_sec "BEHAVIOR & SAFETY"
  _h_note "Refuses non-Git directories, this repo, its worktrees, ancestors, descendants, dirty/untracked/ignored files,"
  _h_note "submodules, assume-unchanged/skip-worktree entries, and unreadable Git indexes."
  _h_note "Replaces everything outside .git with dereferenced client configs, Brewfile, install.sh, and README.md,"
  _h_note "linking .claude/skills/* relatively to the copied .agents/skills/* directories."
  _h_sec "EXAMPLES"
  _h_ex "dot export ~/dotfiles-minimal" "Rebuild ~/dotfiles-minimal from the client profile and print git status"
}

_dot_render_help() {
  local cmd="${1:-}"
  case "$cmd" in
    ""|help|--help|-h)
      if [[ $# -gt 1 ]]; then
        print_err "Unexpected argument: $2"
        dot_usage >&2
        return 2
      fi
      _dot_help_overview
      return 0 ;;
    init|update|doctor|stow|restow|unstow|migrate|export) ;;
    *)
      print_err "Unknown command: $cmd"
      dot_usage >&2
      return 2 ;;
  esac
  if [[ $# -gt 1 ]]; then
    print_err "Unexpected argument: $2"
    dot_usage "$cmd" >&2
    return 2
  fi
  case "$cmd" in
    init)     _dot_help_init ;;
    update)   _dot_help_update ;;
    doctor)   _dot_help_doctor ;;
    stow|restow|unstow) _dot_help_stow "$cmd" ;;
    migrate)  _dot_help_migrate ;;
    export)   _dot_help_export ;;
  esac
}
