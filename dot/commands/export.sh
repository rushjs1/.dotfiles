#!/usr/bin/env bash
# `dot export DIR`
# Rebuilds the standalone client repository (`dotfiles-minimal`) from the client profile.

_export_git_common_dir_x() {
  local raw
  raw="$(git -C "$1" rev-parse --git-common-dir && printf x)" || return 1
  raw="${raw%$'\nx'}"
  [[ -n "$raw" ]] || return 1
  (CDPATH= cd -- "$1" && CDPATH= cd -- "$raw" && pwd -P && printf x)
}

cmd_export() {
  case "${1:-}" in help|--help|-h) dot_help export; return 0 ;; esac
  local arg
  for arg in "$@"; do
    case "$arg" in --help|-h) dot_help export; return 0 ;; esac
  done
  if [[ $# -ne 1 ]]; then dot_usage export >&2; return 2; fi
  require_existing_dir "$1" "Export target" || return $?

  local repo_dir="$DOTFILES_DIR" out_dir top_raw top_dir=""
  out_dir="$(resolve_dir_x "$1")" || return 1
  out_dir="${out_dir%$'\nx'}"

  top_raw="$(git -C "$out_dir" rev-parse --show-toplevel 2>/dev/null && printf x || true)"
  top_raw="${top_raw%$'\nx'}"
  if [[ -n "$top_raw" ]]; then
    top_dir="$(resolve_dir_x "$top_raw")" || return 1
    top_dir="${top_dir%$'\nx'}"
  fi
  if [[ -z "$top_dir" || "$top_dir" != "$out_dir" ]]; then
    print_err "Export target must be the root of a Git checkout: $out_dir"; return 2
  fi

  # Never touch this repository, any of its worktrees, or an ancestor/descendant folder.
  local out_git repo_git out_prefix="${out_dir%/}/" same_repo=0 p
  out_git="$(_export_git_common_dir_x "$out_dir")" || return 1
  out_git="${out_git%$'\nx'}"
  repo_git="$(_export_git_common_dir_x "$repo_dir" 2>/dev/null || true)"; repo_git="${repo_git%$'\nx'}"
  for p in "$repo_dir" "$repo_git"; do
    [[ -n "$p" ]] || continue
    case "${p%/}/" in "$out_prefix"*) same_repo=1 ;; esac
    case "$out_prefix" in "${p%/}/"*) same_repo=1 ;; esac
  done
  if ((same_repo)) || [[ "$out_git" == "$repo_git" ]]; then
    print_err "Export target must be a separate repository, not this one: $out_dir"; return 2
  fi

  local status stage_entries index_entries
  status="$(git -C "$out_dir" status --porcelain --untracked-files=all --ignored --ignore-submodules=none)"
  if [[ -n "$status" ]]; then
    print_err "Export target has uncommitted, untracked, or ignored files. Clean it first: $out_dir"; return 1
  fi
  stage_entries="$(git -C "$out_dir" ls-files -s)"
  if printf '%s\n' "$stage_entries" | awk '/^160000 / { found=1 } END { exit !found }'; then
    print_err "Export target contains Git submodules; refusing to clear it: $out_dir"; return 1
  fi
  index_entries="$(git -C "$out_dir" ls-files -v)"
  if printf '%s\n' "$index_entries" | awk '/^[a-zS] / { found=1 } END { exit !found }'; then
    print_err "Export target has assume-unchanged or skip-worktree entries; clean them first: $out_dir"; return 1
  fi

  dot_mktemp_dir export || return 1
  local build="$_DOT_CMD_TMP" skill name
  mkdir "$build/linked" "$build/repo"

  run_sub_dot stow client --target "$build/linked" >/dev/null
  cp -RL "$build/linked" "$build/repo/home"
  find "$build/repo/home" -name .DS_Store -exec rm -f -- {} +
  for p in .config/dotfiles .gemini .pi; do rm -rf -- "$build/repo/home/$p"; done

  # Link Claude Code skills to .agents/skills instead of keeping a second copy.
  shopt -s nullglob
  for skill in "$build/repo/home/.claude/skills"/*; do
    name="${skill##*/}"
    rm -rf -- "$skill"
    ln -s "../../.agents/skills/$name" "$skill"
  done
  shopt -u nullglob

  cp "$repo_dir/packages/Brewfile.client" "$build/repo/Brewfile"
  cp "$repo_dir/exports/client/install.sh" "$repo_dir/exports/client/README.md" "$build/repo/"

  find "$out_dir" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf -- {} +
  cp -RP "$build/repo/." "$out_dir/"

  git -C "$out_dir" status --short --untracked-files=normal
  print_ok "Review the changes in $out_dir, then commit and push them."
}
