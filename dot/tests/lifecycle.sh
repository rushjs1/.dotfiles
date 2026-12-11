#!/usr/bin/env bash
(
  source "$dot"
  tricky="dir with 'quotes' and"$'\n'"newline"
  eval "roundtrip=$(quote_shell_arg "$tricky")"
  check "$roundtrip" = "$tricky"

  new_home ev-empty .agents/skills
  check "$(dot_inspect profile "$repo_dir" "$home")" = none
  ln -s "$repo_dir/skills/handoffs" "$home/.agents/skills/handoffs"
  check "$(dot_inspect profile "$repo_dir" "$home")" = none
  dot_inspect legacy-config "$repo_dir" "$home" > "$scratch/legacy"
  check ! -s "$scratch/legacy"

  new_home ev-bookmark
  ln -s "$repo_dir/home/full/.zshrc" "$home/my-zsh-bookmark"
  relative_link "$repo_dir/home/omarchy/.config/omarchy/shell.json" "$scratch/ev-foreign/omarchy/shell.json"
  ln -s "$scratch/ev-foreign" "$home/.config"
  check "$(dot_inspect profile "$repo_dir" "$home")" = none

  new_home ev-mixed
  "$dot" stow personal --target "$home"
  rm "$home/.zshrc"
  relative_link "$repo_dir/home/client/.zshrc" "$home/.zshrc"
  check "$(dot_inspect profile "$repo_dir" "$home")" = mixed

  new_home preflight .config/herdr/config.toml .claude/skills/handoffs .agents
  ln -s "$repo_dir/.gitconfig" "$home/.gitconfig"
  ln -s "$repo_dir/.zshrc" "$home/.zshrc"
  ln -s "$scratch/ev-foreign" "$home/.config/nvim"
  ln -s "$scratch/ev-foreign" "$home/.agents/skills"
  echo block > "$home/.ideavimrc"
  relative_link "$repo_dir/home/client/.config/ghostty/config" "$home/.config/ghostty/config"

  dot_inspect legacy-config "$repo_dir" "$home" > "$scratch/legacy"
  contains "$(tr '\0' '|' < "$scratch/legacy")" '.gitconfig|' '.zshrc|'
  dot_inspect preflight "$repo_dir" "$home" personal 1 > "$scratch/blockers"
  blockers=""
  while IFS= read -r -d '' kind && IFS= read -r -d '' rel && IFS= read -r -d '' detail; do
    blockers+="$kind:$rel"$'\n'
  done < "$scratch/blockers"
  for record in legacy:.zshrc other_profile:.config/ghostty/config conflict_file:.ideavimrc \
    conflict_dir:.config/herdr/config.toml conflict_skill_dir:.claude/skills/handoffs \
    skill_parent_symlink:.agents/skills parent_symlink:.config/nvim; do
    check "$(grep -Fxc "$record" <<< "$blockers")" = 1
  done
)
printf 'Passed shared profile and preflight checks\n'

doc_stubs="$scratch/doc-stubs"
make_tool_bin --stub-missing "$doc_stubs" stow git zsh nvim
mkdir "$scratch/graphviz"
write_stub "$scratch/graphviz/dot" <<< 'echo graphviz'
(
  export PATH="$repo_dir/dot/bin:$doc_stubs:$PATH"
  new_home doc-ok .config/git
  gc="$home/.gitconfig"
  xdg="$home/.config/git/config"
  doctor=("$dot" doctor personal --target "$home")
  shared='[ok]   Shared Git fragment (~/.config/dotfiles/git.inc) actively included by Git'
  "$dot" stow personal --target "$home"
  cp "$repo_dir/examples/git/gitconfig.personal" "$gc"
  printf '[user]\n\tname = Doctor Fixture\n\temail = doctor@example.test\n' > "$home/.config/git/personal.inc"
  expect 0 "${doctor[@]}"
  contains "$output" '[ok]   Config links:' '[ok]   Agent skills:' "$shared" \
    'Doctor Fixture <doctor@example.test>' "'dot' on PATH resolves to this checkout"
  PATH="$scratch/graphviz:$PATH" expect 0 "${doctor[@]}"
  contains "$output" "Graphviz also provides 'dot'"

  rm "$gc"
  git init -q "$scratch/doc-caller"
  cd "$scratch/doc-caller" || exit 1
  git config user.name 'Caller Repo'
  git config user.email caller@repo.invalid
  for tmp in "$PWD" .; do
    TMPDIR="$tmp" expect 0 "${doctor[@]}"
    contains "$output" '[warn] Local ~/.gitconfig not found'
    [[ "$output" != *caller@repo.invalid* ]] || fail 'Caller identity leaked via TMPDIR=%s\n' "$tmp"
  done

  printf '[user]\n\tname = XDG Only\n\temail = xdg-only@example.test\n' > "$xdg"
  expect 0 "${doctor[@]}"
  contains "$output" 'XDG Only <xdg-only@example.test>'
  for file in "$xdg" "$gc"; do
    printf '[user\n\tbroken\n' > "$file"
    expect 1 "${doctor[@]}"
    contains "$output" '[fail] Malformed Git configuration'
    rm "$file"
  done

  conditional='[info] No default Git identity outside conditional roots'
  work_include=$'[includeIf "gitdir:~/work/"]\n\tpath = ~/.config/git/work.inc'
  printf '[user]\n\tname =\n\temail =\n%s\n' "$work_include" > "$gc"
  expect 0 "${doctor[@]}"
  contains "$output" '[warn] Default Git user.name or user.email is empty or incomplete'
  [[ "$output" != *"Default Git identity:"* && "$output" != *"$conditional"* ]] || exit 1
  printf '[include]\n\tpath = ~/.config/dotfiles/git.inc\n%s\n' "$work_include" > "$gc"
  TMPDIR="$PWD" expect 0 "${doctor[@]}"
  contains "$output" "$conditional"
  [[ "$output" != *caller@repo.invalid* ]] || fail 'Caller identity leaked into conditional-only doctor\n'

  rm "$gc"
  ln -s "$repo_dir/.gitconfig" "$gc"
  expect 1 "${doctor[@]}"
  contains "$output" '[fail] ~/.gitconfig is a legacy symlink into this repository' 'dot/bin/dot migrate --apply'
  rm "$gc"
  ln -s "$repo_dir" "$scratch/doc-repo-alias"
  ln -s "$scratch/doc-repo-alias/examples/git/gitconfig.work" "$gc"
  expect 1 "${doctor[@]}"
  contains "$output" '[fail] ~/.gitconfig is a symlink into this repository'
  [[ "$output" != *'dot migrate --apply'* ]] || fail 'Non-legacy links cannot be migrated\n'

  new_home $'doc-nl\n' .config/git
  "$dot" stow client --target "$home"
  cp "$repo_dir/examples/git/gitconfig.personal" "$home/.gitconfig"
  printf '[user]\n\tname = NL User\n\temail = nl@example.test\n' > "$home/.config/git/personal.inc"
  expect 0 "$dot" doctor client --target "$home"
  contains "$output" "$shared"
  expect 1 "$dot" doctor personal --target "$scratch/ev-mixed"
  contains "$output" '[fail] Mixed profile links detected'

  new_home doc-empty
  expect 1 "$dot" doctor client --target "$home"
  check -z "$(ls -A "$home")"
  contains "$output" '[fail] Missing'
  make_tool_bin "$scratch/doc-nostow" bash env git zsh nvim perl find awk grep rm mv mktemp mkdir cat uname readlink dirname basename
  PATH="$scratch/doc-nostow" expect 1 "$dot" doctor client --target "$home"
  contains "$output" '[fail] Required tool missing: stow'
)
printf 'Passed dot doctor checks\n'

init_stubs="$scratch/init-stubs"
init_log="$scratch/init.log"
init_path="$init_stubs:$PATH"
mkdir "$init_stubs" "$scratch/external-nvim"
write_stub "$init_stubs/uname" <<< 'echo Darwin'
logging_stubs "$init_stubs" "$init_log" brew composer
write_stub "$init_stubs/valet" <<EOF
printf 'valet %s (pwd=%s)\n' "\$*" "\$PWD" >> "$init_log"
EOF
cat > "$scratch/nvm.sh" <<EOF
nvm() { printf 'nvm %s\n' "\$*" >> "$init_log"; }
EOF

new_home init-conf .config .nvm
cp "$scratch/nvm.sh" "$home/.nvm/"
echo keep-ext > "$scratch/external-nvim/keep.lua"
echo my-zshrc > "$home/.zshrc"
ln -s "$scratch/external-nvim" "$home/.config/nvim"
HOME="$home" PATH="$init_path" expect 1 "$dot" init personal
check ! -s "$init_log"
check "$(cat "$home/.zshrc")" = my-zshrc
check -L "$home/.config/nvim"
HOME="$home" PATH="$init_path" expect 0 "$dot" init personal --backup-conflicts --dry-run
contains "$output" 'WOULD BACK UP: .zshrc' 'WOULD BACK UP: .config/nvim (parent_symlink)' 'LINK: .zshrc =>'
check ! -s "$init_log"
check "$(cat "$home/.zshrc")" = my-zshrc
check -L "$home/.config/nvim"
HOME="$home" PATH="$init_path" expect 0 "$dot" init personal --backup-conflicts --skip-git
assert_linked_to "$home/.zshrc" "$repo_dir/home/full/.zshrc"
assert_linked_to "$home/.config/nvim/init.lua" "$repo_dir/home/common/.config/nvim/init.lua"
check "$(cat "$scratch/external-nvim/keep.lua")" = keep-ext
check "$(cat "$home"/.dotfiles-backups/*/.zshrc)" = my-zshrc
check "$(readlink "$home"/.dotfiles-backups/*/.config/nvim)" = "$scratch/external-nvim"
HOME="$home" PATH="$init_path" expect 0 "$dot" init personal --skip-git
check "$(find "$home/.dotfiles-backups" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 1
: > "$init_log"
HOME="$home" PATH="$init_path" expect 1 "$dot" init client --backup-conflicts
check ! -s "$init_log"

new_home init-legacy
ln -s "$repo_dir/.gitconfig" "$home/.gitconfig"
HOME="$home" PATH="$init_path" expect 1 "$dot" init client --backup-conflicts
check ! -s "$init_log"
check -L "$home/.gitconfig"

for action in init restow; do
  new_home "$action-skill-copy" .agents/skills/handoffs .agents/skills/third-party .claude/skills
  echo '# copy' > "$home/.agents/skills/handoffs/SKILL.md"
  echo keep-extra > "$home/.agents/skills/handoffs/note.txt"
  echo '# third party' > "$home/.agents/skills/third-party/SKILL.md"
  if [[ "$action" == init ]]; then
    cmd=(env HOME="$home" PATH="$init_path" "$dot" init client --skip-packages --skip-git)
    for name in handoffs third-party; do
      ln -s "../../.agents/skills/$name" "$home/.claude/skills/$name"
    done
  else
    cmd=("$dot" restow client --target "$home")
    mkdir "$home/.claude/skills/handoffs"
    echo '# copy2' > "$home/.claude/skills/handoffs/SKILL.md"
    echo local-zsh > "$home/.zshrc"
    for invalid in stow unstow; do
      expect 2 "$dot" "$invalid" client --backup-conflicts --target "$home"
    done
  fi

  expect 1 "${cmd[@]}"
  contains "$output" "dot/bin/dot $action client --backup-conflicts"
  [[ -d "$home/.agents/skills/handoffs" && ! -L "$home/.agents/skills/handoffs" && ! -d "$home/.dotfiles-backups" ]] || exit 1
  expect 0 "${cmd[@]}" --backup-conflicts --dry-run
  contains "$output" 'WOULD BACK UP: .agents/skills/handoffs (conflict_skill_dir)' 'LINK: .agents/skills/handoffs =>'
  if [[ "$action" == restow ]]; then
    contains "$output" 'WOULD BACK UP: .zshrc (conflict_file)' 'WOULD BACK UP: .claude/skills/handoffs (conflict_skill_dir)'
  fi
  check ! -d "$home/.dotfiles-backups"
  check ! -L "$home/.agents/skills/handoffs"

  expect 0 "${cmd[@]}" --backup-conflicts
  assert_linked_to "$home/.zshrc" "$repo_dir/home/client/.zshrc"
  for root in .agents .claude; do
    check -L "$home/$root/skills/handoffs"
    cmp -s "$repo_dir/skills/handoffs/SKILL.md" "$home/$root/skills/handoffs/SKILL.md"
  done
  check -f "$home/.agents/skills/third-party/SKILL.md"
  check ! -L "$home/.agents/skills/third-party"
  check "$(cat "$home"/.dotfiles-backups/*/.agents/skills/handoffs/note.txt)" = keep-extra
  if [[ "$action" == init ]]; then
    check "$(readlink "$home/.claude/skills/third-party")" = '../../.agents/skills/third-party'
    check "$(readlink "$home"/.dotfiles-backups/*/.claude/skills/handoffs)" = '../../.agents/skills/handoffs'
  else
    check "$(cat "$home"/.dotfiles-backups/*/.zshrc)" = local-zsh
    check -f "$home"/.dotfiles-backups/*/.claude/skills/handoffs/SKILL.md
  fi
  expect 0 "${cmd[@]}" --backup-conflicts
  check "$(find "$home/.dotfiles-backups" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 1
done

home="$scratch/restow-skill-copy"
ln -s "$repo_dir/skills/api" "$home/.agents/skills/api"
PATH="$repo_dir/dot/bin:$doc_stubs:$PATH" expect 0 "$dot" doctor client --target "$home"
contains "$output" 'stale/dangling agent skill link(s)'
expect 0 "$dot" restow client --dry-run --target "$home"
contains "$output" 'PRUNE: .agents/skills/api'
check -L "$home/.agents/skills/api"
expect 0 "$dot" restow client --target "$home"
check ! -L "$home/.agents/skills/api"

new_home restow-ambiguous .agents/skills
ln -s "$repo_dir/skills/api" "$home/.agents/skills/api"
expect 0 "$dot" restow client --dry-run --target "$home"
[[ "$output" != *'PRUNE: .agents/skills/api'* ]] || exit 1
expect 0 "$dot" restow client --target "$home"
check -L "$home/.agents/skills/api"

for action in init restow; do
  if [[ "$action" == init ]]; then
    blocked=.config/herdr/config.toml
    cmd=("$dot" init client --backup-conflicts --skip-packages --skip-git)
  else
    blocked=.zshrc
    cmd=("$dot" restow client --backup-conflicts)
  fi
  new_home "$action-config-dir" "$blocked" .agents/skills/handoffs
  echo keep > "$home/$blocked/note.txt"
  echo '# copy' > "$home/.agents/skills/handoffs/SKILL.md"
  HOME="$home" PATH="$init_path" expect 1 "${cmd[@]}"
  check -f "$home/$blocked/note.txt"
  check -f "$home/.agents/skills/handoffs/SKILL.md"
  check ! -d "$home/.dotfiles-backups"

  for root in .agents/skills .config; do
    new_home "$action-symlink-${root##*/}" .agents
    ln -s "$scratch/external-nvim" "$home/$root"
    HOME="$home" PATH="$init_path" expect 1 "${cmd[@]}"
    check -L "$home/$root"
    check ! -d "$home/.dotfiles-backups"
  done
done
new_home init-symlink-backups
echo block > "$home/.zshrc"
ln -s "$scratch/external-nvim" "$home/.dotfiles-backups"
HOME="$home" PATH="$init_path" expect 1 "$dot" init client --backup-conflicts
check "$(cat "$home/.zshrc")" = block

new_home restow-mvfail
partial_backup "$home" "$PATH" "$dot" restow client --backup-conflicts --target "$home"

sample="$scratch/skill-repo"
sample_dot="$sample/dot/bin/dot"
copy_dot_runtime "$repo_dir" "$sample"
mkdir -p "$sample/home"/{common,full,client} "$sample/skills/api"
echo idea > "$sample/home/common/.ideavimrc"
echo '*.log' > "$sample/home/common/.gitignore"
echo zsh > "$sample/home/full/.zshrc"
echo '# api' > "$sample/skills/api/SKILL.md"
new_home restow-unreadable-skill
"$sample_dot" stow personal --target "$home"
(
  trap 'chmod 700 "$sample/skills/api"' EXIT
  chmod 000 "$sample/skills/api"
  expect fail "$sample_dot" restow personal --target "$home"
  check -L "$home/.agents/skills/api"
)
new_home restow-gitignore
echo local-gi > "$home/.gitignore"
expect 0 "$sample_dot" restow personal --backup-conflicts --target "$home"
assert_linked_to "$home/.gitignore" "$sample/home/common/.gitignore"
check "$(cat "$home"/.dotfiles-backups/*/.gitignore)" = local-gi

for name in handoffs incremental-commits simplification; do
  mkdir "$sample/skills/$name"
  echo "# $name" > "$sample/skills/$name/SKILL.md"
done
new_home last-client-link
echo z > "$sample/home/client/.retired"
"$sample_dot" stow client --target "$home"
ln -s "$sample/skills/api" "$home/.agents/skills/api"
rm "$sample/home/client/.retired"
expect 0 "$sample_dot" restow client --target "$home"
check ! -L "$home/.agents/skills/api"
echo z > "$sample/home/client/.zshrc"
expect 0 "$sample_dot" restow client --target "$home"
ln -s "$sample/skills/api" "$home/.agents/skills/api"
expect 0 "$sample_dot" unstow client --target "$home"
check ! -L "$home/.agents/skills/api"

new_home init-unreadable-skill .agents/skills/handoffs
echo '# local' > "$home/.agents/skills/handoffs/SKILL.md"
ln -s "$sample/skills/api" "$home/.agents/skills/api"
(
  trap 'chmod 700 "$sample/skills/api"' EXIT
  chmod 000 "$sample/skills/api"
  cmd=("$sample_dot" init client --backup-conflicts --skip-packages --skip-git)
  HOME="$home" PATH="$init_path" expect fail "${cmd[@]}" --dry-run
  HOME="$home" PATH="$init_path" expect fail "${cmd[@]}"
  check -f "$home/.agents/skills/handoffs/SKILL.md"
  check ! -d "$home/.dotfiles-backups"
)

# With read permission alone, opendir succeeds but lstat still fails.
for mode in 000 0400; do
  new_home "hidden-full-link-$mode"
  "$dot" stow client --target "$home"
  rm "$home/.config/ghostty/config"
  relative_link "$repo_dir/home/full/.config/ghostty/config" "$home/.config/ghostty/config"
  ln -s "$repo_dir/skills/api" "$home/.agents/skills/api"
  (
    trap 'chmod 700 "$home/.config/ghostty"' EXIT
    chmod "$mode" "$home/.config/ghostty"
    expect fail "$dot" restow client --target "$home"
    check -L "$home/.agents/skills/api"
  )
done

for blocker in unreadable legacy full; do
  new_home "restow-$blocker"
  (
    echo keep-idea > "$home/.ideavimrc"
    case "$blocker" in
      unreadable)
        locked="$home/Library/Application Support/Code/User/locked"
        mkdir -p "$locked"
        trap 'chmod 700 "$locked"' EXIT
        chmod 000 "$locked" ;;
      legacy) ln -s "$repo_dir/.gitconfig" "$home/.gitconfig" ;;
      full) relative_link "$repo_dir/home/full/.wezterm.lua" "$home/.wezterm.lua" ;;
    esac
    expect fail "$dot" restow client --backup-conflicts --target "$home"
    check "$(cat "$home/.ideavimrc")" = keep-idea
    check ! -d "$home/.dotfiles-backups"
  )
done

new_home restow-fifo
mkfifo "$home/.ideavimrc"
expect 1 "$dot" restow client --backup-conflicts --target "$home"
check -p "$home/.ideavimrc"
check ! -d "$home/.dotfiles-backups"

new_home config-checkout .config/checkout
cp -RP "$repo_dir"/{dot,home,skills} "$home/.config/checkout/"
expect 0 "$home/.config/checkout/dot/bin/dot" stow client --target "$home"
expect 0 "$home/.config/checkout/dot/bin/dot" restow client --backup-conflicts --target "$home"
check ! -d "$home/.dotfiles-backups"

new_home dot-slash .dotfiles
cp -RP "$repo_dir"/{dot,home,skills} "$home/.dotfiles/"
ln -s './.dotfiles/home/full/.zshrc' "$home/.zshrc"
expect 1 "$home/.dotfiles/dot/bin/dot" restow client --backup-conflicts --target "$home"
check "$(readlink "$home/.zshrc")" = './.dotfiles/home/full/.zshrc'
check ! -d "$home/.dotfiles-backups"

new_home partial-brew .nvm
cp "$scratch/nvm.sh" "$home/.nvm/"
mkdir "$scratch/no-bundle"
write_stub "$scratch/no-bundle/brew" <<< 'exit 1'
: > "$init_log"
HOME="$home" PATH="$scratch/no-bundle:$init_path" expect 1 "$dot" init personal --skip-git
contains "$output" "Some Homebrew packages did not install"
assert_linked_to "$home/.zshrc" "$repo_dir/home/full/.zshrc"
check ! -s "$init_log"

new_home init-no-stow
echo keep-zshrc > "$home/.zshrc"
no_stow="$scratch/init-nostow-bin"
make_tool_bin "$no_stow" bash env perl find awk grep rm mv mktemp mkdir cp chmod readlink dirname basename date
cp "$init_stubs"/{uname,brew} "$no_stow/"
HOME="$home" PATH="$no_stow" expect 1 "$dot" init client --backup-conflicts
contains "$output" 'GNU Stow did not install'
check ! -L "$home/.zshrc"
check "$(cat "$home/.zshrc")" = keep-zshrc
check ! -d "$home/.dotfiles-backups"

new_home init-valet .nvm
cp "$scratch/nvm.sh" "$home/.nvm/"
: > "$init_log"
HOME="$home" INSTALL_VALET=1 SITES_DIR="$scratch/custom sites" PATH="$init_path" expect 0 "$repo_dir/install.sh"
contains "$(cat "$init_log")" 'composer global require laravel/valet' "valet park (pwd=$scratch/custom sites)"

new_home init-alt
: > "$init_log"
PATH="$init_path" expect 0 "$dot" init client --target "$home" --skip-git
contains "$output" 'skipping host package and runtime steps'
check ! -s "$init_log"
assert_linked_to "$home/.zshrc" "$repo_dir/home/client/.zshrc"

if command -v python3 >/dev/null 2>&1; then
  prompt='[personal/work/both/skip]=personal'
  init_prompt() {
    local tools="$1"; shift
    python3 "$pty_driver" --env "HOME=$home" --env "PATH=$tools" "$@" -- "$dot" init client --skip-packages >/dev/null
  }
  new_home init-pty
  echo old-local > "$home/.zshrc"
  init_prompt "$init_path" --reply '[y/N]=y' --reply '[personal/work/both/skip]=both' \
    --reply 'Personal Git user.name:=Fixture Personal' --reply 'Personal Git user.email:=personal@fixture.test' \
    --reply 'Work Git user.name:=Fixture Work' --reply 'Work Git user.email:=work@fixture.test'
  check -f "$home/.gitconfig"
  check ! -L "$home/.gitconfig"
  grep -qF 'personal@fixture.test' "$home/.config/git/personal.inc"
  grep -qF 'work@fixture.test' "$home/.config/git/work.inc"
  skill_prompt "$scratch/init-pty-skill" "$init_path" "$dot" init client --skip-packages --skip-git

  new_home init-pty-eof
  init_prompt "$init_path" --reply "$prompt" --reply 'Personal Git user.name:=Partial Name' --eof-after 'Personal Git user.email:'
  check ! -e "$home/.gitconfig"
  check ! -e "$home/.config/git/personal.inc"
  new_home init-pty-dirfrag .config/git/personal.inc
  init_prompt "$init_path" --reply "$prompt"
  check ! -e "$home/.gitconfig"

  no_git="$scratch/init-pty-nogit-bin"
  make_tool_bin "$no_git" bash env stow perl find awk grep rm mv mktemp mkdir cp ln chmod readlink dirname basename date
  cp "$init_stubs/uname" "$no_git/"
  new_home init-pty-nogit
  init_prompt "$no_git" --reply "$prompt" --reply 'Personal Git user.name:=-Carey #2' --reply 'Personal Git user.email:=carey@fixture.test'
  check "$(git config --file "$home/.config/git/personal.inc" --get user.name)" = '-Carey #2'
  new_home init-pty-nogit-bad .config/git
  printf '[invalid\n' > "$home/.config/git/personal.inc"
  init_prompt "$no_git" --reply "$prompt"
  check ! -e "$home/.gitconfig"
fi

if command -v zsh >/dev/null 2>&1; then
  for file in "$repo_dir/home/full/.zshrc" "$repo_dir/home/omarchy/.config/zsh/config.linux"; do
    zsh -n "$file"
    grep -qF '.dotfiles/dot/bin' "$file"
  done
  if grep -qF '.dotfiles/dot/bin' "$repo_dir/home/client/.zshrc"; then fail 'Unexpected dot PATH entry in client .zshrc\n'; fi
  if [[ -r /etc/os-release ]] && (ID=""; source /etc/os-release && [[ "${ID:-}" == omarchy ]]); then
    new_home zsh-path
    ln -s "$repo_dir" "$home/.dotfiles"
    "$dot" stow omarchy --target "$home"
    resolved="$(HOME="$home" PATH="$scratch/graphviz:$PATH" zsh -i -c 'command -v dot' 2>/dev/null | tail -n 1)"
    check "$resolved" = "$home/.dotfiles/dot/bin/dot"
  fi
fi
printf 'Passed dot init checks\n'
