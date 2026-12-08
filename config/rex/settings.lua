-- Applies app settings to the connected Rex app: rex do settings.lua theme=/path/to/theme.txt
-- The app must allow it: Settings > General > Remote Control.

local settings = {
  { "interface.appearance.scheme", "auto" },
  { "interface.toolbar.layout", "above" },
  { "interface.tab_behavior.fill", false },
  { "interface.tabs.color", "never" },
  { "interface.tabs.shell_icon_theme", "theme" },
  { "interface.panes.density", "comfortable" },
  { "interface.panes.headers", "on_hover" },
  { "interface.active_panes.active_border", true },
  { "interface.active_panes.active_border_color", "accent" },
  { "interface.pane_padding.horizontal", 10 },
  { "interface.pane_padding.vertical", 6 },
  { "interface.pane_padding.program_background", true },
  { "terminal.typography.font", "CaskaydiaCove Nerd Font" },
  { "terminal.typography.size", 12.5 },
  { "themes.light.palette", "merino-light" },
}

for _, setting in ipairs(settings) do
  rex.client.queue("client.setting." .. setting[1], { value = setting[2] })
end

if rex.args.theme then
  rex.client.queue("client.theme.import", { path = rex.args.theme })
end