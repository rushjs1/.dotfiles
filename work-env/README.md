# Work environment

Use these files as a reference when entering settings on the work machine.

## Zsh

Use [`.zshrc`](zsh/.zshrc) in your home directory, or under `ZDOTDIR` if set. If an existing startup file already calls `compinit`, keep one call.

- The first block runs Homebrew's `shellenv` when it finds Brew. The next block adds your local bin directory when it exists and keeps `PATH` entries unique.
- The prompt shows the current directory. Zsh keeps up to 2,000 history entries in memory and saves up to 1,000. The arrow keys search history using what you've typed. With fzf installed, Ctrl+R opens fuzzy history search.
- The final block loads autosuggestions and syntax highlighting when it finds their files.

If you use Homebrew, install the tools you need. The Zsh integration requires fzf 0.48 or newer. Neovim uses ripgrep for project search.

```sh
brew install fzf zsh-autosuggestions zsh-syntax-highlighting ripgrep
```

## Ghostty

Open the active config with `ghostty +edit-config` and enter the settings in [`config`](ghostty/config). It carries over the color palette, the solid block cursor, and the window padding.

The tab shortcuts use Command+Shift+Left and Command+Shift+Right on macOS. On Linux, change `super` to `ctrl` in the two `move_tab` lines. The Meslo font is optional. On macOS, Homebrew provides it through the `font-meslo-lg-nerd-font` cask. Remove the `font-family` line to use Ghostty's default font.

## Neovim

Run `:echo stdpath('config')` in Neovim to find the directory for [`init.lua`](nvim/init.lua). With the default paths on macOS and Linux, the file is `~/.config/nvim/init.lua`. The config uses relative line numbers, case-aware search, and split and tab shortcuts before you install any plugins.

Install the following packages to get Telescope search and Git signs. The plugin setup requires Neovim 0.11.7 or later built with LuaJIT, Git, and ripgrep. In Zsh, run these commands once, then restart Neovim. For a custom Neovim profile, set `pack_dir` to the result of `:echo stdpath('data')` followed by `/site/pack/client/start`.

```sh
pack_dir="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site/pack/client/start"
mkdir -p "$pack_dir"
git clone --depth 1 https://github.com/nvim-lua/plenary.nvim.git "$pack_dir/plenary.nvim"
git clone --depth 1 https://github.com/nvim-telescope/telescope.nvim.git "$pack_dir/telescope.nvim"
git clone --depth 1 https://github.com/lewis6991/gitsigns.nvim.git "$pack_dir/gitsigns.nvim"
```

| Key | Action |
| --- | --- |
| `jk` | Exit insert mode |
| `Space w` | Save the current file |
| `Space sv` and `Space sh` | Split the window vertically or horizontally |
| `Space tn` and `Space tp` | Move between tabs |
| `Space p` and `Space ff` | Find files or search their contents with Telescope |
| `Space fc` and `Space fb` | Search for the word under the cursor or find an open buffer |
| `[h` and `]h` | Jump between changes with Gitsigns |
| `Space hp`, `Space hs`, and `Space hb` | Preview a change, stage it, or show blame for the current line |
| `Ctrl+n` and `Ctrl+p` | Complete words in insert mode |
| `Ctrl+x Ctrl+o` | Request language-server completion when a server is attached |

Choose a language server once you know the project stack. Install the server through your usual package source, then configure it with `vim.lsp.config` and enable it with `vim.lsp.enable`. Use the project's formatter command for the first pass.
