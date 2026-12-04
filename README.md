# Dotfiles

GNU Stow links files from `home/` into a home directory. `dot/bin/dot` selects the Stow packages. `packages/Brewfile` lists the existing personal macOS dependencies.

## Profiles

| Profile | Stow packages | Intended machine |
| --- | --- | --- |
| `personal` | `common`, `personal` | Personal MacBook Pro |
| `work` | `common` | Work MacBook Pro, shared configuration for now |
| `omarchy` | `common`, `personal`, `omarchy` | Omarchy miniPC |

`home/common` holds Zsh, Git, IdeaVim, WezTerm, Ghostty, and Herdr settings. `home/personal` adds the active Neovim configuration and agent skills. Each skill lives in `.agents/skills` and has relative symlinks under `.claude/skills` and `.pi/agent/skills`. Add both aliases when you add a skill. `home/omarchy` supplies the Linux Zsh and Ghostty overrides, Hyprland bindings and input, the Omarchy shell config, and the Meslo font.

The `work` profile currently uses the shared Mac Zsh config. The `client-env` branch holds the curated work shell and Neovim setup for a separate review. `archive/`, `iterm2/`, and the remaining assets are outside the Stow packages.

All profiles link the prompt to `~/.config/zsh/theme.zsh`. Edit `home/common/.config/zsh/theme.zsh` to customize it. Set `ZSH_THEME_PLAIN=1` before the theme loads to use a prompt without Nerd Font glyphs. The old `work-env/zsh/theme.zsh` path still points to the shared theme for manual use.

## Test the links in a temporary home

Install GNU Stow with `brew install stow` on macOS or `omarchy pkg add stow` on Omarchy. From the repository root, run:

```bash
	dot/tests/stow
```

To inspect a profile yourself:

```bash
	target="$(mktemp -d)"
	dot/bin/dot plan omarchy "$target"
	dot/bin/dot stow omarchy "$target"
	dot/bin/dot unstow omarchy "$target"
```

The optional target defaults to `$HOME`. `plan` runs Stow in simulation mode. `stow` creates links. `unstow` removes the selected profile's links, including links in shared packages. Use one profile per target. `--no-folding` keeps parent directories such as `.config` real and lets apps create their own files alongside the links.

Preview the plan before migrating an existing home. With Stow's default conflict handling, an existing file or a link from the previous installer stops the run. Review and back up those paths individually before a live migration. Keep the source checkout where you plan to maintain it, because the installed links point back to that checkout.

`install.sh` is the package bootstrap for a personal Mac or Omarchy. It installs Stow if needed, links the platform profile, then runs the existing package and shell setup. Use `dot/bin/dot` for link-only operations and work profile testing.

## Pick a Git identity by repository directory

The shared `.gitconfig` sets `nvim` as the editor and reads the existing `~/.gitconfig.work.local` include. Its last include reads `~/.config/git/identities.local` when present. Keep your real name, email addresses, and signing settings in private files under `~/.config/git`.

Copy `examples/git/identities.local` to `~/.config/git/identities.local`. Adjust the two directory prefixes and create `personal.inc` and `work.inc` next to it. Set `user.name` and `user.email` in each file. A repository outside both prefixes keeps its existing identity. A linked worktree's Git directory usually belongs to the main checkout, so check the identity from the worktree too.

```bash
	git config --show-origin --get user.email
	git var GIT_AUTHOR_IDENT
```

These rules choose commit authorship. Set the Git remote and SSH key or HTTPS credentials separately for GitHub authentication. [Git conditional includes](https://git-scm.com/docs/git-config#_conditional_includes).
