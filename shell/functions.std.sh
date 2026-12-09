encode_b64() {
    printf "%s" "$1" | base64
}

set_export_variable() {
    var_name=$1
    var_value=$2
    shell_config=$3

    tmp_file="$shell_config.tmp"

    if [ -f "$shell_config" ]; then
        if grep -q "^export $var_name=" "$shell_config"; then
            # POSIX-safe in-place edit
            sed "s|^export $var_name=.*|export $var_name=\"$var_value\"|" \
                "$shell_config" > "$tmp_file" &&
            mv "$tmp_file" "$shell_config"
        else
            printf 'export %s="%s"\n' "$var_name" "$var_value" >> "$shell_config"
        fi
    else
        printf 'export %s="%s"\n' "$var_name" "$var_value" > "$shell_config"
    fi
}

relink() {
    local source="$1"
    local target="$2"

    if [ -f "$target" ] && [ "$(realpath "$source")" = "$(realpath "$target")" ]; then
        return
    fi

    if [ -f "$target" ]; then
        mv "$target" "${target}.bak"
    fi
    ln -sf "$source" "$target"
}

alias uuid='uuidgen | tr "[:upper:]" "[:lower:]"'

## Usage: fn_help <function>
##
## Print the "##" comment block written right above <function> in $DOT_HOME/shell/*.sh.
fn_help() {
    awk -v fn="$1" '
        /^##( |$)/ { doc = doc substr($0, 4) "\n"; next }
        $0 ~ "^" fn "\\(\\)" { printf "%s", doc; found = 1; exit }
        { doc = "" }
        END { exit !found }
    ' "$DOT_HOME"/shell/*.sh && return 0

    echo "No help for $1" >&2
    return 1
}