# Work environment

Zsh, Ghostty, Herdr, IdeaVim, and Neovim settings for a Mac. The [`home`](home) folder mirrors your home directory. [GNU Stow](https://www.gnu.org/software/stow/) links each file in it to the same path under `~`.

## Setup

Install Homebrew from [brew.sh](https://brew.sh). Its installer also installs the Xcode command-line tools, which provide Git and the C compiler that Neovim's plugins build with. Then clone this repository and run the install script.

```sh
git clone <repository-url> ~/.dotfiles
~/.dotfiles/install.sh
```

The script installs everything in the [`Brewfile`](Brewfile), creates `~/.config/herdr`, and runs Stow. Remove a line from the Brewfile first to skip that package. The script is safe to run again after you change the Brewfile or add a file under `home`. It installs missing packages but leaves installed ones at their current version. Run `brew upgrade` when you want newer versions.

Open Ghostty when the script finishes. Terminal windows that were already open keep their old shell settings.

Stow never replaces an existing file. If `~/.zshrc` or another target already exists, Stow lists the conflict and links nothing. Move that file aside and run the script again.

Each linked path points back into this repository. `~/.config/nvim` is a link to the whole `nvim` folder, so edits made on the machine, including lock file updates, show up in `git status`. `~/.config/herdr` stays a real folder because Herdr writes its logs and session files there. Only `config.toml` inside it is a link.

## Zsh

Stow links [`.zshrc`](home/.zshrc) to `~/.zshrc` and [`theme.zsh`](home/.config/zsh/theme.zsh) to `~/.config/zsh/theme.zsh`.

- The first block runs Homebrew's `shellenv` from the Apple silicon path (`/opt/homebrew`) or the Intel path (`/usr/local`). The next block adds your local bin directory when it exists and keeps `PATH` entries unique.
- `.zshrc` loads `theme.zsh` for the prompt. The left side shows the directory and the Git branch with counts for commits ahead and behind and for conflicted, staged, unstaged, and untracked files. The right side shows the last exit status, which Node.js is active, and a clock. Homebrew's Node.js shows as `system`. Set `ZSH_THEME_PLAIN=1` above the `source` line to use standard characters instead of Nerd Font icons.
- Zsh keeps up to 2,000 history entries in memory and saves up to 1,000. The arrow keys search history using what you've typed. With fzf installed, Ctrl+R opens fuzzy history search.
- The final block loads autosuggestions and syntax highlighting from Homebrew when they are installed.

The Zsh integration requires fzf 0.48 or newer. Neovim uses ripgrep for project search.

## Ghostty

Stow links [`config`](home/.config/ghostty/config) to `~/.config/ghostty/config`. It carries over the color palette, the solid block cursor, and the window padding.

Command+Shift+Left and Command+Shift+Right move the current tab. The prompt icons need the Meslo Nerd Font, which the Brewfile installs through the `font-meslo-lg-nerd-font` cask. To use Ghostty's default font, remove the `font-family` line and set `ZSH_THEME_PLAIN=1`.

## Herdr

The Brewfile installs Herdr for tabs and panes. Stow links [`config.toml`](home/.config/herdr/config.toml) to `~/.config/herdr/config.toml`. Run `herdr config check` to validate the file. [Herdr setup](https://herdr.dev/tui/docs/install/)

Homebrew has a prebuilt Herdr only for macOS 26 on Apple silicon. On other Macs, Homebrew downloads Rust and Zig and builds Herdr from source, which takes a while. Remove its Brewfile line to skip it.

- Ctrl+Space is the prefix. After the prefix, `t` opens a tab, the arrow keys move between tabs, and `h` splits a pane horizontally. `w` opens a workspace, `s` picks one, and `[` and `]` move between workspaces.
- After the prefix, `p` opens Go to, `b` edits scrollback, `e` toggles the sidebar, `r` reloads the config, and Shift+S opens settings.
- The config keeps the custom palette, 32-column sidebar, and top-right position for in-app toasts. It skips first-run setup, starts new panes in Zsh, and turns off saving pane screen history across restarts.

## IdeaVim

Install IdeaVim from **Settings > Plugins** in your JetBrains IDE. Stow links [`.ideavimrc`](home/.ideavimrc) to `~/.ideavimrc`. [JetBrains IdeaVim setup](https://github.com/JetBrains/ideavim#setup)

- The current line shows its number and surrounding lines show relative distances. `scrolloff=8` keeps eight lines of context when possible. Yanks and pastes use the system clipboard.
- `jk` exits insert mode. In normal mode, `J` and `K` scroll half a page and center the cursor, `G` jumps to the last line and centers it, and `E` starts inserting after the end of the word. Space is the leader key. `Space p` opens Go to File and `Space w` saves the current document.
- In visual mode, `m` exits the selection and `J` and `K` move selected lines down or up.

## Neovim

The [`nvim`](home/.config/nvim) folder is the personal `nvim-lazy` config with the parts the client machine does not need taken out. Stow links the whole folder to `~/.config/nvim`.

The Brewfile installs Neovim and the tools the config builds and runs with. Mason installs `ts_ls` and `emmet_ls` with npm, so Node.js must be on your `PATH`. It downloads `lua_ls` from the project's GitHub releases.

For the first launch, run `nvim` without a file. lazy.nvim clones each plugin from GitHub at the commit in `lazy-lock.json` and compiles the Treesitter parsers. Mason then installs `ts_ls`, `lua_ls`, and `emmet_ls` in the background. Run `:Mason` and wait until all three show as installed, then quit and reopen Neovim. A file opened during that first launch has no syntax highlighting or language server until you reopen it. lazy.nvim installs itself from its latest stable release, so its own line in `lazy-lock.json` changes after the first launch. That is expected.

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
