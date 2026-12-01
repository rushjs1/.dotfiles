# Work environment

Use these files as a reference when entering settings on the work machine.

## Zsh

Use [`.zshrc`](zsh/.zshrc) in your home directory, or under `ZDOTDIR` if set. If an existing startup file already calls `compinit`, keep one call.

- The first block runs Homebrew's `shellenv` from the Apple silicon path (`/opt/homebrew`) or the Intel path (`/usr/local`). The next block adds your local bin directory when it exists and keeps `PATH` entries unique.
- The prompt shows the current directory. Zsh keeps up to 2,000 history entries in memory and saves up to 1,000. The arrow keys search history using what you've typed. With fzf installed, Ctrl+R opens fuzzy history search.
- The final block loads autosuggestions and syntax highlighting from Homebrew when they are installed.

Install the tools with Homebrew. The Zsh integration requires fzf 0.48 or newer. Neovim uses ripgrep for project search.

```sh
brew install fzf zsh-autosuggestions zsh-syntax-highlighting ripgrep
```

## Ghostty

Open the active config with `ghostty +edit-config` and enter the settings in [`config`](ghostty/config). It carries over the color palette, the solid block cursor, and the window padding.

Command+Shift+Left and Command+Shift+Right move the current tab. The Meslo font is optional. Homebrew provides it through the `font-meslo-lg-nerd-font` cask. Remove the `font-family` line to use Ghostty's default font.

## Neovim

Run `:echo stdpath('config')` in Neovim to find the directory for [`init.lua`](nvim/init.lua). With the default paths, the file is `~/.config/nvim/init.lua`. The config uses relative line numbers, case-aware search, two-space indentation, and split and tab shortcuts before you install any plugins.

Install the following packages to get Telescope search and Git signs. The plugin setup requires Neovim 0.11.7 or later built with LuaJIT, Git, and ripgrep. In Zsh, run these commands once, then restart Neovim. For a custom Neovim profile, set `pack_dir` to the result of `:echo stdpath('data')` followed by `/site/pack/client/start`.

Each plugin is checked out at the commit the personal config uses, so the code matches what has already been tested. After each `checkout`, Git prints a "detached HEAD" note. That is expected because the plugin is on a fixed commit instead of a branch. The last command builds the help tags so `:help telescope` and `:help gitsigns` work.

```sh
pack_dir="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site/pack/client/start"
mkdir -p "$pack_dir"
git clone https://github.com/nvim-lua/plenary.nvim.git "$pack_dir/plenary.nvim"
git -C "$pack_dir/plenary.nvim" checkout 74b06c6c75e4eeb3108ec01852001636d85a932b
git clone https://github.com/nvim-telescope/telescope.nvim.git "$pack_dir/telescope.nvim"
git -C "$pack_dir/telescope.nvim" checkout 40aedd8a68c78a656a10a8d62d80c54af59420fb
git clone https://github.com/lewis6991/gitsigns.nvim.git "$pack_dir/gitsigns.nvim"
git -C "$pack_dir/gitsigns.nvim" checkout d4854fa9a94b5c8b37dd209fb4a19e98e764186f
nvim --headless -c 'helptags ALL' -c q
```

| Key | Action |
| --- | --- |
| `jk` | Exit insert mode |
| `Space w` | Save the current file |
| `Space sv` and `Space sh` | Split the window vertically or horizontally |
| `Space tn` and `Space tp` | Move between tabs |
| `Space tt` and `Space vt` | Open a terminal in a horizontal or vertical split |
| `x` | Delete a character without copying it |
| `J` and `K` | Scroll half a page down or up and center the cursor |
| `G` | Jump to the end of the file and center it |
| `J` and `K` in visual mode | Move the selected lines down or up |
| `m` in visual mode | Leave visual mode |
| `r` and `E` | Redo, or move to the end of the word and start typing |
| `Space +` and `Space -` | Increase or decrease the number under the cursor |
| `Space p` and `Space ff` | Find files or search their contents with Telescope |
| `Space fc` and `Space fb` | Search for the word under the cursor or find an open buffer |
| `Space fr`, `Space ht`, and `Space /` | Find a recent file, search help, or search the current file |
| `Space td` and `Space r` | List diagnostics or references to the word under the cursor in Telescope |
| `[h` and `]h` | Jump between changes with Gitsigns |
| `Space hp`, `Space hs`, and `Space hb` | Preview a change, stage it, or show blame for the current line |
| `Space hr` | Undo the change under the cursor |
| `Space hs` and `Space hr` in visual mode | Stage or undo the selected lines |
| `Space hS` and `Space hR` | Stage or undo every change in the file |
| `Space hB` | Turn blame at the end of the current line on or off |
| `Space dt` and `Space hD` | Compare the file with the staged version or with the commit before the latest one |
| `ih` | Select the change under the cursor, as in `vih` or `dih` |
| `Ctrl+n` and `Ctrl+p` | Complete words in insert mode, or move through an open completion menu |
| `Ctrl+y` | Accept the selected completion. Enter and Tab do not accept it. |
| `Ctrl+e` | Close the completion menu without inserting anything |
| `Ctrl+x Ctrl+o` | Request language-server completion when a server is attached |
| `gd`, `gD`, `gi`, and `gr` | Go to the definition, declaration, or implementation, or list references |
| `gtr`, `gti`, and `gtd` | List references, implementations, or type definitions in Telescope |
| `hd` and `Space d` | Show documentation for the word under the cursor or the diagnostics on the current line |
| `Space ca` and `Space rn` | Show code actions or rename the symbol under the cursor |
| `Space td` with a language server | List diagnostics for the current file in Telescope |
| `Space rs` | Restart the language server. This needs Neovim 0.12 or later. |

Neovim provides `[d` and `]d` to jump between diagnostics and `gc` to toggle comments by default, so the config does not map them. Pressing `Space hs` on a change that is already staged unstages it.

When a language server is attached, the completion menu opens as you type. Nothing is inserted until you pick an item with `Ctrl+n` or `Ctrl+p`.

Choose a language server once you know the project stack. Install the server through your usual package source, then configure it with `vim.lsp.config` and enable it with `vim.lsp.enable`. Use the project's formatter command for the first pass.
