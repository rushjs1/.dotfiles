# Environment Files

Shell, terminal, and editor settings.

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

3. In Neovim, run `:MasonInstall eslint_d stylua` to add linting and Lua formatting.
