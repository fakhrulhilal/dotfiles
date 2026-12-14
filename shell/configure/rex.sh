: "${DOT_HOME:=$(dirname "$(dirname "$(dirname "$(printf '%s\n' "$0" | sed "s|^[^/]|$PWD/&|")")")")}"
. "$DOT_HOME/shell/functions.std.sh"

rex_config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/rex"
mkdir -p "$rex_config_dir"
relink "$DOT_HOME/config/rex/init.lua" "$rex_config_dir/init.lua"
relink "$DOT_HOME/config/rex/keybindings.lua" "$rex_config_dir/keybindings.lua"
relink "$DOT_HOME/config/rex/settings.lua" "$rex_config_dir/settings.lua"
if [ -f "$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex" ]; then
    relink "$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex" "$HOME/.local/bin/"
fi

if ! command -v rex >/dev/null 2>&1; then
  return
fi

rex config reload >/dev/null 2>&1 || echo "Rex: init.lua has errors, see rex config check"
rex do apply_ui_config theme="$DOT_HOME/config/rex/theme.txt" >/dev/null 2>&1 \
  || echo "Rex: app settings skipped (needs a running Rex app with Remote Control on), rerun shell/configure/rex.sh"
if [ -d "$HOME/.local/share/zsh/completion" ]; then
  rex completion zsh > "$HOME/.local/share/zsh/completion/_rex"
fi
if [ -d "$HOME/.local/share/bash-completion/completions" ]; then
  rex completion bash > "$HOME/.local/share/bash-completion/completions/rex"
fi
