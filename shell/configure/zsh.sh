#!/usr/bin/env zsh

if [ -z "$ZSH_VERSION" ]; then
    return
fi

: "${DOT_HOME:=$(dirname "$(dirname "$(dirname "$(printf '%s\n' "$0" | sed "s|^[^/]|$PWD/&|")")")")}"
. "$DOT_HOME/shell/functions.std.sh"

rc_file="$HOME/.zshrc"
relink "$DOT_HOME/zsh/profile.zsh" "$HOME/.zprofile"
relink "$DOT_HOME/zsh/rc.zsh" "$rc_file"
if ! grep -Fxq '# Added by dotfiles bootstrapper' "$HOME/.zshenv"; then
    cat >> "$HOME/.zshenv" <<EOF

# Added by dotfiles bootstrapper
export DOT_HOME="$DOT_HOME"
export ZSH_EXT="\$DOT_HOME/zsh"
EOF
fi

if [[ ! -f "${XDG_DATA_HOME:-$HOME/.local/share}/zap/zap.zsh" ]]; then
    echo "⬇️  Installing zap-zsh..."
    zsh <(curl -s https://raw.githubusercontent.com/zap-zsh/zap/master/install.zsh) --branch release-v1
    echo "✅ zap-zsh installed"
fi

source "$rc_file"
echo "Configuring zsh"
[ -f "${ZDOTDIR:-$HOME}/.zcompdump" ] && rm -f "${ZDOTDIR:-$HOME}/.zcompdump"
completion_dir="$HOME/.local/share/zsh/completion"
mkdir -p "$completion_dir"
mise completion zsh > "$completion_dir/_mise"
for file in "$DOT_HOME"/zsh/completion/*; do
  [ -f "$file" ] && relink "$file" "$completion_dir/${file##*/}"
done
