# Dotfiles

GNU Stow links configuration files from `home/` into your home directory. `dot/bin/dot` is the main CLI (`init`, `update`, `doctor`, `stow`, `restow`, `unstow`, `migrate`, and `export`), and `install.sh` forwards directly to `dot init`.

## Repository layout

```text
~/.dotfiles/
	dot/
		bin/dot               # main CLI entrypoint (plus dot-* compatibility symlinks)
		commands/
			init.sh           # idempotent new-machine bootstrap, conflict backup, and Git setup
			update.sh         # fast-forward pull, package refresh, restow, and post-update doctor
			doctor.sh         # read-only health check for links, skills, Git identity, and tools
			stow.sh           # isolated GNU Stow and four-root skill linking (stow/restow/unstow)
			migrate.sh        # one-time migration helper for legacy symlinks
			export.sh         # writes the client profile into a standalone repository
		lib/
			terminal-output.sh # TTY/NO_COLOR-aware colored status glyphs and prompts
			help.sh           # lazily loaded CLI overview and per-command help guides
			cli.sh            # shared path, quoting, flag parsing, and usage helpers
			profile.sh        # OS detection and stateless profile resolution
			platform.sh       # Homebrew discovery, package install/refresh, and font cache
			git-health.sh     # isolated non-repo Git inspection for dot doctor
			git-identity.sh   # staged interactive local Git identity setup for dot init
			inspect.pl        # batched single-process ownership, legacy, and preflight inspector
		tests/stow            # automated Stow, CLI, Git, Zsh, skill, color, and Neovim tests
	home/
		common/               # shared IdeaVim, Herdr, Zsh theme, Git fragment, shared Neovim
		full/                 # personal Mac & Omarchy shell, WezTerm, Ghostty, full Neovim overlay
		client/               # minimal Mac shell (fnm), Ghostty, VS Code, client Neovim overlay
		omarchy/              # Omarchy Linux shell/Ghostty overrides, Hyprland, shell.json, Meslo font
	skills/                   # canonical agent skill directories
	packages/
		Brewfile.personal     # personal Mac dependencies
		Brewfile.client       # minimal client Mac dependencies
	examples/git/             # local Git identity templates (personal, work, both)
	exports/client/           # install.sh and README.md for the exported client repository
	install.sh                # compatibility wrapper forwarding to dot/bin/dot init
```

## Profiles

| Profile | Stow packages | Agent skills | Intended machine |
| --- | --- | --- | --- |
| `personal` | `common`, `full` | All directories under `skills/` | Personal MacBook Pro |
| `omarchy` | `common`, `full`, `omarchy` | All directories under `skills/` | Omarchy Linux miniPC |
| `client` | `common`, `client` | `handoffs`, `incremental-commits`, `simplification` | Minimal client or work Mac |

Use one profile per home directory. Switching profiles requires running `dot unstow` on the old profile before running `dot stow` on the new profile.

All three profiles share the Neovim plugin specs under `home/common/.config/nvim/lua/john/plugins`. That shared set is the client setup. `home/full` and `home/client` each supply their own `lua/john/lazy.lua` and `lazy-lock.json`. The full `lazy.lua` also imports `lua/john/extras`, which holds the full-only plugins and specs that add languages to the shared ones (for example, `extras/lspconfig.lua` adds Vue, Go, Python, Java, C, and C# servers). lazy.nvim merges each extras spec's `opts` table into the shared spec with the same plugin name. A list the extras add to, such as the Treesitter parsers, must appear in the shared spec's `opts_extend`, or lazy.nvim replaces the list instead of appending to it. Blade queries also live under `home/full/.config/nvim`.

Each selected skill directory under `skills/` is linked directly into four real parent directories: `~/.agents/skills`, `~/.claude/skills`, `~/.gemini/config/skills`, and `~/.pi/agent/skills`. Sibling skills installed by other tools stay untouched.

## Link or preview files

Install GNU Stow with `brew install stow` on macOS or `omarchy pkg add stow` on Omarchy.

Preview what a profile will link without creating directories or modifying files:

```bash
	dot/bin/dot stow omarchy --dry-run
```

Apply links, prune stale owned links after file or directory renames, back up conflicting local files or real skill copies, or remove owned links:

```bash
	dot/bin/dot stow omarchy
	dot/bin/dot restow omarchy
	dot/bin/dot restow omarchy --backup-conflicts
	dot/bin/dot unstow omarchy
```

Pass `--target DIR` to run any command against another directory, such as a temporary folder:

```bash
	target="$(mktemp -d)"
	dot/bin/dot stow client --target "$target"
	dot/bin/dot unstow client --target "$target"
```

`dot/bin/dot` runs GNU Stow inside an empty temporary directory with an isolated `HOME` so ambient `~/.stowrc` or `./.stowrc` files (including `--adopt`) cannot modify tracked files. Finder `.DS_Store` files are ignored. Existing regular files, foreign symlinks, and symlinked parent directories fail preflight before any file changes.

## Bootstrap, update, and verify a machine

Run `~/.dotfiles/dot/bin/dot init` (or `./install.sh`) to install packages, handle conflicting stock files safely, link the matching profile, and optionally configure your local `~/.gitconfig`:

```bash
	~/.dotfiles/dot/bin/dot init                       # defaults to omarchy on Omarchy, personal on macOS
	~/.dotfiles/dot/bin/dot init --backup-conflicts    # back up conflicting stock files before linking
	~/.dotfiles/dot/bin/dot init client                # minimal Mac packages (Brewfile.client) and client links
	~/.dotfiles/dot/bin/dot init --dry-run             # preview without changing any files
```

After initialization on `personal` and `omarchy`, `~/.dotfiles/dot/bin` is prepended to `PATH` in Zsh (ahead of Graphviz `dot`), so new shells can run `dot` directly:

```bash
	dot doctor                  # read-only check of profile links, skills, Git identity, tools, and PATH
	dot update                  # fast-forward pull, refresh packages, restow, and run dot doctor
	dot update --dry-run        # preview pull/package/link plan without mutating refs or files
	dot update --skip-pull      # refresh packages and links from the current local checkout
```

On a fresh Omarchy installation, stock default files may already exist at paths this repository manages (such as `~/.config/ghostty/config`, `~/.config/hypr/bindings.lua`, `~/.config/hypr/input.lua`, and `~/.config/omarchy/shell.json`). Real copies of agent skills may also exist at managed skill paths (such as `~/.agents/skills/<name>` or `~/.claude/skills/<name>`). `dot init` refuses to overwrite existing files or skill copies: in an interactive terminal it prompts before backing them up to `~/.dotfiles-backups/init-conflicts-<timestamp>/`, and in non-interactive mode it exits without changes until you pass `--backup-conflicts` or move them aside manually. On an already-initialized machine, use `dot restow <profile> --backup-conflicts` for a links-only repair without re-running package or runtime steps. Non-skill directories at config file paths, symlinked shared or skill roots (such as `~/.config` or `~/.agents/skills`), and legacy pre-Stow symlinks always require manual review or `dot migrate --apply`.

### Add or remove skills

- **Personal and Omarchy (`personal`, `omarchy`)**: add `skills/<name>/SKILL.md` (or remove it) and run `dot restow <profile>`. If a local real copy or foreign symlink exists at that skill path, run `dot restow <profile> --backup-conflicts` to back it up into `~/.dotfiles-backups/` and link the canonical skill.
- **Client and `dotfiles-minimal` (`client`)**: add `skills/<name>/SKILL.md`, add `<name>` to `@CLIENT_SKILLS` in `dot/lib/inspect.pl`, and run `dot export ~/dotfiles-minimal` (then review, commit, and push `dotfiles-minimal`). On the client Mac, pull `dotfiles-minimal` and run `~/.dotfiles/install.sh --skip-packages` (or `~/.dotfiles/install.sh --backup-conflicts --skip-packages` if local skill copies exist). Removing a skill from `@CLIENT_SKILLS` prunes its old link on `dot restow client` and on the next exported `install.sh` run.

Passing `--target DIR` to `dot init` or `dot update` with a directory other than `$HOME` runs in settings-only mode and skips host package managers, NVM, Valet, and `fc-cache`.

## Update the client repository

The client Mac clones [dotfiles-minimal](https://github.com/rushjs1/dotfiles-minimal), a separate public repository with none of this repository's history. `dot export` rebuilds it from the `client` profile:

```bash
	dot/bin/dot export ~/dotfiles-minimal
```

The target must be the root of a separate Git checkout with no uncommitted, untracked, or ignored files, no submodules, and no `assume-unchanged` or `skip-worktree` entries. `dot export` refuses this repository, its worktrees, and any folder inside or around it. `dot export` links the `client` profile into a temporary folder, copies the real files into `home/`, and replaces everything in the target except `.git`. It leaves out the Git fragment, the Gemini and Pi skill folders, and Finder `.DS_Store` files, and links `.claude/skills` to `.agents/skills`. `Brewfile` comes from `packages/Brewfile.client`, and `install.sh` and `README.md` come from `exports/client/` (including `--backup-conflicts`, `--skip-packages`, `--dry-run`, interactive conflict backup prompts, and dangling link pruning). Review the result with `git -C ~/dotfiles-minimal status --untracked-files=all` and `git -C ~/dotfiles-minimal diff` (then inspect `git -C ~/dotfiles-minimal diff --cached` after staging new files), and commit and push it yourself.

## Migrate an existing machine

If this machine was linked by the previous `install.sh` or `client-env`'s `work-env/install.sh`, preview the legacy symlinks first:

```bash
	dot/bin/dot migrate
```

If you are running `dot` from a linked worktree or a new checkout path, pass `--from` with the previous checkout path:

```bash
	dot/bin/dot migrate --from ~/.dotfiles
```

Back up and detach verified legacy symlinks, then apply the Stow profile:

```bash
	dot/bin/dot migrate --apply
	dot/bin/dot stow omarchy
```

`dot migrate --apply` moves each verified legacy symlink (including legacy skill links and nested `work-env/home` links) into `~/.dotfiles-backups/stow-migration-<timestamp>/` preserving its home-relative path and link target for rollback. If `~/.gitconfig` was a legacy symlink, migration backs up the symlink and writes a real local `~/.gitconfig` (preserving any existing `~/.gitconfig.work.local` include when the old link is dangling after an in-place upgrade). Regular files and foreign symlinks are left untouched and listed for manual review.

## Configure personal or work Git identities

Git identity is independent of the machine profile. Keep `~/.gitconfig` as a real local file so `git config --global` never modifies this repository.

Every profile links shared defaults to `~/.config/dotfiles/git.inc`. Follow [`examples/git/README.md`](examples/git/README.md) to configure **personal only**, **work only**, or **both** (personal default with `~/work/` override).

## Run tests

From the repository root, run:

```bash
	dot/tests/stow
```
