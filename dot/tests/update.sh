#!/usr/bin/env bash
work="$scratch/checkout"
upstream="$scratch/upstream"
tools="$scratch/tools"
log="$scratch/brew.log"
new_home client .config/git
make_tool_bin --stub-missing "$tools" stow git zsh nvim
write_stub "$tools/uname" <<<'echo Darwin'
logging_stubs "$tools" "$log" brew

local_git() { git -C "$work" "$@"; }
publish() {
  commit_all "$upstream" "$1"
  git -C "$upstream" push -q origin HEAD
}
update() {
  local status="$1"; shift
  HOME="$home" PATH="$tools:$PATH" expect "$status" "$work/dot/bin/dot" update "$@"
}

git init --bare -q "$scratch/remote.git"
git clone -q "$scratch/remote.git" "$work"
copy_dot_runtime "$repo_dir" "$work"
mkdir -p "$work"/{home/common/.config/{app,dotfiles},home/client,home/full,packages,examples/git}
cp "$repo_dir/home/common/.config/dotfiles/git.inc" "$work/home/common/.config/dotfiles/"
cp "$repo_dir/packages/Brewfile.client" "$work/packages/"
cp "$repo_dir/examples/git/gitconfig.personal" "$work/examples/git/"
echo old-app > "$work/home/common/.config/app/old.conf"
echo client-zsh > "$work/home/client/.zshrc"
echo full-zsh > "$work/home/full/.zshrc"
for skill in handoffs incremental-commits simplification; do
  mkdir -p "$work/skills/$skill"
  echo "# $skill" > "$work/skills/$skill/SKILL.md"
done
commit_all "$work" initial
branch="$(local_git rev-parse --abbrev-ref HEAD)"
local_git push -qu origin "$branch"
git clone -q "$scratch/remote.git" "$upstream"

HOME="$home" PATH="$tools:$PATH" expect 0 "$work/dot/bin/dot" init client --skip-git
cp "$work/examples/git/gitconfig.personal" "$home/.gitconfig"
printf '[user]\n\tname = Update Fixture\n\temail = update@fixture.test\n' > "$home/.config/git/personal.inc"
assert_linked_to "$home/.config/app/old.conf" "$work/home/common/.config/app/old.conf"

echo stray > "$work/home/common/untracked.txt"
: > "$log"
update 1
update 1 --dry-run
check ! -s "$log"
update 0 --skip-pull --dry-run
contains "$output" 'Skipping git pull (--skip-pull)'
rm "$work/home/common/untracked.txt"

mv "$upstream"/home/common/.config/app/{old,new}.conf
publish 'rename app config'
head="$(local_git rev-parse HEAD)"
update 0 --dry-run
contains "$output" 'Would run: git -C'
check "$(local_git rev-parse HEAD)" = "$head"
check ! -e "$work/.git/FETCH_HEAD"
: > "$log"
update 0
contains "$output" 'Update completed'
contains "$(cat "$log")" "brew bundle --no-upgrade --file=$work/packages/Brewfile.client"
check ! -L "$home/.config/app/old.conf"
assert_linked_to "$home/.config/app/new.conf" "$work/home/common/.config/app/new.conf"

incoming=.config/incoming/config.toml
mkdir -p "$home/.config/incoming" "$upstream/home/common/.config/incoming"
echo local > "$home/$incoming"
echo upstream > "$upstream/home/common/$incoming"
publish 'add conflicting config'
: > "$log"
update 1
contains "$output" 'Checkout advanced to' 'dot/bin/dot restow client --backup-conflicts'
check "$(local_git rev-parse HEAD)" = "$(git -C "$upstream" rev-parse HEAD)"
check ! -L "$home/$incoming"
check "$(cat "$home/$incoming")" = local
check ! -s "$log"
HOME="$home" PATH="$tools:$PATH" expect 0 "$work/dot/bin/dot" restow client --backup-conflicts
assert_linked_to "$home/$incoming" "$work/home/common/$incoming"
update 0 --skip-pull --skip-packages

local_git checkout -q --detach HEAD
update 0 --skip-packages
contains "$output" 'Detached HEAD or no upstream' 'Update completed'
local_git checkout -q "$branch"

no_stow="$scratch/no-stow"
make_tool_bin "$no_stow" bash env git perl find awk grep rm mv mktemp readlink dirname basename
cp "$tools"/{uname,brew} "$no_stow/"
HOME="$home" PATH="$no_stow" expect 0 "$work/dot/bin/dot" update --skip-pull --dry-run
contains "$output" 'pending package step'
HOME="$home" PATH="$no_stow" expect 1 "$work/dot/bin/dot" update --skip-pull --skip-packages --dry-run

echo cache.local > "$upstream/.gitignore"
publish 'ignore local cache'
update 0 --skip-packages
for file in cache.local $'\n'; do
  if [[ "$file" == $'\n' ]]; then echo '*' > "$work/.git/info/exclude"; fi
  echo precious > "$work/$file"
  echo upstream > "$upstream/$file"
  git -C "$upstream" add -f -- "$file"
  publish 'track an ignored file'
  head="$(local_git rev-parse HEAD)"
  if [[ "$file" == $'\n' ]]; then
    local_git fetch -q origin
    update 1 --skip-packages --dry-run
    contains "$output" 'would overwrite ignored local file'
  fi
  update 1 --skip-packages
  contains "$output" 'would overwrite ignored local file'
  check "$(cat "$work/$file")" = precious
  check "$(local_git rev-parse HEAD)" = "$head"
  rm -- "$work/$file"
  local_git pull -q --ff-only
done
: > "$work/.git/info/exclude"

# A failed fetch must not merge a cached tip after the remote branch disappears.
local_git checkout -qb retired
local_git push -qu origin retired
git -C "$upstream" fetch -q origin
git -C "$upstream" checkout -qb retired origin/retired
echo tip > "$upstream/home/common/retired.txt"
publish 'advance retired branch'
local_git fetch -q origin
git -C "$upstream" push -q origin :retired
head="$(local_git rev-parse HEAD)"
update 1 --skip-packages
contains "$output" 'git fetch failed'
check "$(local_git rev-parse HEAD)" = "$head"
check ! -L "$home/retired.txt"
local_git checkout -q "$branch"
git -C "$upstream" checkout -q "$branch"

echo ahead > "$work/local.txt"
commit_all "$work" 'local commit'
update 0 --skip-packages
contains "$output" 'Checkout already up to date'
echo dirty > "$work/home/common/dirty.txt"
echo '[user' > "$home/.gitconfig"
update 1 --skip-packages
[[ ! -e "$home/dirty.txt" && ! -L "$home/dirty.txt" ]] || exit 1
rm "$work/home/common/dirty.txt"
update 1 --skip-pull --skip-packages
contains "$output" 'Post-update dot doctor reported failures'
cp "$work/examples/git/gitconfig.personal" "$home/.gitconfig"

head="$(local_git rev-parse HEAD)"
echo diverged > "$upstream/remote.txt"
publish 'upstream commit'
: > "$log"
update 1
contains "$output" 'diverged' '--skip-pull'
check "$(local_git rev-parse HEAD)" = "$head"
check ! -s "$log"

new_home dangling
work="$scratch/dangling-repo"
mkdir -p "$work"/{home/common,home/client,skills}
copy_dot_runtime "$repo_dir" "$work"
echo dangling-client > "$work/home/client/.zshrc"
ln -s "$scratch/no-such-git-meta" "$work/.git"
update 1 client --skip-packages
contains "$output" 'Failed to inspect Git checkout'
[[ ! -e "$home/.zshrc" && ! -L "$home/.zshrc" ]] || exit 1
printf 'Passed dot update checks\n'
