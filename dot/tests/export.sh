#!/usr/bin/env bash
client="$scratch/export repo"
git init -q "$client"
printf 'stale\n' > "$client/stale.txt"
printf 'local.env\n' > "$client/.gitignore"
commit_all "$client" init

for file in wip.txt local.env; do
  printf 'uncommitted\n' > "$client/$file"
  expect 1 "$dot" export "$client"
  if [[ "$file" == wip.txt ]]; then
    git -C "$client" config status.showUntrackedFiles no
    expect 1 "$dot" export "$client"
    git -C "$client" config --unset status.showUntrackedFiles
  fi
  check "$(cat "$client/$file")" = uncommitted
  check -f "$client/stale.txt"
  rm "$client/$file"
done
for flag in assume-unchanged skip-worktree; do
  git -C "$client" update-index "--$flag" stale.txt
  printf 'local-edit\n' > "$client/stale.txt"
  expect 1 "$dot" export "$client"
  check "$(cat "$client/stale.txt")" = local-edit
  git -C "$client" update-index "--no-$flag" stale.txt
  git -C "$client" checkout -- stale.txt
done

sub="$scratch/export with sub"
git init -q "$sub"
git -C "$sub" -c protocol.file.allow=always submodule add -q "$client" sub
commit_all "$sub" submodule
printf 'sub-secret\n' > "$sub/sub/local.env"
expect 1 "$dot" export "$sub"
check -f "$sub/sub/local.env"

mkdir "$scratch/bad-index"
write_stub "$scratch/bad-index/git" <<STUB
case " \$* " in *" ls-files "*) exit 128 ;; esac
exec "$(command -v git)" "\$@"
STUB
PATH="$scratch/bad-index:$PATH" expect 128 "$dot" export "$client"
check -f "$client/stale.txt"

for name in 'export not git' 'export broken git' $'export repo\n'; do
  new_home "$name"
  if [[ "$name" == 'export broken git' ]]; then printf 'gitdir: %s/missing\n' "$scratch" > "$home/.git"; fi
  printf 'keep\n' > "$home/keep.txt"
  expect 2 "$dot" export "$home"
  check -f "$home/keep.txt"
done
check -f "$client/stale.txt"
check -z "$(git -C "$client" status --porcelain)"

ln -s "$client" "$scratch/export link"
expect 0 "$dot" export "$scratch/export link"
contains "$output" 'D stale.txt'
check -d "$client/.git"
check ! -e "$client/stale.txt"
cmp "$repo_dir/packages/Brewfile.client" "$client/Brewfile"
for file in install.sh README.md; do cmp "$repo_dir/exports/client/$file" "$client/$file"; done
check -x "$client/install.sh"
bash -n "$client/install.sh"
for file in .zshrc .config/nvim/lua/john/lazy.lua; do cmp "$repo_dir/home/client/$file" "$client/home/$file"; done
cmp "$repo_dir/home/common/.config/nvim/init.lua" "$client/home/.config/nvim/init.lua"
for file in .config/dotfiles .gemini .pi .wezterm.lua .config/nvim/lua/john/extras .config/nvim/after; do
  check ! -e "$client/home/$file"
done
expect 1 grep -rlE 'john\.extras|vue_ls|blade|rushjs1/(diffstream|peek-css|nuxt-goto)' "$client/home"

agents=.agents/skills
claude=.claude/skills
allowed=(handoffs incremental-commits simplification)
for skill in "${allowed[@]}"; do
  check -f "$client/home/$agents/$skill/SKILL.md"
  check ! -L "$client/home/$agents/$skill"
  check "$(readlink "$client/home/$claude/$skill")" = "../../$agents/$skill"
done
check "$(find "$client/home" -type l | wc -l)" -eq "${#allowed[@]}"
expect 1 "$dot" export "$client"
commit_all "$client" export
expect 0 "$dot" export "$client"
check -z "$(git -C "$client" status --porcelain)"

copy="$scratch/export source"
git init -q "$copy"
cp -RP "$repo_dir"/{dot,home,skills,packages,exports} "$copy/"
printf 'finder\n' > "$copy/skills/handoffs/.DS_Store"
commit_all "$copy" copy
git -C "$copy" worktree add -q --detach "$scratch/export worktree"
for dir in "$copy" "$copy/home" "$scratch/export worktree"; do
  expect 2 "$copy/dot/bin/dot" export "$dir"
done
check -x "$copy/dot/bin/dot"
check -d "$copy/home/common"
check -x "$scratch/export worktree/dot/bin/dot"
expect 0 "$copy/dot/bin/dot" export "$client"
check -f "$client/home/$agents/handoffs/SKILL.md"
check ! -e "$client/home/$agents/handoffs/.DS_Store"

stubs="$scratch/export stubs"
mkdir "$stubs"
brew_log="$scratch/export-brew.log"
logging_stubs "$stubs" "$brew_log" brew
sibling="$scratch/export nl target"
mkdir -p "$sibling/home"
printf 'sibling-brew\n' > "$sibling/Brewfile"
printf 'sibling-zshrc\n' > "$sibling/home/.zshrc"
git init -q "$sibling"$'\n'
expect 0 "$dot" export "$sibling"$'\n'
for dir in "$client" "$sibling"$'\n'; do
  new_home "install ${dir##*/}"
  : > "$brew_log"
  (cd "$scratch" && PATH="$stubs:$PATH" HOME="$home" expect 0 "$dir/install.sh")
  check "$(cat "$brew_log")" = "brew bundle --no-upgrade --file=$dir/Brewfile"
  assert_linked_to "$home/.zshrc" "$repo_dir/home/client/.zshrc"
  cmp "$repo_dir/skills/handoffs/SKILL.md" "$home/$claude/handoffs/SKILL.md"
  cmp "$repo_dir/home/common/.config/nvim/init.lua" "$home/.config/nvim/init.lua"
done

new_home 'export adopt home'
mkdir "$scratch/export adopt cwd"
printf 'local-zshrc\n' > "$home/.zshrc"
for dir in "$home" "$scratch/export adopt cwd"; do printf '%s\n' '--adopt' > "$dir/.stowrc"; done
(cd "$scratch/export adopt cwd" && PATH="$stubs:$PATH" HOME="$home" expect 1 "$client/install.sh")
check ! -L "$home/.zshrc"
check "$(cat "$home/.zshrc")" = local-zshrc
cmp "$repo_dir/home/client/.zshrc" "$client/home/.zshrc"

expect 0 "$client/install.sh" --help
contains "$output" --backup-conflicts --skip-packages
expect 2 "$client/install.sh" --bogus-flag
tools="$scratch/export-tools"
make_tool_bin "$tools" bash env perl cat find awk grep rm mv mktemp mkdir cp ln chmod readlink dirname basename date rmdir
install_client() {
  local rc="$1" dir="$2"
  shift 2
  HOME="$home" PATH="$tools" expect "$rc" "$dir/install.sh" --skip-packages "$@"
}

new_home export-nostow "$agents/handoffs"
printf '# keep\n' > "$home/$agents/handoffs/SKILL.md"
install_client 1 "$client" --backup-conflicts
contains "$output" 'GNU Stow is not installed'
check -f "$home/$agents/handoffs/SKILL.md"
check ! -d "$home/.dotfiles-backups"
make_tool_bin "$tools" stow

new_home export-skill-copies
sibling="$home"
new_home $'export-skill-copies\n' "$agents"/{handoffs,simplification,incremental-commits,third-party} "$claude/handoffs"
printf 'local-client-zshrc\n' > "$home/.zshrc"
for dir in "$agents/handoffs" "$claude/handoffs" "$agents/simplification" "$agents/third-party"; do
  printf '# %s\n' "$dir" > "$home/$dir/SKILL.md"
done
for skill in simplification third-party; do ln -s "../../$agents/$skill" "$home/$claude/$skill"; done
printf 'precious-note\n' > "$home/$agents/handoffs/note.txt"
printf 'user-only\n' > "$home/$agents/incremental-commits/local-note.txt"
: > "$brew_log"
HOME="$home" PATH="$stubs:$PATH" expect 1 "$client/install.sh"
contains "$output" --backup-conflicts
check ! -s "$brew_log"
check ! -d "$home/.dotfiles-backups"
check ! -L "$home/$agents/incremental-commits"
check ! -e "$home/$agents/incremental-commits/SKILL.md"
install_client 0 "$client" --dry-run --backup-conflicts
contains "$output" 'WOULD BACK UP: .zshrc (conflict_file)' 'WOULD BACK UP: .claude/skills/simplification (conflict_symlink)' \
  'LINK: .agents/skills/handoffs =>'
for dir in "$agents/handoffs" "$claude/handoffs" "$agents/incremental-commits"; do
  contains "$output" "WOULD BACK UP: $dir (conflict_skill_dir)"
done
check ! -d "$home/.dotfiles-backups"
check ! -L "$home/.zshrc"
install_client 0 "$client" --backup-conflicts
check -L "$home/.zshrc"
for root in "$agents" "$claude"; do
  for skill in "${allowed[@]}"; do
    check -L "$home/$root/$skill"
    cmp "$repo_dir/skills/$skill/SKILL.md" "$home/$root/$skill/SKILL.md"
  done
done
check -f "$home/$agents/third-party/SKILL.md"
check ! -L "$home/$agents/third-party"
check "$(readlink "$home/$claude/third-party")" = "../../$agents/third-party"
backup="$(find "$home/.dotfiles-backups" -mindepth 1 -maxdepth 1 -type d)"
check "$(cat "$backup/.zshrc")" = local-client-zshrc
check "$(cat "$backup/$agents/handoffs/note.txt")" = precious-note
check "$(cat "$backup/$agents/incremental-commits/local-note.txt")" = user-only
check -f "$backup/$claude/handoffs/SKILL.md"
check -f "$backup/$agents/handoffs/SKILL.md"
check -z "$(ls -A "$sibling")"
check "$(readlink "$backup/$claude/simplification")" = "../../$agents/simplification"
for dir in nvim ghostty zsh; do check -L "$home/.config/$dir"; done
install_client 0 "$client" --backup-conflicts
check "$(find "$home/.dotfiles-backups" -mindepth 1 -maxdepth 1 -type d)" = "$backup"

if command -v python3 >/dev/null 2>&1; then
  skill_prompt "$scratch/export-pty" "$tools" "$client/install.sh" --skip-packages
fi
partial_backup "$scratch/export-mvfail" "$tools" "$client/install.sh" --backup-conflicts --skip-packages

mutable="$scratch/export-mutable"
cp -RP "$client" "$mutable"
new_home export-lifecycle
install_client 0 "$mutable"
mkdir "$home/$agents/third-party" "$mutable/home/$agents/fresh-skill"
printf '# keep\n' > "$home/$agents/third-party/SKILL.md"
ln -s "../../$agents/ghost-third-party" "$home/$claude/ghost-third-party"
printf '# fresh\n' > "$mutable/home/$agents/fresh-skill/SKILL.md"
ln -s "../../$agents/fresh-skill" "$mutable/home/$claude/fresh-skill"
install_client 0 "$mutable"
for root in "$agents" "$claude"; do check -L "$home/$root/fresh-skill"; done
cmp "$mutable/home/$agents/fresh-skill/SKILL.md" "$home/$claude/fresh-skill/SKILL.md"
mv "$mutable/home/$agents/fresh-skill" "$mutable/home/$agents/renamed-skill"
rm "$mutable/home/$claude/fresh-skill"
ln -s "../../$agents/renamed-skill" "$mutable/home/$claude/renamed-skill"
relative_link "$mutable/home/$agents/legacy-direct" "$home/$claude/legacy-direct"
install_client 0 "$mutable" --dry-run
contains "$output" "PRUNE: $agents/fresh-skill" "PRUNE: $claude/fresh-skill" \
  "PRUNE: $claude/legacy-direct" "LINK: $agents/renamed-skill =>"
check -L "$home/$agents/fresh-skill"
install_client 0 "$mutable"
for root in "$agents" "$claude"; do
  check ! -L "$home/$root/fresh-skill"
  check -L "$home/$root/renamed-skill"
done
check ! -L "$home/$claude/legacy-direct"
check -L "$home/$claude/ghost-third-party"
check -f "$home/$agents/third-party/SKILL.md"

extra="$scratch/export-extra"
cp -RP "$client" "$extra"
mkdir -p "$extra/home/.local/share/my-app"
printf 'app\n' > "$extra/home/.local/share/my-app/config"
printf '*.tmp\n' > "$extra/home/.gitignore"
new_home export-ignore
printf 'local-gi\n' > "$home/.gitignore"
install_client 0 "$extra" --backup-conflicts
assert_linked_to "$home/.gitignore" "$extra/home/.gitignore"
check "$(cat "$home"/.dotfiles-backups/*/.gitignore)" = local-gi

for root in "$agents" .local; do
  new_home "export-blocked-${root##*/}" .agents external
  ln -s "$home/external" "$home/$root"
  install_client 1 "$extra" --backup-conflicts
  check -L "$home/$root"
  check -z "$(ls -A "$home/external")"
  check ! -d "$home/.dotfiles-backups"
done

new_home export-backups "$agents/handoffs" external
printf '# copy\n' > "$home/$agents/handoffs/SKILL.md"
ln -s "$home/external" "$home/.dotfiles-backups"
install_client 1 "$client" --backup-conflicts
check -f "$home/$agents/handoffs/SKILL.md"
check -z "$(ls -A "$home/external")"
new_home export-dir .zshrc "$agents/handoffs"
printf '# copy\n' > "$home/$agents/handoffs/SKILL.md"
install_client 1 "$client" --backup-conflicts
check -d "$home/.zshrc"
check -f "$home/$agents/handoffs/SKILL.md"
check ! -d "$home/.dotfiles-backups"
new_home export-fifo
mkfifo "$home/.ideavimrc"
install_client 1 "$client" --backup-conflicts
check -p "$home/.ideavimrc"
check ! -d "$home/.dotfiles-backups"

code='Library/Application Support/Code/User'
for locked in "$code/locked" .dotfiles-backups; do
  new_home "export-unreadable-${locked##*/}" "$locked"
  printf 'keep-idea\n' > "$home/.ideavimrc"
  (
    trap 'chmod 700 "$home/$locked"' EXIT
    chmod 000 "$home/$locked"
    if [[ "$locked" == .dotfiles-backups ]]; then install_client 1 "$client" --dry-run --backup-conflicts
    else install_client fail "$client" --backup-conflicts; fi
  )
  check "$(cat "$home/.ideavimrc")" = keep-idea
  if [[ "$locked" != .dotfiles-backups ]]; then check ! -d "$home/.dotfiles-backups"; fi
done
new_home export-unrelated .config/unmanaged locked
ln -s "$home/locked/secret" "$home/.config/unmanaged/locked-link"
ln -s self-loop "$home/.config/unmanaged/self-loop"
(
  trap 'chmod 700 "$home/locked"' EXIT
  chmod 000 "$home/locked"
  install_client 0 "$client" --dry-run
  install_client 0 "$client"
)
for file in locked-link self-loop; do check -L "$home/.config/unmanaged/$file"; done

new_home export-noncanonical
cp -RP "$client" "$home/.dotfiles"
printf 'local-idea\n' > "$home/.ideavimrc"
ln -s './.dotfiles/home/.zshrc' "$home/.zshrc"
install_client 1 "$home/.dotfiles"
check ! -d "$home/.dotfiles-backups"
install_client 0 "$home/.dotfiles" --backup-conflicts
check "$(readlink "$home/.zshrc")" = .dotfiles/home/.zshrc
new_home export-checkout .config
cp -RP "$client" "$home/.config/checkout"
install_client 0 "$home/.config/checkout"
install_client 0 "$home/.config/checkout" --backup-conflicts
check ! -d "$home/.dotfiles-backups"

trim="$scratch/export-trim"
cp -RP "$client" "$trim"
rm -rf "${trim:?}/home/$code" "$trim/home/.config/herdr"
prefs=Library/Preferences
mkdir -p "$trim/home/$prefs"
printf 'pref\n' > "$trim/home/$prefs/test.plist"
new_home export-trimmed
install_client 0 "$trim"
for dir in .config Library; do
  [[ -d "$home/$dir" && ! -L "$home/$dir" ]] || fail 'Folded %s\n' "$dir"
done
install_client 0 "$trim"
rm "$trim/home/$prefs/test.plist"
install_client 0 "$trim"
check ! -L "$home/$prefs/test.plist"

rm -rf "${trim:?}/home/$agents/handoffs" "$trim/home/$claude/handoffs"
new_home export-nested "$agents/handoffs"
printf 'keep-note\n' > "$home/$agents/handoffs/note.txt"
for path in "$agents/handoffs/SKILL.md" "$code"; do relative_link "$trim/home/$path" "$home/$path"; done
install_client 0 "$trim"
check -f "$home/$agents/handoffs/note.txt"
for path in "$agents/handoffs/SKILL.md" "$code"; do check ! -L "$home/$path"; done

byhost="$scratch/export-pref"
cp -RP "$client" "$byhost"
mkdir -p "$byhost/home/$prefs/ByHost"
printf 'bh\n' > "$byhost/home/$prefs/ByHost/app.plist"
for path in "$prefs" "$prefs/ByHost/app.plist"; do
  new_home "export-${path##*/}"
  if [[ "$path" != "$prefs" ]]; then mkdir -p "$home/$prefs/ByHost"; fi
  install_client 0 "$byhost"
  check -L "$home/$path"
  mv "$byhost/home/$prefs" "$byhost/prefs"
  install_client 0 "$byhost"
  check ! -L "$home/$path"
  mv "$byhost/prefs" "$byhost/home/$prefs"
done
printf 'Passed client export checks\n'
