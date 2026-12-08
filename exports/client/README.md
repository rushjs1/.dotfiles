# Environment Files

Shell, terminal, and editor settings.

## What's in here

- `Brewfile` lists the apps and tools to install.
- `install.sh` installs them, backs up conflicts when confirmed, prunes removed links, and links `home/` with GNU Stow.
- `home/` holds the settings files and agent skills.

## Setup

1. Install Homebrew from [brew.sh](https://brew.sh).
2. Clone this repo and run the install script.

   ```sh
   git clone https://github.com/rushjs1/dotfiles-minimal.git ~/.dotfiles
   ~/.dotfiles/install.sh
   ```

## Updating and adding skills

After pulling new configs or skills, relink without re-running Homebrew:

```sh
~/.dotfiles/install.sh --skip-packages
```

If local files, foreign symlinks, or real skill-folder copies exist at managed paths, `install.sh` prompts before moving them to `~/.dotfiles-backups/`. Pass `--backup-conflicts` to back them up non-interactively. Plain `--dry-run` reports conflicts and exits non-zero; pair `--dry-run` with `--backup-conflicts` to preview the full backup and link plan without writing:

```sh
~/.dotfiles/install.sh --backup-conflicts --skip-packages
~/.dotfiles/install.sh --dry-run --backup-conflicts --skip-packages
```
