#!/usr/bin/env bash

fail() { printf "$@" >&2; exit 1; }

copy_dot_runtime() {
  local src_repo="$1" dest_repo="$2"
  mkdir -p "$dest_repo/dot"
  cp -RP "$src_repo/dot/bin" "$src_repo/dot/lib" "$src_repo/dot/commands" "$dest_repo/dot/"
  chmod +x "$dest_repo/dot/bin/dot" "$dest_repo/dot/lib/inspect.pl"
}

write_stub() { { printf '#!/usr/bin/env bash\n'; cat; } > "$1" && chmod +x "$1"; }

logging_stubs() {
  local dir="$1" log="$2" tool; shift 2
  for tool in "$@"; do write_stub "$dir/$tool" <<<"printf '$tool %s\\n' \"\$*\" >> \"$log\""; done
}

make_tool_bin() {
  local stub_missing=0 dest tool real_tool
  if [[ "$1" == --stub-missing ]]; then stub_missing=1; shift; fi
  dest="$1"; shift
  mkdir -p "$dest"
  for tool in "$@"; do
    real_tool="$(command -v "$tool" 2>/dev/null || true)"
    if [[ -n "$real_tool" ]]; then
      ln -sf "$real_tool" "$dest/$tool"
    elif ((stub_missing)); then
      printf '#!/bin/sh\nexit 0\n' > "$dest/$tool"
      chmod +x "$dest/$tool"
    fi
  done
}

check() {
  test "$@" || fail '%s:%s: test %s\n' "${BASH_SOURCE[1]}" "${BASH_LINENO[0]}" "$*"
}

contains() {
  local text="$1" needle; shift
  for needle in "$@"; do
    [[ "$text" == *"$needle"* ]] || fail 'Missing "%s" in:\n%s\n' "$needle" "$text"
  done
}

expect() {
  local expected="$1" rc=0; shift
  output="$("$@" 2>&1)" || rc=$?
  [[ "$rc" == "$expected" || ( "$expected" == fail && "$rc" != 0 ) ]] && return 0
  fail '%s:%s: expected %s, got %s for %s\n%s\n' "${BASH_SOURCE[1]}" "${BASH_LINENO[0]}" "$expected" "$rc" "$*" "$output"
}

new_home() {
  home="$scratch/$1"; shift
  mkdir -p "$home"
  local dir
  for dir in "$@"; do mkdir -p "$home/$dir"; done
}

relative_link() {
  local parent="${2%/*}" rel
  mkdir -p "$parent"
  rel="$(perl -MFile::Spec -e 'print File::Spec->abs2rel(@ARGV)' "$1" "$parent")"
  ln -s "$rel" "$2"
}

skill_prompt() {
  local target="$1" skill="$1/.agents/skills/handoffs"
  local driver=(python3 "$pty_driver" --env "HOME=$1" --env "PATH=$2")
  shift 2
  mkdir -p "$skill"
  echo '# pty-copy' > "$skill/SKILL.md"
  echo pty-extra > "$skill/extra.txt"
  local answer
  for answer in '--reply=[y/N]=n' '--eof-after=[y/N]'; do
    "${driver[@]}" --expect-rc 1 "$answer" -- "$@" >/dev/null
    [[ -d "$skill" && ! -L "$skill" && ! -d "$target/.dotfiles-backups" ]] || exit 1
  done
  "${driver[@]}" --reply '[y/N]=y' -- "$@" >/dev/null
  check -L "$skill"
  check "$(cat "$target"/.dotfiles-backups/*/.agents/skills/handoffs/extra.txt)" = pty-extra
}

partial_backup() {
  local target="$1" tools="$2" bin="$1-mv-bin"
  shift 2
  mkdir -p "$bin" "$target"/{.agents,.claude}/skills/handoffs
  echo '# a' > "$target/.agents/skills/handoffs/SKILL.md"
  echo '# b' > "$target/.claude/skills/handoffs/SKILL.md"
  write_stub "$bin/mv" <<STUB
for arg in "\$@"; do
  case "\$arg" in */.claude/skills/handoffs) exit 1 ;; esac
done
exec "$(command -v mv)" "\$@"
STUB
  HOME="$target" PATH="$bin:$tools" expect fail "$@"
  contains "$output" '1 completed backup(s) remain in'
  check "$(cat "$target/.claude/skills/handoffs/SKILL.md")" = '# b'
  check "$(cat "$target"/.dotfiles-backups/*/.agents/skills/handoffs/SKILL.md)" = '# a'
}

assert_linked_to() {
  check -L "$1"
  cmp "$2" "$1"
}

commit_all() {
  git -C "$1" add -A
  git -C "$1" -c user.name=t -c user.email=t@example.com commit -q -m "$2"
}

with_mode() {
  local mode="$1" path="$2" rc=0; shift 2
  chmod "$mode" "$path"
  ( "$@" ) || rc=$?
  chmod 700 "$path"
  return "$rc"
}
