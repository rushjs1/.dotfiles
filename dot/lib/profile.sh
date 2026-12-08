#!/usr/bin/env bash
# Host OS detection, profile package mapping, and profile resolution from
# stateless symlink evidence.

detect_host_os() {
  local os_name
  os_name="$(uname -s)" || return 1
  case "$os_name" in
    Darwin) HOST_OS="Darwin"; return 0 ;;
    Linux)
      if [[ ! -r /etc/os-release ]] || ! ( ID=""; source /etc/os-release && [[ "${ID:-}" == "omarchy" ]] ); then
        print_err "Unsupported Linux distribution. This installer supports macOS and Omarchy."
        return 1
      fi
      HOST_OS="omarchy"; return 0
      ;;
    *)
      print_err "Unsupported operating system: $os_name. This installer supports macOS and Omarchy."
      return 1
      ;;
  esac
}

set_profile_packages() {
  case "$1" in
    personal) packages=(common full) ;;
    omarchy)  packages=(common full omarchy) ;;
    client)   packages=(common client) ;;
    *)        print_err "Unknown profile: $1"; return 2 ;;
  esac
}

# Resolve profile for host-aware commands (init, update):
# explicit compatible profile > installed evidence > host OS default.
# Sets HOST_OS, INSTALLED_EVIDENCE, and RESOLVED_PROFILE.
resolve_host_profile() {
  local repo_dir="$1" target="$2" explicit="${3:-}"
  local target_flag
  target_flag="$(format_target_flag "$target")"

  detect_host_os || return 1

  if [[ -n "$explicit" ]]; then
    case "$HOST_OS:$explicit" in
      Darwin:personal|Darwin:client|omarchy:omarchy) ;;
      Darwin:*)  print_err "Profile $explicit is not supported on macOS. Use personal or client."; return 2 ;;
      omarchy:*) print_err "Profile $explicit is not supported on Omarchy. Use omarchy."; return 2 ;;
    esac
  fi

  INSTALLED_EVIDENCE="$(dot_inspect - profile "$repo_dir" "$target")" || return 1
  if [[ "$INSTALLED_EVIDENCE" == "mixed" ]]; then
    print_err "Mixed profile links detected in $target (both client and full/omarchy links exist)."
    print_err "Unstow one profile first (for example: dot/bin/dot unstow client$target_flag) before continuing."
    return 1
  fi

  if [[ -n "$explicit" ]]; then
    local installed_name=""
    case "$explicit:$INSTALLED_EVIDENCE" in
      personal:client|omarchy:client) installed_name="client" ;;
      client:full)                    installed_name="personal" ;;
      client:omarchy|personal:omarchy) installed_name="omarchy" ;;
    esac
    if [[ -n "$installed_name" ]]; then
      print_err "Target $target currently has $installed_name links installed."
      print_err "Run dot/bin/dot unstow $installed_name$target_flag before switching to $explicit."
      return 1
    fi
    RESOLVED_PROFILE="$explicit"
    return 0
  fi

  case "$HOST_OS:$INSTALLED_EVIDENCE" in
    Darwin:none|Darwin:full)           RESOLVED_PROFILE="personal" ;;
    Darwin:client)                     RESOLVED_PROFILE="client" ;;
    omarchy:none|omarchy:full|omarchy:omarchy) RESOLVED_PROFILE="omarchy" ;;
    Darwin:omarchy)
      print_err "Target $target currently has omarchy links installed, which is not supported on macOS."
      print_err "Run dot/bin/dot unstow omarchy$target_flag before running on macOS."
      return 1
      ;;
    omarchy:client)
      print_err "Target $target currently has client links installed, which is not supported on Omarchy."
      print_err "Run dot/bin/dot unstow client$target_flag before running on Omarchy."
      return 1
      ;;
  esac
}
