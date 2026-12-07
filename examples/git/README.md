# Local Git identity setup

Keep `~/.gitconfig` as a real local file on each machine. Running `git config --global` writes to that local file instead of modifying this public repository.

Stowing any profile links shared defaults to `~/.config/dotfiles/git.inc`. Your local `~/.gitconfig` includes that fragment first and then includes the identity file or files that belong on the machine.

## Create private identity files

Create only the files this machine needs under `~/.config/git/`:

```bash
	mkdir -p ~/.config/git
	cp examples/git/identity.inc ~/.config/git/personal.inc
	cp examples/git/identity.inc ~/.config/git/work.inc
```

Edit each file and set both `user.name` and `user.email`. Add `user.signingkey` or `commit.gpgsign` in the same file when an account signs commits. On a dual-identity machine, override every signing setting that differs between accounts in `work.inc`.

## Choose the machine mode

Copy the matching template to `~/.gitconfig`:

- **Personal only:**
  ```bash
  	cp examples/git/gitconfig.personal ~/.gitconfig
  ```
- **Work only:**
  ```bash
  	cp examples/git/gitconfig.work ~/.gitconfig
  ```
- **Both personal and work:**
  ```bash
  	cp examples/git/gitconfig.both ~/.gitconfig
  ```

The `both` template uses `personal.inc` by default (so `~/.dotfiles` and personal repositories work anywhere) and switches to `work.inc` for every repository under `~/work/`. Change `~/work/` in `~/.gitconfig` if your machine keeps work repositories under another folder.

## Precedence on Omarchy

Git reads `~/.config/git/config` before `~/.gitconfig`. Keep Omarchy's `~/.config/git/config` in place so its unrelated defaults remain active. Setting both `user.name` and `user.email` in `personal.inc` and `work.inc` overrides any identity already defined in `~/.config/git/config`.

## Optional stricter dual-identity setup

If you want Git to refuse commits outside named roots instead of falling back to `personal.inc`, replace the unconditional personal include in `~/.gitconfig` with two `[includeIf]` blocks (`gitdir:~/personal/` and `gitdir:~/work/`) and add `useConfigOnly = true` under `[user]`. Note that `user.useConfigOnly = true` only blocks Git from guessing an identity from system account metadata; you must also remove any `[user]` block from `~/.config/git/config` and set a repository-local identity for out-of-tree repositories such as `~/.dotfiles`.

## Verify effective identity and worktrees

Check the active author, committer, and file origin inside a personal repository, a work repository, and any linked worktree:

```bash
	git config --show-origin --get user.name
	git config --show-origin --get user.email
	git var GIT_AUTHOR_IDENT
	git var GIT_COMMITTER_IDENT
```

Git matches `[includeIf "gitdir:..."]` against the repository's Git directory. A linked worktree created outside `~/work/` from a main checkout inside `~/work/` inherits the main repository's Git directory.

These rules control commit authorship only. Configure SSH host aliases in `~/.ssh/config` and active `gh` logins separately.
