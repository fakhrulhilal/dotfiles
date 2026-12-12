-- applies them: "Apply Dotfiles UI Config" in the command palette, or `rex do apply_ui_config theme=$DOT_HOME/config/rex/theme.txt`.
-- The app must allow it: Settings > General > Remote Control.

local settings = {
  { "interface.appearance.scheme", "auto" },
  { "interface.toolbar.layout", "above" },
  { "interface.toolbar.auto_hide_toolbar", "always_show" },
  { "interface.tab_behavior.fill", false },
  { "interface.tabs.color", "never" },
  { "interface.tabs.shell_icon_theme", "theme" },
  { "interface.panes.density", "comfortable" },
  { "interface.panes.headers", "on_hover" },
  { "interface.active_panes.active_border", true },
  { "interface.active_panes.active_border_color", "green" },
  { "interface.app_icon.show_app_icon", "menu_bar_only" },
  { "interface.pane_padding.horizontal", 10 },
  { "interface.pane_padding.vertical", 6 },
  { "interface.pane_padding.program_background", true },
  { "terminal.typography.font", "CaskaydiaCove Nerd Font" },
  { "terminal.typography.size", 12.5 },
  { "themes.light.palette", "merino-light" },
}

rex.action{
  name = "apply_ui_config",
  title = "Apply Dotfiles UI Config",
  description = "Restores the UI settings kept in the dotfiles; theme imports a Ghostty theme file as the dark theme.",
  category = "Settings",
  args = { theme = "string?" },
  run = function(_, args)
    for _, setting in ipairs(settings) do
      rex.client.queue("client.setting." .. setting[1], { value = setting[2] })
    end
    if args.theme then
      rex.client.queue("client.theme.import", { path = args.theme })
    end
  end,
}