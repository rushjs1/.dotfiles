#!/usr/bin/env bash
package_links() {
  local package="$1" rel; shift
  for rel in "$@"; do assert_linked_to "$home/$rel" "$repo_dir/home/$package/$rel"; done
}

absent() {
  local rel
  for rel in "$@"; do
    [[ ! -e "$home/$rel" && ! -L "$home/$rel" ]] || fail 'Unexpected path: %s\n' "$home/$rel"
  done
}

skill_roots=(.agents/skills .claude/skills .gemini/config/skills .pi/agent/skills)
code_settings='Library/Application Support/Code/User/settings.json'
omarchy_paths=(.config/ghostty/config.linux .config/hypr/{bindings,input}.lua
  .config/omarchy/shell.json .config/zsh/config.linux .local/share/fonts/dotfiles-meslo.ttf)
for profile in personal omarchy client; do
  new_home "$profile home"
  expect 0 "$dot" stow "$profile" --dry-run --target "$home"
  contains "$output" 'LINK: .zshrc'
  check -z "$(ls -A "$home")"
  "$dot" stow "$profile" --target "$home"
  "$dot" stow "$profile" --target "$home"

  check -d "$home/.config"
  check ! -L "$home/.config"
  package_links common .ideavimrc .config/{dotfiles/git.inc,herdr/config.toml,zsh/theme.zsh,nvim/init.lua}
  if [[ "$profile" == client ]]; then
    overlay=client
    package_links client "$code_settings"
    absent .wezterm.lua .config/nvim/{lua/john/extras,after/queries/blade/highlights.scm}
    skills=("$repo_dir"/skills/{handoffs,incremental-commits,simplification}/SKILL.md)
  else
    overlay=full
    package_links full .wezterm.lua .config/nvim/{lua/john/extras/diffstream.lua,after/queries/blade/highlights.scm}
    absent "$code_settings"
    skills=("$repo_dir"/skills/*/SKILL.md)
    cmp "$repo_dir/skills/health-check/scripts/collect.py" "$home/.gemini/config/skills/health-check/scripts/collect.py"
  fi
  package_links "$overlay" .zshrc .config/{ghostty/config,nvim/lazy-lock.json,nvim/lua/john/lazy.lua}
  for root in "${skill_roots[@]}"; do
    check -d "$home/$root"
    check ! -L "$home/$root"
    for file in "${skills[@]}"; do
      dir="${file%/*}"
      skill="${dir##*/}"
      check -L "$home/$root/$skill"
      cmp "$file" "$home/$root/$skill/SKILL.md"
    done
    if [[ "$profile" == client ]]; then absent "$root"/{github-personal,github-work,health-check}; fi
  done
  if [[ "$profile" == omarchy ]]; then
    package_links omarchy "${omarchy_paths[@]}"
  else
    absent "${omarchy_paths[@]}"
  fi

  (
    source "$dot"
    check "$(dot_inspect profile "$repo_dir" "$home")" = "${profile/personal/full}"
    dot_inspect legacy-config "$repo_dir" "$home" > "$scratch/legacy"
    check ! -s "$scratch/legacy"
  )
  echo 'keep me' > "$home/.config/unmanaged"
  "$dot" unstow "$profile" --target "$home"
  check -z "$(find "$home" -type l)"
  check "$(cat "$home/.config/unmanaged")" = 'keep me'
  printf 'Passed %s profile\n' "$profile"
done

new_home conflicts .config/omarchy
echo 'existing config' > "$home/.config/omarchy/shell.json"
expect 1 "$dot" stow omarchy --target "$home"
check "$(cat "$home/.config/omarchy/shell.json")" = 'existing config'
check -z "$(find "$home" -type l)"
echo 'existing shell' > "$scratch/old.zshrc"
ln -s "$scratch/old.zshrc" "$home/.zshrc"
expect 1 "$dot" stow personal --target "$home"
check "$(readlink "$home/.zshrc")" = "$scratch/old.zshrc"
absent .ideavimrc
printf 'Passed conflict checks\n'

new_home rc-target
mkdir "$scratch/rc-home" "$scratch/rc-cwd"
for dir in "$scratch"/rc-{home,cwd}; do echo --adopt > "$dir/.stowrc"; done
echo LOCAL_ONLY_ZSHRC > "$home/.zshrc"
checksum="$(cksum < "$repo_dir/home/full/.zshrc")"
(cd "$scratch/rc-cwd" && HOME="$scratch/rc-home" expect 1 "$dot" stow personal --target "$home")
check "$(cksum < "$repo_dir/home/full/.zshrc")" = "$checksum"
check "$(cat "$home/.zshrc")" = LOCAL_ONLY_ZSHRC
printf 'Passed .stowrc isolation checks\n'

new_repo() {
  repo="$scratch/$1"
  test_dot="$repo/dot/bin/dot"
  copy_dot_runtime "$repo_dir" "$repo"
  mkdir -p "$repo"/home/{common,full}
  local path; shift
  for path in "$@"; do
    mkdir -p "$repo/${path%/*}"
    echo "$path" > "$repo/$path"
  done
}

new_home finder
new_repo finder-repo home/common/{.DS_Store,.config/app/settings,.config/app/.DS_Store}
"$test_dot" stow personal --target "$home"
assert_linked_to "$home/.config/app/settings" "$repo/home/common/.config/app/settings"
absent .DS_Store .config/app/.DS_Store
printf 'Passed .DS_Store ignore checks\n'

if command -v zsh >/dev/null; then
  for file in common/.config/zsh/theme.zsh {full,client}/.zshrc omarchy/.config/zsh/config.linux; do
    zsh -n "$repo_dir/home/$file"
  done
  new_home zsh-home repo
  node_bin="$home/.fnm/node-versions/v22.14.0/installation/bin"
  mkdir -p "$node_bin"
  write_stub "$node_bin/node" <<< 'exit 0'
  git -C "$home/repo" init -q
  echo a > "$home/repo/file"
  git -C "$home/repo" add file
  git -C "$home/repo" -c user.name=Test -c user.email=test@example.test commit -q -m init
  HOME="$home" FNM_DIR="$home/.fnm" PATH="$node_bin:$PATH" ZSH_THEME_PLAIN=1 expect 0 zsh -f -i -c '
    source "$1"
    cd "$2"
    _zsh_theme_refresh
    print -r -- "clean_dirty=${psvar[$_zsh_theme_git_dirty_slot]} node=${psvar[$_zsh_theme_node_slot]}"
    print dirty >> file
    _zsh_theme_refresh
    print -r -- "dirty_flag=${psvar[$_zsh_theme_git_dirty_slot]}"
  ' _ "$repo_dir/home/common/.config/zsh/theme.zsh" "$home/repo"
  contains "$output" 'clean_dirty= node=node v22.14.0' 'dirty_flag=1'
  printf 'Passed Zsh theme checks\n'
fi

bin="$scratch/installer-bin"
log="$scratch/installer.log"
mkdir "$bin"
if [[ -r /etc/os-release ]] && (ID=""; source /etc/os-release && [[ "$ID" == omarchy ]]); then
  new_home inst-omarchy
  write_stub "$bin/omarchy" <<EOF
echo "omarchy \$*" >> "$log"
test ! -e "$home/.zshrc"
EOF
  logging_stubs "$bin" "$log" fc-cache
  HOME="$home" PATH="$bin:$PATH" expect 0 "$repo_dir/install.sh"
  contains "$(cat "$log")" 'omarchy pkg add stow omarchy-zsh zsh-autosuggestions' "fc-cache $home/.local/share/fonts"
  package_links omarchy .config/hypr/bindings.lua
  package_links common .config/nvim/init.lua
  HOME="$home" PATH="$bin:$PATH" expect fail "$repo_dir/install.sh" client
fi
write_stub "$bin/uname" <<< 'echo Darwin'
logging_stubs "$bin" "$log" brew
new_home inst-personal .nvm
echo "nvm() { echo \"nvm \$*\" >> \"$log\"; }" > "$home/.nvm/nvm.sh"
HOME="$home" PATH="$bin:$PATH" expect 0 "$repo_dir/install.sh"
contains "$(cat "$log")" "brew bundle --no-upgrade --file=$repo_dir/packages/Brewfile.personal" 'nvm install --lts'
package_links full .zshrc
package_links common .config/nvim/init.lua

new_home inst-client
: > "$log"
HOME="$home" PATH="$bin:$PATH" expect 0 "$repo_dir/install.sh" client
contains "$(cat "$log")" "brew bundle --no-upgrade --file=$repo_dir/packages/Brewfile.client"
package_links client .zshrc
absent .nvm .wezterm.lua .agents/skills/github-personal
check -L "$home/.agents/skills/handoffs"
printf 'Passed installer checks\n'

new_home own-target
new_repo own-repo home/common/.ideavimrc home/full/.zshrc home/omarchy/.config/ghostty/config.linux \
  home/common/.config/{nvim/olddir/old.lua,herdr/config.toml,example/settings} home/full/.config/ghostty/{move.conf,config}
common="$repo/home/common"
full="$repo/home/full"
"$test_dot" stow omarchy --target "$home"
ln -s "$full/retired-note" "$home/.config/nvim/my-notes"
ln -s /nonexistent/foreign-target "$home/.config/nvim/foreign-link"
mkdir -p "$common/.config"/{nvim/newdir,ghostty}
mv "$common/.config/nvim/olddir/old.lua" "$common/.config/nvim/newdir/new.lua"
rmdir "$common/.config/nvim/olddir"
mv "$full/.config/ghostty/move.conf" "$common/.config/ghostty/"
rm "$common/.config/herdr/config.toml" "$repo/home/omarchy/.config/ghostty/config.linux"
mkdir "$common/.config/herdr/config.toml"
echo nested > "$common/.config/herdr/config.toml/sub.toml"

expect 0 "$test_dot" restow personal --dry-run --target "$home"
contains "$output" 'PRUNE: .config/nvim/olddir/old.lua' 'PRUNE: .config/herdr/config.toml'
check -L "$home/.config/nvim/olddir/old.lua"
check -L "$home/.config/herdr/config.toml"
"$test_dot" restow personal --target "$home"
absent .config/nvim/olddir/old.lua
for file in .config/{nvim/newdir/new.lua,ghostty/move.conf,herdr/config.toml/sub.toml}; do
  assert_linked_to "$home/$file" "$common/$file"
done
unowned=(.config/{ghostty/config.linux,nvim/my-notes,nvim/foreign-link})
for file in "${unowned[@]}"; do check -L "$home/$file"; done

rm "$common/.ideavimrc" "$home/.zshrc"
ln -s "$full/.zshrc" "$home/.zshrc"
expect 1 "$test_dot" restow personal --target "$home"
check -L "$home/.ideavimrc"
rm "$home/.zshrc"
"$test_dot" restow personal --target "$home"
absent .ideavimrc

# Collapsing hop/.. lexically would mistake this foreign link for an owned link.
mkdir "$scratch/shared-hop"
ln -s "$scratch/shared-hop" "$home/hop"
ln -s "hop/../../own-repo/home/common/.ideavimrc" "$home/.ideavimrc"
"$test_dot" unstow personal --target "$home"
absent .config/{example/settings,nvim/newdir/new.lua,ghostty/config}
for file in "${unowned[@]}" .ideavimrc; do check -L "$home/$file"; done

mkdir "$scratch/nl-target"
for name in $'nl-target\n' $'line1\nline2'; do
  new_home "$name"
  "$test_dot" stow personal --target "$home"
  check -L "$home/.zshrc"
  check -z "$(find "$scratch/nl-target" -type l)"
  "$test_dot" unstow personal --target "$home"
  absent .zshrc
done
new_home ancestor .config
mkdir "$scratch/ext-nvim"
ln -s "$scratch/ext-nvim" "$home/.config/nvim"
expect 1 "$test_dot" stow personal --target "$home"
check -z "$(ls -A "$scratch/ext-nvim")"

new_home rename
new_repo rename-repo home/common/.config/example/{settings,nested/settings}
common="$repo/home/common"
"$test_dot" stow personal --target "$home"
mv "$common/.config"/{example,renamed}
"$test_dot" restow personal --target "$home"
absent .config/example/{settings,nested/settings}
check -L "$home/.config/renamed/settings"
check -L "$home/.config/renamed/nested/settings"
"$test_dot" unstow personal --target "$home"
check -z "$(find "$home" -type l)"

for file in .config/new-app appname; do
  new_home "replace-${file##*/}"
  new_repo "repo-${file##*/}" "home/common/$file"
  common="$repo/home/common"
  mkdir "$repo/skills"
  "$test_dot" stow personal --target "$home"
  assert_linked_to "$home/$file" "$common/$file"
  rm "$common/$file"
  mkdir "$common/$file"
  echo v2 > "$common/$file/config"
  expect 0 "$test_dot" restow personal --dry-run --target "$home"
  contains "$output" "PRUNE: $file"
  "$test_dot" restow personal --target "$home"
  check -d "$home/$file"
  check ! -L "$home/$file"
  assert_linked_to "$home/$file/config" "$common/$file/config"
  "$test_dot" unstow personal --target "$home"
  check -z "$(find "$home" -type l)"
done
printf 'Passed exact ownership and rename checks\n'

git_at_home() {
  env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home/.config" GIT_CONFIG_NOSYSTEM=1 git "$@"
}

old="$scratch/mig-old-checkout"
client="$old/work-env/home"
shared="$scratch/mig-shared-hypr"
core=.config/nvim/lua/john/core
skill=.agents/skills/handoffs
new_home mig-target "$core" "$skill"
new_repo mig-new-worktree home/common/.config/nvim/init.lua "home/common/$core/init.lua" home/full/.zshrc
mkdir -p "$old/skills/github-personal" "$client/$core" "$client/$skill" "$shared"
echo '# skill' > "$old/skills/github-personal/SKILL.md"
echo '# handoffs' > "$client/$skill/SKILL.md"
echo old-core > "$client/$core/init.lua"
printf '[user]\n\tname = Legacy Work\n\temail = legacy-work@example.test\n' > "$home/.gitconfig.work.local"
for file in .gitconfig .zshrc; do ln -s "$old/$file" "$home/$file"; done
ln -s "$old/skills/github-personal" "$home/.agents/skills/github-personal"
for file in "$core/init.lua" "$skill/SKILL.md"; do ln -s "$client/$file" "$home/$file"; done
ln -s "$old/hypr/bindings.lua" "$shared/bindings.lua"
ln -s "$shared" "$home/.config/hypr"

expect 0 "$test_dot" migrate --from "$old" --target "$home"
contains "$output" 'WOULD MATERIALIZE LOCAL FILE' "WOULD BACK UP AND DETACH: $core/init.lua" \
  'WOULD BACK UP AND DETACH: .agents/skills/github-personal' 'parent symlink or non-directory: .config/hypr'
check -L "$home/.gitconfig"
check -L "$home/.zshrc"
expect 0 "$test_dot" migrate --apply --from "$old" --target "$home"
check -f "$home/.gitconfig"
check ! -L "$home/.gitconfig"
check "$(git_at_home config --global --includes --get user.email)" = legacy-work@example.test
absent .zshrc .agents/skills/github-personal "$skill" "$core/init.lua"
check -L "$shared/bindings.lua"
backups=("$home"/.dotfiles-backups/*)
check "${#backups[@]}" = 1
backup="${backups[0]}"
for file in .gitconfig .zshrc; do check "$(readlink "$backup/$file")" = "$old/$file"; done
check "$(readlink "$backup/.agents/skills/github-personal")" = "$old/skills/github-personal"
for file in "$core/init.lua" "$skill/SKILL.md"; do check "$(readlink "$backup/$file")" = "$client/$file"; done
"$test_dot" stow personal --target "$home"
assert_linked_to "$home/.zshrc" "$repo/home/full/.zshrc"
assert_linked_to "$home/$core/init.lua" "$repo/home/common/$core/init.lua"

new_home mig-client .agents/skills
ln -s "$repo_dir/skills/github-personal" "$home/.agents/skills/github-personal"
expect 0 "$dot" migrate --apply --target "$home"
"$dot" stow client --target "$home"
check -L "$home/.agents/skills/handoffs"
absent .agents/skills/github-personal

new_home mig-bad-backup
mkdir "$scratch/external-backup"
ln -s "$repo_dir/.zshrc" "$home/.zshrc"
ln -s "$scratch/external-backup" "$home/.dotfiles-backups"
expect 1 "$dot" migrate --apply --target "$home"
check -L "$home/.zshrc"
check -z "$(ls -A "$scratch/external-backup")"
printf 'Passed migration helper checks\n'

for mode in personal work both; do
  new_home "git-$mode" .config/git projects/side work/client
  "$dot" stow personal --target "$home"
  printf '[init]\n\tdefaultBranch = main\n[user]\n\tname = Distro Default\n\temail = distro@example.test\n' > "$home/.config/git/config"
  for id in personal work; do
    printf '[user]\n\tname = %s User\n\temail = %s@example.test\n' "$id" "$id" > "$home/.config/git/$id.inc"
  done
  cp "$repo_dir/examples/git/gitconfig.$mode" "$home/.gitconfig"
  side="$home/projects/side"
  work="$home/work/client"
  git_at_home init -q "$side"
  git_at_home init -q "$work"
  side_email="${mode/both/personal}@example.test"
  work_email="${mode/both/work}@example.test"
  check "$(git_at_home -C "$side" config --get user.email)" = "$side_email"
  check "$(git_at_home -C "$work" config --get user.email)" = "$work_email"
  check "$(git_at_home -C "$work" config --get core.editor)" = nvim
  check "$(git_at_home -C "$work" config --get init.defaultBranch)" = main
  for id in GIT_AUTHOR_IDENT GIT_COMMITTER_IDENT; do
    contains "$(git_at_home -C "$work" var "$id")" "<$work_email>"
  done
  if [[ "$mode" == both ]]; then
    tree="$home/projects/client-wt"
    git_at_home -C "$work" commit -q --allow-empty -m init
    git_at_home -C "$work" worktree add -q -b wt-check "$tree"
    check "$(git_at_home -C "$tree" config --get user.email)" = work@example.test
    contains "$(git_at_home -C "$tree" var GIT_AUTHOR_IDENT)" '<work@example.test>'
    shared_git="$repo_dir/home/common/.config/dotfiles/git.inc"
    checksum="$(cksum < "$shared_git")"
    git_at_home config --global alias.st status
    check "$(cksum < "$shared_git")" = "$checksum"
    grep -qF 'st = status' "$home/.gitconfig"
  fi
done
printf 'Passed Git identity checks\n'

new_home sk-target
new_repo sk-repo home/common/.ideavimrc home/full/.zshrc skills/{alpha,beta}/SKILL.md skills/alpha/scripts/run.py
expect 0 "$test_dot" stow personal --dry-run --target "$home"
contains "$output" 'LINK: .gemini/config/skills/alpha =>'
absent .agents .claude .gemini .pi
for root in "${skill_roots[@]}"; do
  mkdir -p "$home/$root/foreign-skill"
  echo '# foreign' > "$home/$root/foreign-skill/SKILL.md"
done
for action in stow restow unstow; do
  if [[ "$action" == restow ]]; then rm -rf "$repo/skills/beta"; fi
  "$test_dot" "$action" personal --target "$home"
  for root in "${skill_roots[@]}"; do
    check -f "$home/$root/foreign-skill/SKILL.md"
    if [[ "$action" == stow ]]; then check -L "$home/$root/beta"; else absent "$root/beta"; fi
    if [[ "$action" == unstow ]]; then
      absent "$root/alpha"
    else
      check -L "$home/$root/alpha"
      cmp "$repo/skills/alpha/scripts/run.py" "$home/$root/alpha/scripts/run.py"
    fi
  done
done
new_home sk-conflict .claude/skills/alpha
echo '# alpha' > "$home/.claude/skills/alpha/SKILL.md"
expect 1 "$test_dot" stow personal --target "$home"
absent .ideavimrc .agents/skills/alpha
printf 'Passed four-root skill checks\n'

if command -v nvim >/dev/null; then
  cat > "$scratch/nvim-check.lua" <<'LUA'
local ok, err = xpcall(function()
  local full = vim.env.DOT_PROFILE == "personal"
  local root = vim.env.XDG_CONFIG_HOME .. "/nvim"
  vim.opt.rtp:prepend(root)
  for _, file in ipairs(vim.fn.globpath(root, "**/*.lua", false, true)) do
    assert(loadfile(file), "failed to parse " .. file)
  end
  local base = {
    mason = require("john.plugins.lsp.mason")[2],
    lspconfig = require("john.plugins.lsp.lspconfig"),
    linting = require("john.plugins.linting"),
    formatting = require("john.plugins.formatting"),
    treesitter = require("john.plugins.treesitter"),
  }
  assert(vim.deep_equal(base.mason.opts.ensure_installed, { "ts_ls", "lua_ls", "emmet_ls" }), "shared mason list changed")
  assert(base.lspconfig.opts.servers.vue_ls == nil, "shared vue_ls")
  assert(base.linting.opts.linters_by_ft.vue == nil, "shared vue linter")
  assert(base.formatting.opts.formatters_by_ft.blade == nil, "shared blade formatter")
  assert(type(base.formatting.opts.format_on_save) == "table", "shared format_on_save")
  assert(not vim.tbl_contains(base.treesitter.opts.parsers, "blade"), "shared blade parser")
  assert(pcall(require, "john.extras.mason") == full, "john.extras presence mismatch")
  require("john.core.keymaps")
  if full then
    local extras = {}
    for name, spec in pairs(base) do
      extras[name] = require("john.extras." .. name)
      assert(extras[name][1] == spec[1], "john.extras." .. name .. " does not extend " .. spec[1])
    end
    -- lazy.nvim replaces lists unless the shared spec names them in opts_extend.
    assert(vim.tbl_contains(base.mason.opts_extend, "ensure_installed"), "mason list would be replaced")
    assert(vim.tbl_contains(extras.lspconfig.opts.servers.emmet_ls.filetypes, "html"), "missing shared emmet_ls filetypes")
    assert(vim.tbl_contains(base.treesitter.opts_extend, "parsers"), "treesitter parsers would be replaced")
    assert(vim.tbl_contains(base.treesitter.opts_extend, "filetypes"), "treesitter filetypes would be replaced")
    assert(extras.lspconfig.opts.servers.vue_ls ~= nil, "missing vue_ls")
    assert(extras.linting.opts.linters_by_ft.vue ~= nil, "missing vue linter")
    assert(type(extras.formatting.opts.format_on_save) == "function", "full profile should skip Java on save")
    assert(vim.tbl_contains(extras.treesitter.opts.parsers, "blade"), "missing blade parser")
    assert(type(extras.treesitter.init) == "function", "missing blade registration")
    require("john.extras.diffstream").init()
  end
  assert((vim.fn.maparg("<leader><leader>d", "n") ~= "") == full, "diffstream keymap mismatch")
  local lazy = table.concat(vim.fn.readfile(root .. "/lua/john/lazy.lua"), "\n")
  local plugins = assert(lazy:find('import = "john.plugins" }', 1, true))
  local lsp = assert(lazy:find('import = "john.plugins.lsp" }', 1, true))
  local extras = lazy:find('import = "john.extras" }', 1, true)
  if full then
    assert(extras and extras > math.max(plugins, lsp), "import john.extras after shared specs")
  else
    assert(not extras, "unexpected john.extras")
  end
end, debug.traceback)
if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd("cquit 1")
end
LUA
  nvim_cmd=(nvim --headless -u NONE -i NONE +"luafile $scratch/nvim-check.lua" +qa)
  for profile in personal client; do
    new_home "nvim-$profile"
    "$dot" stow "$profile" --target "$home"
    XDG_CONFIG_HOME="$home/.config" DOT_PROFILE="$profile" expect 0 "${nvim_cmd[@]}"
  done
  XDG_CONFIG_HOME="$scratch/nvim-client/.config" DOT_PROFILE=personal expect 1 "${nvim_cmd[@]}"
  contains "$output" 'john.extras presence mismatch'
  printf 'Passed Neovim profile checks\n'
fi
