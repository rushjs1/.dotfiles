# Work environment proposal

Keep the work configuration in this directory so each file can be reviewed and copied on its own.

## Zsh

Keep tab completion and the up and down arrow history search. Add `PATH` entries for the tools in use on the work machine. Start with a standalone config so the shell can start without the Omarchy scripts or the personal integrations in the current [Zsh config](../.zshrc).

## Ghostty

Keep the font size, colors, cursor, padding, and tab shortcuts. Choose the modifier keys and shell path once the target OS is known. Use Ghostty's default clipboard settings for the first version. The current [Ghostty config](../ghostty/config) explicitly allows clipboard reads and writes.

## Neovim

Keep the space leader, `jk` to exit insert mode, split and tab shortcuts, line numbers, and case-insensitive search that respects uppercase letters. These are plain settings in the [keymaps](../nvim-lazy/lua/john/core/keymaps.lua) and [options](../nvim-lazy/lua/john/core/options.lua).

Choose language servers and formatters for the projects in use. Start with manual formatting and add format-on-save where the project calls for it. Keep the first version free of automatic plugin downloads, update checks, and Mason installs. The personal config currently enables those through [lazy.nvim](../nvim-lazy/lua/john/lazy.lua) and [Mason](../nvim-lazy/lua/john/plugins/lsp/mason.lua).

## Decisions for the first version

- Which OS should the files target?
- Which languages and project tools need editor support?
- Which editor dependencies are already available on the work machine?

Review Appshots, dictation, and AI integrations separately if a work task calls for them.
