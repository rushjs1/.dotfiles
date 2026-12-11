#!/usr/bin/env bash
new_home doctor
mkdir "$scratch/cwd"
echo keep > "$scratch/cwd/keep.txt"
( cd "$scratch/cwd" && TMPDIR="$scratch/nonexistent" expect 1 "$dot" doctor personal --target "$home" )
check "$(cat "$scratch/cwd/keep.txt")" = keep

tools="$scratch/failures"
mkdir "$tools"
write_stub "$tools/mktemp" <<'STUB'
case "$*" in
  *init-conflicts*|*stow-migration*) echo "$*" >> "$HOME/mktemp.log"; exit 1 ;;
esac
exec /usr/bin/mktemp "$@"
STUB
write_stub "$tools/uname" <<<'echo Darwin'
new_home init
echo preserve > "$home/.zshrc"
HOME="$home" PATH="$tools:$PATH" expect 1 "$dot" init client --backup-conflicts --skip-packages --skip-git
contains "$(cat "$home/mktemp.log")" init-conflicts
check "$(cat "$home/.zshrc")" = preserve

new_home migration
ln -s "$repo_dir/.zshrc" "$home/.zshrc"
HOME="$home" PATH="$tools:$PATH" expect 1 "$dot" migrate --apply
contains "$(cat "$home/mktemp.log")" stow-migration
check -L "$home/.zshrc"

write_stub "$tools/ln" <<'STUB'
for arg in "$@"; do
  case "$arg" in */handoffs) exit 7 ;; esac
done
exec /usr/bin/ln "$@"
STUB
new_home first-link
PATH="$tools:$PATH" expect 7 "$dot" stow client --target "$home"

if [[ -r /etc/os-release ]] && (ID=""; source /etc/os-release && [[ "$ID" == omarchy ]]); then
  new_home omarchy
  write_stub "$tools/omarchy" <<<'exit 7'
  rm "$tools/uname"
  HOME="$home" PATH="$tools:$PATH" expect 7 "$dot" init omarchy --skip-git
  check ! -L "$home/.zshrc"
  HOME="$home" PATH="$tools:$PATH" expect 7 "$dot" update omarchy --skip-pull
fi

write_stub "$tools/perl" <<'STUB'
for arg in "$@"; do
  case "$arg" in normalize|repo-link) echo "failed $arg" >&2; exit 2 ;; esac
done
exec /usr/bin/perl "$@"
STUB
new_home inspector
PATH="$tools:$PATH" expect 1 "$dot" migrate --target "$home" --from "$scratch/missing"
contains "$output" 'failed normalize'
ln -s "$repo_dir/home/common/.config/dotfiles/git.inc" "$home/.gitconfig"
PATH="$tools:$PATH" expect 1 "$dot" doctor personal --target "$home"
contains "$output" 'failed repo-link'

rel=$'.config/nvim/ends\n/init.lua'
new_home newline "${rel%/*}"
ln -s "$repo_dir/work-env/home/$rel" "$home/$rel"
expect 0 "$dot" migrate --apply --target "$home"
check ! -L "$home/$rel"
check -L "$home"/.dotfiles-backups/*/"$rel"

new_home unreadable .config/nvim/locked
(
  trap 'chmod 700 "$home/.config/nvim/locked"' EXIT
  chmod 000 "$home/.config/nvim/locked"
  expect 1 "$dot" migrate --target "$home"
)
for parent in .gemini/config .config/hypr; do
  case "$parent" in
    .gemini/config) file=skills/handoffs; source_path=skills/handoffs ;;
    .config/hypr) file=bindings.lua; source_path=hypr/bindings.lua ;;
  esac
  new_home "locked-${parent##*/}" "$parent" .gemini/config/skills
  ln -s "$repo_dir/.zshrc" "$home/.zshrc"
  ln -s "$repo_dir/$source_path" "$home/$parent/$file"
  (
    trap 'chmod 700 "$home/$parent"' EXIT
    chmod 000 "$home/$parent"
    expect 1 "$dot" migrate --apply --target "$home"
  )
  [[ -L "$home/.zshrc" && -L "$home/$parent/$file" && ! -d "$home/.dotfiles-backups" ]] || exit 1
done

new_home hidden
repo="$scratch/skills-repo"
copy_dot_runtime "$repo_dir" "$repo"
mkdir -p "$repo"/{home/common,home/full,skills/visible,skills/.disabled}
echo ok > "$repo/home/common/.ideavimrc"
for skill in visible .disabled; do echo "# $skill" > "$repo/skills/$skill/SKILL.md"; done
"$repo/dot/bin/dot" stow personal --target "$home"
check -L "$home/.agents/skills/visible"
cmp "$repo/skills/visible/SKILL.md" "$home/.agents/skills/visible/SKILL.md"
[[ ! -L "$home/.agents/skills/.disabled" && ! -e "$home/.agents/skills/.disabled" ]] || exit 1
printf 'Passed Phase 4 adversarial regression checks\n'
