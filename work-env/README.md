# Work environment

Use these files as a reference when entering settings on the work machine.

## Homebrew packages

The [`Brewfile`](Brewfile) lists every tool this setup uses. From this folder, install them all with one command. Remove a line first to skip that package.

```sh
brew bundle --file=Brewfile
```

It installs fzf, ripgrep, the two Zsh plugins, Neovim, Node.js, the tree-sitter CLI, Herdr, Ghostty, and the Meslo Nerd Font.

## Zsh

Use [`.zshrc`](zsh/.zshrc) in your home directory, or under `ZDOTDIR` if set. If an existing startup file already calls `compinit`, keep one call.

- The first block runs Homebrew's `shellenv` from the Apple silicon path (`/opt/homebrew`) or the Intel path (`/usr/local`). The next block adds your local bin directory when it exists and keeps `PATH` entries unique.
- The prompt shows the current directory. Zsh keeps up to 2,000 history entries in memory and saves up to 1,000. The arrow keys search history using what you've typed. With fzf installed, Ctrl+R opens fuzzy history search.
- The final block loads autosuggestions and syntax highlighting from Homebrew when they are installed.

To try the optional Zsh theme, run `zsh -f` from the repository root. At the new prompt, source the theme.

```zsh
source ./work-env/zsh/theme.zsh
```

The clean shell skips your startup settings, including inline suggestions. Type `exit` to return to your usual shell.

To use the theme at startup, copy [`theme.zsh`](zsh/theme.zsh) next to `.zshrc`. Add `source "${ZDOTDIR:-$HOME}/theme.zsh"` after the `PROMPT` assignment. Set `ZSH_THEME_PLAIN=1` before sourcing the file to use standard characters.

The Zsh integration requires fzf 0.48 or newer. Neovim uses ripgrep for project search.

## Ghostty

Open the active config with `ghostty +edit-config` and enter the settings in [`config`](ghostty/config). It carries over the color palette, the solid block cursor, and the window padding.

Command+Shift+Left and Command+Shift+Right move the current tab. The Meslo font is optional. The Brewfile installs it through the `font-meslo-lg-nerd-font` cask. Remove the `font-family` line to use Ghostty's default font.

## Herdr

The Brewfile installs Herdr for tabs and panes. Enter the settings from [`config.toml`](herdr/config.toml) in `~/.config/herdr/config.toml`. Run `herdr config check` to validate the file. [Herdr setup](https://herdr.dev/tui/docs/install/)

- Ctrl+Space is the prefix. After the prefix, `t` opens a tab, the arrow keys move between tabs, and `h` splits a pane horizontally. `w` opens a workspace, `s` picks one, and `[` and `]` move between workspaces.
- After the prefix, `p` opens Go to, `b` edits scrollback, `e` toggles the sidebar, `r` reloads the config, and Shift+S opens settings.
- The config keeps the custom palette, 32-column sidebar, and top-right position for in-app toasts. It skips first-run setup, starts new panes in Zsh, and turns off saving pane screen history across restarts.

## IdeaVim

Install IdeaVim from **Settings > Plugins** in your JetBrains IDE. Enter the settings from [`.ideavimrc`](ideavim/.ideavimrc) in `~/.ideavimrc`. [JetBrains IdeaVim setup](https://github.com/JetBrains/ideavim#setup)

- The current line shows its number and surrounding lines show relative distances. `scrolloff=8` keeps eight lines of context when possible. Yanks and pastes use the system clipboard.
- `jk` exits insert mode. In normal mode, `J` and `K` scroll half a page and center the cursor, `G` jumps to the last line and centers it, and `E` starts inserting after the end of the word. Space is the leader key. `Space p` opens Go to File and `Space w` saves the current document.
- In visual mode, `m` exits the selection and `J` and `K` move selected lines down or up.

## Neovim

The [`nvim`](nvim) folder is the personal `nvim-lazy` config with the parts the client machine does not need taken out. Copy the whole folder, including `lazy-lock.json`, to `~/.config/nvim`.

The Brewfile installs Neovim and the tools the config builds and runs with. Mason installs the language servers with npm, so Node.js must be on your `PATH`. The Treesitter parsers and two plugins compile C code, so the Xcode command-line tools must be present. If `xcode-select -p` prints an error, run `xcode-select --install`.

```sh
xcode-select -p
```

On first launch, lazy.nvim clones each plugin from GitHub at the commit in `lazy-lock.json` and compiles the Treesitter parsers. Mason then installs `ts_ls`, `lua_ls`, and `emmet_ls` in the background. Run `:Mason` to watch the progress, then reopen the file so the servers attach. lazy.nvim installs itself from its latest stable release, so its own line in `lazy-lock.json` changes after the first launch. That is expected.

Install the linter and the Lua formatter once with Mason. The linter runs only in projects that have an ESLint config. Prettier comes from the project's own `node_modules`, so files are formatted with the version and settings the project uses.

```vim
:MasonInstall eslint_d stylua
```

The client config leaves out these parts of the personal config.

- claude-code.nvim, because it sends code to an outside service.
- diffstream.nvim and peek-css, because they are private repositories that the client machine cannot clone.
- The `dev` block that loads personal plugins from `~/plugins`. The public personal plugins, clock.nvim and nuxt-goto.nvim, install from GitHub like any other plugin.
- The Vue, Go, Python, Java, C#, C, PHP, and Blade language servers, formatters, linters, and Treesitter parsers.

The lock file pins nvim-lsp-file-operations to a newer commit than the personal config. The older commit fails every 30 seconds on a new machine because its log file does not exist yet.
