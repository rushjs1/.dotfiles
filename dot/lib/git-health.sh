#!/usr/bin/env bash
# Target-scoped Git configuration health check for `dot doctor`.
# Isolates Git with env -i and canonicalized GIT_CEILING_DIRECTORIES.

make_isolated_git_root() {
  local base="${TMPDIR:-/tmp}" root="" phys=""
  if [[ "$base" == *:* ]]; then base="/tmp"; fi
  root="$(mktemp -d "$base/dot-doctor-git.XXXXXX")" || return 1
  [[ -n "$root" && -d "$root" ]] || return 1
  phys="$(resolve_dir_x "$root")" || { rmdir -- "$root" 2>/dev/null || true; return 1; }
  root="${phys%$'\nx'}"
  if [[ "$root" == *:* ]]; then
    rmdir -- "$root" 2>/dev/null || true
    root="$(mktemp -d /tmp/dot-doctor-git.XXXXXX)" || return 1
    [[ -n "$root" && -d "$root" ]] || return 1
    phys="$(resolve_dir_x "$root")" || { rmdir -- "$root" 2>/dev/null || true; return 1; }
    root="${phys%$'\nx'}"
  fi
  mkdir -p "$root/work" || { rm -rf -- "$root" 2>/dev/null || true; return 1; }
  printf '%sx' "$root"
}

_doc_git() {
  local iso_root="$1" target="$2"; shift 2
  env -i PATH="$PATH" HOME="$target" XDG_CONFIG_HOME="$target/.config" \
    GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$iso_root" git -C "$iso_root/work" "$@"
}

check_target_git_health() {
  local repo_dir="$1" target="$2" target_flag="$3" iso_root="$4" git_inc_ok="$5"
  local git_inc="$target/.config/dotfiles/git.inc" gc="$target/.gitconfig" gc_usable=0 gc_dest=""

  if ((git_inc_ok)); then doc_ok "Shared Git defaults linked (~/.config/dotfiles/git.inc)"
  else doc_fail "Shared Git defaults link missing or invalid at $git_inc"; fi

  if [[ -L "$gc" ]]; then
    local is_repo is_leg
    gc_dest="$(readlink "$gc")"
    is_repo="$(dot_inspect - repo-link "$gc" "$repo_dir")" || return 1
    if [[ "$is_repo" == "1" ]]; then
      is_leg="$(dot_inspect - is-legacy-config "$repo_dir" "$target" ".gitconfig")" || return 1
      if [[ "$is_leg" == "1" ]]; then
        doc_fail "~/.gitconfig is a legacy symlink into this repository ($gc_dest). Run dot/bin/dot migrate --apply$target_flag so git config --global stays local."
      else
        doc_fail "~/.gitconfig is a symlink into this repository ($gc_dest). Replace it with a regular local copy (see examples/git/README.md) so git config --global never edits tracked files."
      fi
    else
      doc_warn "~/.gitconfig is a symlink -> $gc_dest (keep ~/.gitconfig as a regular local file)"
      if [[ -f "$gc" ]]; then gc_usable=1; fi
    fi
  elif [[ ! -e "$gc" ]]; then
    doc_warn "Local ~/.gitconfig not found (run dot/bin/dot init$target_flag or see examples/git/README.md)"
    gc_usable=1
  elif [[ ! -f "$gc" ]]; then
    doc_fail "~/.gitconfig exists but is not a regular file"
  else
    gc_usable=1
  fi

  ((gc_usable)) || return 0
  if ! command -v git >/dev/null 2>&1; then
    doc_fail "Cannot validate Git configuration because git is not installed"; return 0
  fi

  local list_f="$iso_root/git-list" err_f="$iso_root/git-err" id_f="$iso_root/git-id"
  if ! _doc_git "$iso_root" "$target" config --includes --list --show-origin -z >"$list_f" 2>"$err_f"; then
    doc_fail "Malformed Git configuration under $target ($(cat "$err_f"))"; return 0
  fi
  if [[ -f "$gc" && ! -L "$gc" ]]; then doc_ok "Local ~/.gitconfig is a valid regular file"; fi

  local inc_rc=0
  perl -MCwd=abs_path -e '
    my ($exp, $inc, $file) = @ARGV;
    open my $fh, "<", $file or exit 2; local $/; my @f = split /\0/, <$fh>;
    my $ea = abs_path($exp);
    for (my $i = 0; $i + 1 < @f; $i += 2) {
      next unless $f[$i] =~ /^file:(.*)$/s;
      my $p = $1; my $pa = abs_path($p);
      exit 0 if $p eq $inc || $p eq $exp || (defined $pa && defined $ea && $pa eq $ea);
    }
    exit 1;
  ' -- "$repo_dir/home/common/.config/dotfiles/git.inc" "$git_inc" "$list_f" || inc_rc=$?
  if [[ $inc_rc -eq 0 ]]; then
    doc_ok "Shared Git fragment (~/.config/dotfiles/git.inc) actively included by Git"
  elif [[ $inc_rc -eq 1 ]]; then
    if [[ -e "$gc" ]]; then doc_warn "Local ~/.gitconfig does not include ~/.config/dotfiles/git.inc (see examples/git/README.md)"; fi
  else
    print_err "Failed to inspect Git include list under $target"; return 1
  fi

  local gname="" gemail="" gorig="" has_name=0 has_email=0 has_inc_if=""
  if _doc_git "$iso_root" "$target" config --includes --show-origin -z --get user.name >"$id_f" 2>/dev/null; then
    has_name=1; gname="$(perl -0777 -ne 'my @f=split/\0/; print $f[1] if @f>=2' -- "$id_f")"
  fi
  if _doc_git "$iso_root" "$target" config --includes --show-origin -z --get user.email >"$id_f" 2>/dev/null; then
    has_email=1
    gorig="$(perl -0777 -ne 'my @f=split/\0/; print $f[0] if @f>=1' -- "$id_f")"
    gemail="$(perl -0777 -ne 'my @f=split/\0/; print $f[1] if @f>=2' -- "$id_f")"
  fi

  if [[ -n "$gname" && -n "$gemail" ]]; then
    doc_ok "Default Git identity: $gname <$gemail> ($gorig)"
  elif ((has_name || has_email)); then
    doc_warn "Default Git user.name or user.email is empty or incomplete (see examples/git/README.md)"
  else
    has_inc_if="$(_doc_git "$iso_root" "$target" config --includes --name-only --get-regexp '^includeif\.' 2>/dev/null || true)"
    if [[ -n "$has_inc_if" ]]; then
      doc_info "No default Git identity outside conditional roots (includeIf configured; verify inside a repo with git config --show-origin --get user.email)"
    else
      doc_warn "Default Git user.name or user.email is unset (see examples/git/README.md)"
    fi
  fi
}
