-- Linked to ~/.config/rex/init.lua (or %AppData%\rex\init.lua on Windows) by shell/configure/rex.sh.
-- App settings (theme, font, layout) live in settings.lua.

require("keybindings")
require("settings")

-- Private additions kept outside this repo (machine-specific hosts, extra keys); loaded last so they win.
local home = os.getenv("HOME") or os.getenv("USERPROFILE")
local private = home and (home .. "/.secret/config/rex.lua")
local file = private and io.open(private)
if file then
  file:close()
  dofile(private)
end