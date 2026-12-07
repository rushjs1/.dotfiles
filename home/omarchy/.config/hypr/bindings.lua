-- Keep only your personal keybinding overrides here. Add new bindings or
-- unbind defaults before replacing them.

-- See current bindings and descriptions:
--   omarchy menu keybindings --print

-- To disable every Omarchy default binding, set this in
-- ~/.config/hypr/hyprland.lua before require("default.hypr.omarchy"), then add
-- only the bindings you want below:
--   omarchy_default_bindings = false

-- To disable all preinstalled app/webapp bindings, set:
--   omarchy_preinstalled_bindings = false

-- Add a new binding.
-- o.bind("SUPER + SHIFT + R", "SSH", "alacritty -e ssh your-server")

-- Change an existing binding by unbinding it first, then binding the key again.
-- This example changes SUPER+SPACE from the launcher to the Omarchy root menu.
-- hl.unbind("SUPER + SPACE")
-- o.bind("SUPER + SPACE", "Omarchy menu", "omarchy-menu toggle root")

-- Disable a default binding without replacing it.
-- hl.unbind("SUPER + SHIFT + B")

-- Logitech MX Keys examples:
-- o.bind("SUPER + SHIFT + S", nil, "omarchy-capture-screenshot")
-- o.bind("SUPER + H", nil, "voxtype record toggle")
-- o.bind("SUPER + PERIOD", nil, "omarchy-shell shell toggle omarchy.emojis")

-- Open the ChatGPT app instead of web app.
hl.unbind("SUPER + SHIFT + A")
o.bind("SUPER + SHIFT + A", "ChatGPT", { launch = "chatgpt" })

hl.unbind("SUPER + SHIFT + C") -- prev HEY calendar
o.bind("SUPER + SHIFT + C", "ChatGPT - web", { webapp = "https://chatgpt.com" })

hl.unbind("SUPER + SHIFT + E") -- prev HEY email
o.bind("SUPER + SHIFT + E", "Gmail", { webapp = "https://mail.google.com/mail/u/0/#inbox" })

hl.unbind("SUPER + SHIFT + G") -- prev signal
o.bind("SUPER + SHIFT + G", "GitHub", { webapp = "https://github.com/rushjs1" })

hl.unbind("SUPER + SHIFT + S") -- prev Google Maps
o.bind("SUPER + SHIFT + S", "Music", { omarchy = "spotify" })

hl.unbind("SUPER + SHIFT + M") -- prev Music
o.bind("SUPER + SHIFT + M", "Google Maps", { webapp = "https://maps.google.com/", focus = true })

o.rebind("SUPER + SHIFT + P", "Bitwarden", { webapp = "https://vault.bitwarden.com/#/vault" })

hl.unbind("SUPER + F")
hl.unbind("SUPER + ALT + F")

o.bind("SUPER + F", "Full width", hl.dsp.window.fullscreen({ mode = "maximized" }))
o.bind("SUPER + ALT + F", "Full screen", hl.dsp.window.fullscreen({ mode = "fullscreen" }))

hl.config({
	binds = {
		movefocus_cycles_fullscreen = true,
	},
})

-- Dictation keys from before Alt + Space and Right Alt became the defaults.
-- Remove these lines to give the keys back to applications.
if o.dictation_installed and o.dictation_installed() then
	o.rebind("SUPER + CTRL + X", "Toggle dictation", "omarchy-dictation toggle")
	o.bind_hold(
		"F9",
		"Start dictation (push-to-talk)",
		"omarchy-dictation start",
		"Stop dictation (push-to-talk)",
		"omarchy-dictation stop"
	)
end

-- BEGIN OMARCHY APPSHOTS
dofile(os.getenv("HOME") .. "/.config/hypr/omarchy-appshots.lua")
-- END OMARCHY APPSHOTS

o.bind("SUPER + ALT + O", "Workspace window overview", '"$HOME/.config/hypr/workspace-overview/overview.py"')
