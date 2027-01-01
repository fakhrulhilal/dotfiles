# Prints the directory of the script that calls it, even when that script is dot-sourced. POSIX has no variable for
# this: bash and zsh expose it (inside eval so dash can still parse this file), while dash only holds the script open
# as its newest file descriptor (10 and up).
get_script_dir() {
  local file
  if [ -n "$BASH_VERSION" ]; then
    eval 'file=${BASH_SOURCE[1]}'
  elif [ -n "$ZSH_VERSION" ]; then
    eval 'file=${funcfiletrace[2]%:*}'
  elif [ -d "/proc/$$/fd" ]; then
    file=$(ls -l "/proc/$$/fd" 2>/dev/null | sed -n 's|.* \([0-9][0-9]*\) -> \(/.*\)$|\1 \2|p' \
      | awk '$1 >= 10' | sort -n | tail -1 | cut -d' ' -f2-)
  else
    file=$(lsof -a -p $$ -d 10-99 -Ffn 2>/dev/null \
      | awk '/^f/ { fd = substr($0, 2) } /^n\// { print fd, substr($0, 2) }' | sort -n | tail -1 | cut -d' ' -f2-)
  fi
  (cd "$(dirname "${file:-$0}")" && pwd)
}

script_dir="$(get_script_dir)"
. "$script_dir/functions.std.sh"

urlencode() {
    printf '%s' "$1" | awk '
    BEGIN {
        for (i = 0; i <= 255; i++) ord[sprintf("%c", i)] = i
        safe = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.~_-"
        for (i = 1; i <= length(safe); i++) is_safe[substr(safe, i, 1)] = 1
    }
    {
        out = ""
        for (i = 1; i <= length($0); i++) {
            c = substr($0, i, 1)
            if (c in is_safe)
                out = out c
            else
                out = out sprintf("%%%02X", ord[c])
        }
        print out
    }'
}

build_url() {
    # parameter name, e.g. "kafka"
    name_uc=$(printf "%s" "$1" | tr '[:lower:]' '[:upper:]')

    # resolve env vars
    eval scheme="\${${name_uc}_SCHEME:-$1}"
    eval host="\${${name_uc}_HOST}"
    eval port="\${${name_uc}_PORT}"
    eval username="\${${name_uc}_USERNAME}"
    eval password="\${${name_uc}_PASSWORD}"
    eval namespace="\${${name_uc}_NAMESPACE}"

    # base64 encode only when present
    # build auth segment
    auth=""
    if [ -n "$username" ] && [ -n "$password" ]; then
      auth="$(urlencode "$username"):$(urlencode "$password")@"
    elif [ -n "$username" ]; then
      auth="$(urlencode "$username")@"
    elif [ -n "$password" ]; then
      auth="$(urlencode ":$password")@"
    fi

    # build host:port
    hostport="$host"
    [ -n "$port" ] && hostport="${host}:${port}"

    # build namespace
    ns=""
    [ -n "$namespace" ] && ns="/${namespace}"

    # final URL
    printf "%s://%s%s%s\n" "$scheme" "$auth" "$hostport" "$ns"
}

_dc_compose() {
  local file="${COMPOSE_FILE:-$DEFAULT_COMPOSE_FILE}"
  local dir
  dir="$(dirname "$file")"
  docker compose -f "$file" --project-directory "${PROJECT_DIR:-$dir}" --env-file "${ENV_FILE:-$dir/.env}" "$@"
}

dc () {
  if [ "$1" = "rebuild" ] && [ -n "$2" ]; then
    local service="$2"
    local image="$3"
    if [ -z "$image" ]; then
      image=$(_dc_compose config | yq ".services[\"${service}\"].image")
    fi
    _dc_compose stop "$service"
    _dc_compose rm "$service" -f
    docker rmi "$image" -f
    _dc_compose build "$service" --no-cache
  else
    _dc_compose "$@"
  fi
}

project_run() {
    if [ $# -lt 1 ]; then
        echo "Usage: project_run <project.csproj> [env_file1] [env_file2] ..."
        return 1
    fi

    local csproj_file="$1"
    shift

    # Check if .csproj file exists
    if [ ! -f "$csproj_file" ]; then
        echo "Error: Project file '$csproj_file' not found"
        return 1
    fi

    # Source each env file
    for env_file in "$@"; do
        if [ -f "$env_file" ]; then
            echo "Sourcing $env_file..."
            set -a  # automatically export all variables
            source "$env_file"
            set +a
        else
            echo "Warning: Environment file '$env_file' not found, skipping..."
        fi
    done

    # Run the dotnet project
    echo "Running dotnet project: $csproj_file"
    dotnet run --project "$csproj_file"
}

_parse_checksum() {
  local checksum="$1"
  # format: md5:abc123, sha1:abc123, sha256:abc123
  local algo="${checksum%%:*}"
  local hash="${checksum##*:}"
  echo "$algo $hash"
}

_validate_checksum() {
  local file="$1"
  local checksum="$2"

  local algo hash
  read -r algo hash <<EOF
$(_parse_checksum "$checksum")
EOF

  local actual
  case "$algo" in
    md5)    actual=$(md5 -q "$file") ;;
    sha1)   actual=$(shasum -a 1 "$file" | awk '{print $1}') ;;
    sha256) actual=$(shasum -a 256 "$file" | awk '{print $1}') ;;
    *)
      echo "⚠️  Unknown checksum algorithm: $algo, skipping validation"
      return 0
      ;;
  esac

  if [ "$actual" = "$hash" ]; then
    echo "✅ Checksum valid ($algo)"
    return 0
  else
    echo "❌ Checksum mismatch ($algo)"
    echo "   expected: $hash"
    echo "   actual:   $actual"
    return 1
  fi
}

. "$script_dir/functions.download.sh"
. "$script_dir/functions.github.sh"
. "$script_dir/functions.tailscale.sh"
. "$script_dir/functions.net.sh"
. "$script_dir/functions.security.sh"
. "$script_dir/functions.macos.sh"
unset script_dir
