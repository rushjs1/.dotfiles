#!/usr/bin/env bash
terminal="$repo_dir/dot/lib/terminal-output.sh"
source "$terminal"
check "$(print_ok 'path\nliteral')" = '[ok]   path\nliteral'
check "$(print_err 'err\tliteral' 2>&1 >/dev/null)" = 'err\tliteral'

if command -v python3 >/dev/null 2>&1; then
  tty_output() {
    python3 "$pty_driver" --env "NO_COLOR=$1" -- bash -c 'source "$1"; '"$2" _ "$terminal" "$scratch/err"
  }
  colors="$(tty_output '' 'print_ok ok; print_warn warn; print_fail fail; print_err err')"
  contains "$colors" $'\033[0;32m' $'\033[0;33m' $'\033[0;31m'
  plain="$(tty_output 0 'print_header hdr; print_ok okmsg; print_err errmsg')"
  [[ "$plain" != *$'\033'* ]] || exit 1
  contains "$plain" '[ok]   okmsg'
  err_only="$(tty_output '' 'print_ok gone >/dev/null; print_err tty-err')"
  contains "$err_only" $'\033[0;31m'
  tty_output '' 'print_err file-err 2>"$2"' >/dev/null
  check "$(cat "$scratch/err")" = file-err
fi
printf 'Passed terminal output color checks\n'

same_help() {
  local expected="$1"; shift
  expect 0 "$@"
  check "$output" = "$expected"
}

overview="$("$dot" --help)"
for flag in -h help; do same_help "$overview" "$dot" "$flag"; done
for flag in help --help; do same_help "$overview" "$dot" help "$flag"; done
[[ "$overview" != *$'\033'* && "$overview" != *'dot migrate && dot migrate --apply'* ]] || exit 1
check "$(wc -l <<< "$overview")" -le 45
commands=(init update doctor stow restow unstow migrate export)
contains "$overview" "${commands[@]}" help personal omarchy client --target=DIR --dry-run NO_COLOR TMPDIR INSTALL_VALET

for cmd in "${commands[@]}"; do
  guide="$("$dot" "$cmd" --help)"
  contains "$guide" "dot $cmd - " "Usage: dot $cmd" EXAMPLES
  for flag in --help -h help; do
    same_help "$guide" "$dot" "$flag" "$cmd"
    same_help "$guide" "$dot" "$cmd" "$flag"
  done
  case "$cmd" in
    init|update|doctor|migrate|export)
      check -L "$repo_dir/dot/bin/dot-$cmd"
      same_help "$guide" "$repo_dir/dot/bin/dot-$cmd" --help ;;
    stow|unstow) [[ "$guide" != *--backup-conflicts* ]] || exit 1 ;;
  esac
  case "$cmd" in
    init) same_help "$guide" "$dot" init omarchy --help ;;
    stow) same_help "$guide" "$dot" stow personal --help ;;
    restow) contains "$guide" --backup-conflicts ;;
    unstow)
      contains "$guide" 'without invoking GNU Stow'
      [[ "$guide" != *'Links canonical skills'* ]] || exit 1 ;;
    update) contains "$guide" --skip-pull ;;
    doctor) contains "$guide" 'skipped on client' ;;
    export)
      contains "$guide" README.md ./-h
      same_help "$guide" "$dot" export /nonexistent/dir --help
      same_help "$guide" "$dot" export -- -h ;;
  esac
done

new_home preview
expect 0 "$dot" stow client --target="$home" -n
expect 0 "$dot" migrate --from="$scratch/missing" --target="$home"
check -z "$(ls -A "$home")"

usage_error() {
  local rc=0
  "$dot" "$@" >"$scratch/stdout" 2>"$scratch/stderr" || rc=$?
  check "$rc" = 2
  check ! -s "$scratch/stdout"
  error="$(cat "$scratch/stderr")"
}
usage_error
contains "$error" "Run 'dot --help'"
for flag in help --help; do
  usage_error "$flag" bogus
  contains "$error" 'Unknown command: bogus' "Run 'dot --help'"
done
usage_error help init extra
contains "$error" 'Unexpected argument: extra' "Run 'dot init --help'"
usage_error help help extra
contains "$error" 'Unexpected argument: extra'
usage_error restow
contains "$error" 'Usage: dot restow' "Run 'dot restow --help'"
usage_error export a b
contains "$error" 'Usage: dot export DIR' "Run 'dot export --help'"

if command -v python3 >/dev/null 2>&1; then
  colors="$(python3 "$pty_driver" --env NO_COLOR= -- "$dot" --help)"
  contains "$colors" $'\033[1;34m' $'\033[0;36m'
  for value in 0 1; do
    plain="$(python3 "$pty_driver" --env "NO_COLOR=$value" -- "$dot" --help)"
    [[ "$plain" != *$'\033'* ]] || exit 1
    contains "$plain" 'LIFECYCLE COMMANDS'
  done
fi
printf 'Passed CLI help guide checks\n'
