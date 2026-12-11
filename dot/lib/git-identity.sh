#!/usr/bin/env bash
# Interactive, staged local Git identity setup for `dot init`.
# Validates every existing fragment and collects all answers before writing any file.

_git_check_fragment() {
  local f="$1"
  if [[ -L "$f" ]]; then
    print_warn "Refusing to use symlinked identity fragment $f; configure Git identity manually"; return 2
  elif [[ -e "$f" && ! -f "$f" ]]; then
    print_warn "$f exists and is not a regular file; configure Git identity manually"; return 2
  elif [[ ! -f "$f" ]]; then
    return 0
  elif [[ ! -r "$f" ]]; then
    print_warn "Existing identity fragment $f is not readable; configure Git identity manually"; return 2
  elif ! command -v git >/dev/null 2>&1; then
    print_warn "Cannot validate existing identity fragment $f without git; install git or configure ~/.gitconfig manually"; return 2
  elif ! git config --file "$f" --list >/dev/null 2>&1; then
    print_warn "Existing identity fragment $f has invalid Git syntax; fix it before configuring ~/.gitconfig"; return 2
  fi
  return 1
}

_git_quote() { perl -e 'my $s=$ARGV[0]; $s=~s/\\/\\\\/g; $s=~s/"/\\"/g; print "\"$s\""' -- "$1"; }

_git_fill_fragment() {
  local qn qe
  if command -v git >/dev/null 2>&1; then
    git config --file "$1" user.name "$2" && git config --file "$1" user.email "$3"
  else
    qn="$(_git_quote "$2")" && qe="$(_git_quote "$3")" && printf '[user]\n\tname = %s\n\temail = %s\n' "$qn" "$qe" >"$1"
  fi
}

_git_write_fragment() {
  local target="$1" dest="$2" tmp_f
  tmp_f="$(mktemp "$target/.config/git/.dot-id.XXXXXX")" || return 1
  chmod 600 "$tmp_f" && _git_fill_fragment "$tmp_f" "$3" "$4" && mv -- "$tmp_f" "$dest" && return 0
  rm -f -- "$tmp_f"; return 1
}

setup_local_git_identity() {
  local repo_dir="$1" target="$2" gc="$2/.gitconfig" mode=""
  if [[ -f "$gc" && ! -L "$gc" ]]; then print_ok "Local ~/.gitconfig already present"; return 0; fi
  if [[ -L "$gc" || -e "$gc" ]];   then print_warn "$gc exists as a non-regular file; leaving untouched"; return 0; fi
  if [[ ! -t 0 || ! -t 1 ]];       then print_info "Configure local Git identity: see examples/git/README.md"; return 0; fi

  printf 'Configure local ~/.gitconfig now? [personal/work/both/skip] (skip): '
  if ! read -r mode; then printf '\n'; print_skip "Skipped local Git identity setup"; return 0; fi
  case "$mode" in
    personal|work|both) ;;
    ""|skip) print_skip "Skipped local Git identity setup (see examples/git/README.md)"; return 0 ;;
    *)       print_skip "Unrecognized choice ($mode); skipped local Git identity setup"; return 0 ;;
  esac

  if [[ -L "$target/.config" || -L "$target/.config/git" ]]; then
    print_warn "Refusing to write Git identity through symlinked .config/git; configure manually"; return 0
  elif [[ -e "$target/.config/git" && ! -d "$target/.config/git" ]]; then
    print_warn "$target/.config/git exists and is not a directory; configure manually"; return 0
  fi

  local labels=() files=() to_write=() names=() emails=() i rc in_n in_e
  if [[ "$mode" == "personal" || "$mode" == "both" ]]; then labels+=(Personal); files+=("$target/.config/git/personal.inc"); fi
  if [[ "$mode" == "work"     || "$mode" == "both" ]]; then labels+=(Work);     files+=("$target/.config/git/work.inc"); fi

  for ((i = 0; i < ${#labels[@]}; i++)); do
    rc=0; _git_check_fragment "${files[$i]}" || rc=$?
    [[ $rc -eq 2 ]] && return 0
    to_write+=("$((rc == 0 ? 1 : 0))"); names+=(""); emails+=("")
  done

  for ((i = 0; i < ${#labels[@]}; i++)); do
    ((to_write[i])) || continue
    printf '%s Git user.name: ' "${labels[$i]}"
    read -r in_n || { printf '\n'; print_skip "Aborted local Git setup on EOF; no files written"; return 0; }
    printf '%s Git user.email: ' "${labels[$i]}"
    read -r in_e || { printf '\n'; print_skip "Aborted local Git setup on EOF; no files written"; return 0; }
    if [[ -z "$in_n" || -z "$in_e" ]]; then print_skip "Name and email are required; no Git files written"; return 0; fi
    names[i]="$in_n"; emails[i]="$in_e"
  done

  mkdir -p "$target/.config/git"
  for ((i = 0; i < ${#labels[@]}; i++)); do
    if ((to_write[i])); then _git_write_fragment "$target" "${files[$i]}" "${names[$i]}" "${emails[$i]}"; fi
  done
  local tmp_gc=""
  tmp_gc="$(mktemp "$target/.gitconfig.dot-init.XXXXXX")" || return 1
  cp "$repo_dir/examples/git/gitconfig.$mode" "$tmp_gc" || { rm -f -- "$tmp_gc"; return 1; }
  mv -- "$tmp_gc" "$gc" || { rm -f -- "$tmp_gc"; return 1; }
  print_ok "Configured local ~/.gitconfig ($mode)"
}
