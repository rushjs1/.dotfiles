# Work dotfiles

Shell, terminal, and editor settings for a work Mac.

## What's in here

- `Brewfile` lists the apps and tools to install.
- `install.sh` installs them and links the settings into place.
- `home/` holds the settings files.

## Setup

1. Install Homebrew from [brew.sh](https://brew.sh).
2. Clone this repo and run the install script.

   ```sh
   git clone <repo-url> ~/.dotfiles
   ~/.dotfiles/install.sh
   ```

3. Open Ghostty and run `nvim`. Wait for setup to finish, then quit and run `nvim` again.
4. In Neovim, run `:MasonInstall eslint_d stylua` to add linting and Lua formatting.
5. If you use VS Code, install its extensions. If `code` isn't found, run **Shell Command: Install 'code' command in PATH** from the VS Code command palette first.

   ```sh
   code --install-extension vscodevim.vim --install-extension esbenp.prettier-vscode \
     --install-extension usernamehw.errorlens --install-extension PKief.material-icon-theme \
     --install-extension borekb.darker-plus-theme
   ```

## Good to know

- If a settings file like `~/.zshrc` already exists, the script installs the tools but links none of the settings. Move the file out of the way and run `install.sh` again.
- The settings in your home folder are links to this repo. Editing one changes the repo.
- You can run `install.sh` again any time to install anything missing. Run `brew upgrade` to update apps.
- To skip Herdr, delete `brew "herdr"` from `Brewfile` before you run the script.
- Don't turn on VS Code Settings Sync with a personal account on this machine. The settings already come from this repo.

## What you get

- **Zsh** has a custom prompt, history search with the arrow keys and Ctrl+R, autosuggestions, and syntax highlighting.
- **Ghostty** has the color scheme and the Meslo Nerd Font.
- **Herdr** adds tabs and panes. Run `herdr` to start it, then press Ctrl+Space before each shortcut.
- **IdeaVim** brings Vim keys to JetBrains IDEs. Install the IdeaVim plugin in the IDE first.
- **Neovim** is set up for TypeScript, React, and Lua. It formats with the Prettier installed in each project.
- **VS Code** has Vim keys, Prettier on save, inline errors, and the Darker+ theme.
