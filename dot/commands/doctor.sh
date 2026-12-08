#!/usr/bin/env bash
# `dot doctor [personal|omarchy|client] [--target DIR]`
# Strictly read-only health check for profile links, skills, Git identity, tools, and PATH.

doc_ok()   { doc_ok_count=$((doc_ok_count + 1));     print_ok "$1"; }
doc_warn() { doc_warn_count=$((doc_warn_count + 1)); print_warn "$1"; }
doc_fail() { doc_fail_count=$((doc_fail_count + 1)); print_fail "$1"; }

_doc_check_tool() {
  local level="$1" tool="$2" label="${3:-$2}" p
  if p="$(command -v "$tool" 2>/dev/null)"; then
    if [[ "$level" == "req" ]]; then doc_ok "Required tool available: $label ($p)"
    else doc_ok "Tool available: $label"; fi
  elif [[ "$level" == "req" ]]; then
    doc_fail "Required tool missing: $label"
  else
    doc_warn "Recommended tool missing: $label"
  fi
}

_doc_links() {
  local noun="$1" linked="$2" total="$3" missing="$4" first="$5" ok_msg="$6"
  if ((linked == total && missing == 0)); then doc_ok "$ok_msg"
  elif ((missing > 0)); then
    if ((missing > 1)); then first="$first (+$((missing - 1)) more)"; fi
    doc_fail "Missing $missing/$total $noun link(s): $first (run dot/bin/dot restow $profile$target_flag)"
  fi
}
_doc_stale() { if (($2 > 0)); then doc_warn "Found $2 stale/dangling $1 link(s) (run dot/bin/dot restow $profile$target_flag)"; fi; }

cmd_doctor() {
  local explicit_profile=""; TARGET_ARG="$HOME"
  while [[ $# -gt 0 ]]; do
    parse_target_opt "$@" || return $?
    if ((PARSE_SHIFT > 0)); then shift "$PARSE_SHIFT"; continue; fi
    case "$1" in
      help|--help|-h) dot_help doctor; return 0 ;;
      -*) print_err "Unknown option: $1"; dot_usage doctor >&2; return 2 ;;
      *)
        [[ -z "$explicit_profile" ]] || { print_err "Unexpected argument: $1"; dot_usage doctor >&2; return 2; }
        explicit_profile="$1"; shift ;;
    esac
  done
  if [[ -n "$explicit_profile" ]]; then set_profile_packages "$explicit_profile" || return $?; fi

  local repo_dir="$DOTFILES_DIR" target target_flag alt_target iso_root
  resolve_target "$TARGET_ARG" || return $?
  dot_mktemp_dir doctor || return 1
  iso_root="$_DOT_CMD_TMP"
  mkdir "$iso_root/work" || return 1
  doc_ok_count=0; doc_warn_count=0; doc_fail_count=0

  local host_os installed profile conflict
  if detect_host_os 2>/dev/null; then host_os="$HOST_OS"; else host_os="$(uname -s)"; fi
  installed="$(dot_inspect profile "$repo_dir" "$target")" || return 1
  if [[ -n "$explicit_profile" ]]; then profile="$explicit_profile"
  elif [[ "$installed" == "omarchy" || "$installed" == "client" ]]; then profile="$installed"
  elif [[ "$host_os" == "omarchy" ]]; then profile="omarchy"
  else profile="personal"; fi

  print_header "dot doctor ($profile) -> $target"

  # 1. Profile and platform consistency.
  if [[ "$installed" == "mixed" ]]; then
    doc_fail "Mixed profile links detected (both client and full/omarchy links exist). Run dot/bin/dot unstow client$target_flag first."
  elif [[ -n "$explicit_profile" ]]; then
    conflict="$(installed_profile_conflict "$explicit_profile" "$installed")"
    if [[ -n "$conflict" ]]; then doc_fail "Target has $conflict links installed while checking $explicit_profile (run dot/bin/dot unstow $conflict$target_flag)."
    elif [[ "$installed" == "none" ]]; then doc_warn "No profile-specific config links found yet (run dot/bin/dot init $profile$target_flag)."
    else doc_ok "Profile $profile matches installed links ($installed)"; fi
  elif [[ "$installed" == "none" ]]; then
    doc_warn "No profile-specific config links found yet; checking expected $profile layout (run dot/bin/dot init$target_flag)."
  else
    doc_ok "Profile $profile detected from installed links ($installed)"
  fi

  case "$profile:$host_os" in
    personal:Darwin|client:Darwin|omarchy:omarchy) doc_ok "Host platform ($host_os) matches profile $profile" ;;
    *) doc_warn "Profile $profile is intended for a different OS (host is $host_os)" ;;
  esac

  # 2. Single-pass batched config, skill, and legacy inventory.
  dot_inspect doctor "$repo_dir" "$target" "$profile" >"$iso_root/inv" || return 1
  local tag a b c d e f git_inc_ok=0
  while IFS= read -r -d '' tag; do
    case "$tag" in
      B)  IFS= read -r -d '' a && IFS= read -r -d '' b && IFS= read -r -d '' c
          doc_fail "$(format_preflight_blocker "$a" "$b" "$c")" ;;
      C)  IFS= read -r -d '' a && IFS= read -r -d '' b && IFS= read -r -d '' c && IFS= read -r -d '' d
          _doc_links config "$a" "$b" "$c" "$d" "Config links: $a/$b linked" ;;
      SC) IFS= read -r -d '' a; _doc_stale "managed config" "$a" ;;
      S)  IFS= read -r -d '' a && IFS= read -r -d '' b && IFS= read -r -d '' c && IFS= read -r -d '' d && IFS= read -r -d '' e && IFS= read -r -d '' f
          _doc_links "agent skill" "$a" "$b" "$c" "$d" "Agent skills: $a/$b linked across $e roots ($f skills)" ;;
      SS) IFS= read -r -d '' a; _doc_stale "agent skill" "$a" ;;
      L)  IFS= read -r -d '' a && IFS= read -r -d '' b
          if ((a > 0)); then doc_warn "Found $a leftover legacy symlink(s) such as $b (run dot/bin/dot migrate --apply$target_flag)"; fi ;;
      GI) IFS= read -r -d '' git_inc_ok ;;
    esac
  done < "$iso_root/inv"

  # 3. Target-scoped Git configuration and identity.
  check_target_git_health "$repo_dir" "$target" "$target_flag" "$iso_root" "$git_inc_ok" || return $?

  # 4. Required/recommended tools and Graphviz PATH check.
  local t found_dot
  for t in stow git zsh nvim; do _doc_check_tool req "$t"; done
  for t in rg fzf tree-sitter gh lazygit; do _doc_check_tool opt "$t"; done
  case "$profile" in
    omarchy)
      for t in omarchy fc-cache ghostty mise zoxide; do _doc_check_tool opt "$t"; done
      if [[ -r "$target/.local/share/fonts/dotfiles-meslo.ttf" ]]; then doc_ok "Meslo Nerd Font linked (~/.local/share/fonts/dotfiles-meslo.ttf)"
      else doc_warn "Meslo Nerd Font missing at $target/.local/share/fonts/dotfiles-meslo.ttf"; fi ;;
    personal)
      ensure_brew_on_path; _doc_check_tool opt brew Homebrew
      if [[ -s "$target/.nvm/nvm.sh" ]]; then doc_ok "NVM installed ($target/.nvm/nvm.sh)"
      else doc_warn "NVM not found at $target/.nvm/nvm.sh"; fi
      if command -v ghostty >/dev/null 2>&1 || command -v wezterm >/dev/null 2>&1; then doc_ok "Terminal emulator available (ghostty/wezterm)"
      else doc_warn "Neither ghostty nor wezterm found on PATH"; fi ;;
    client)
      ensure_brew_on_path; _doc_check_tool opt brew Homebrew
      for t in fnm eslint_d stylua herdr; do _doc_check_tool opt "$t"; done ;;
  esac

  if [[ "$profile" == "personal" || "$profile" == "omarchy" ]]; then
    local same_dot
    found_dot="$(command -v dot 2>/dev/null || true)"
    if [[ -z "$found_dot" ]]; then doc_warn "'dot' is not on PATH (add ~/.dotfiles/dot/bin to PATH or start a new zsh shell)"
    else
      same_dot="$(dot_inspect same-path "$found_dot" "$repo_dir/dot/bin/dot")" || return 1
      if [[ "$same_dot" == "1" ]]; then doc_ok "'dot' on PATH resolves to this checkout ($found_dot)"
      else doc_warn "'dot' on PATH resolves to $found_dot instead of $repo_dir/dot/bin/dot (Graphviz also provides 'dot'; put ~/.dotfiles/dot/bin earlier on PATH)"; fi
    fi
    if [[ ! -d "$target/plugins/diffstream.nvim" || ! -d "$target/plugins/peek-css.nvim" ]]; then
      print_info "Full Neovim profile: local ~/plugins clones absent; first launch requires GitHub access to private rushjs1/diffstream.nvim and rushjs1/peek-css.nvim"
    fi
  fi

  printf 'Summary: %d ok, %d warn, %d fail\n' "$doc_ok_count" "$doc_warn_count" "$doc_fail_count"
  ((doc_fail_count == 0))
}
