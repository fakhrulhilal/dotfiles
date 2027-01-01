#!/usr/bin/env bash

if [ -z "$BASH_VERSION" ]; then
    return
fi

: "${DOT_HOME:=$(dirname "$(dirname "$(dirname "$(printf '%s\n' "$0" | sed "s|^[^/]|$PWD/&|")")")")}"
. "$DOT_HOME/shell/functions.std.sh"

rc_file="$HOME/.bashrc"
relink "$DOT_HOME/bash/profile.sh" "$HOME/.bash_profile"
relink "$DOT_HOME/bash/rc.sh" "$rc_file"
if ! grep -Fxq '# Added by dotfiles bootstrapper' "$HOME/.env"; then
    cat >> "$HOME/.env" <<EOF

# Added by dotfiles bootstrapper
export DOT_HOME="$DOT_HOME"
export BASH_EXT="\$DOT_HOME/bash"
EOF

source "$rc_file"
completion_dir="$HOME/.local/share/bash-completion/completions"
mkdir -p "$completion_dir"
mise completion bash > "$completion_dir/mise"
for file in "$DOT_HOME"/bash/completion/*; do
  [ -f "$file" ] && relink "$file" "$completion_dir/${file##*/}"
done
