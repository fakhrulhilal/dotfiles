# Env vars:
#   PROXY_PORT   local SOCKS5 port (default 1080)
#   PROXY_DIR    directory holding the SSH control socket (default /tmp/proxy-<user>)

PROXY_DIR="${PROXY_DIR:-/tmp/proxy-$(id -un)}"

# ssh needs a host argument, but the control socket decides the connection
_proxy_running() {
  [ -S "$PROXY_DIR/tunnel.sock" ] && ssh -S "$PROXY_DIR/tunnel.sock" -O check _ >/dev/null 2>&1
}

## Usage: proxy_start --server [user@]host [--port 1080] [--ssh-port 22]
##
## Open a SOCKS5 proxy on 127.0.0.1:<port> through an SSH tunnel to <host>, in the
## background. SSH moves to the background only after login, so a password can be typed.
##
##   --server     SSH server, optionally with user
##   --port       local SOCKS5 port (default: $PROXY_PORT or 1080)
##   --ssh-port   SSH port of the server (default: from ssh config)
proxy_start() {
  local server="" port="${PROXY_PORT:-1080}" ssh_port="" socket="$PROXY_DIR/tunnel.sock"

  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) fn_help proxy_start; return 0 ;;
      --server|--port|--ssh-port)
        if [ "$#" -lt 2 ] || [ -z "$2" ]; then
          echo "$1 needs a value" >&2
          return 1
        fi
        case "$1" in
          --server) server="$2" ;;
          --port) port="$2" ;;
          --ssh-port) ssh_port="$2" ;;
        esac
        shift 2
        ;;
      *)
        echo "Unknown option: $1" >&2
        fn_help proxy_start >&2
        return 1
        ;;
    esac
  done

  case "$server" in
    ''|-*) fn_help proxy_start >&2; return 1 ;;
  esac

  case "$port" in
    ''|*[!0-9]*) echo "Invalid port: $port" >&2; return 1 ;;
  esac
  if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
    echo "Invalid port: $port" >&2
    return 1
  fi

  if _proxy_running; then
    echo "Proxy already running, stop it first: proxy_stop" >&2
    return 1
  fi

  mkdir -p "$PROXY_DIR" && chmod 700 "$PROXY_DIR" || return 1
  rm -f "$socket"

  set -- -M -S "$socket" -f -N -D "127.0.0.1:$port" \
    -o ExitOnForwardFailure=yes \
    -o ConnectTimeout=10 \
    -o ServerAliveInterval=30 \
    -o ServerAliveCountMax=3
  [ -n "$ssh_port" ] && set -- "$@" -p "$ssh_port"

  if ! ssh "$@" "$server"; then
    echo "Failed to connect to $server" >&2
    return 1
  fi

  echo "$port" > "$PROXY_DIR/port"
  echo "Proxy running: socks5://127.0.0.1:$port (socket: $socket)"
}

## Usage: proxy_stop
##
## Close the SSH tunnel opened by proxy_start.
proxy_stop() {
  local socket="$PROXY_DIR/tunnel.sock"

  case "${1:-}" in -h|--help) fn_help proxy_stop; return 0 ;; esac

  if _proxy_running; then
    ssh -S "$socket" -O exit _ >/dev/null 2>&1
    echo "Proxy stopped"
  else
    echo "Proxy not running"
  fi
  rm -f "$socket" "$PROXY_DIR/port"
}

## Usage: proxy_status
##
## Tell whether the SSH tunnel is running, then show the public IP seen through it
## (ifconfig.me). Returns 1 when the tunnel is down or the test call fails.
proxy_status() {
  local port ip

  case "${1:-}" in -h|--help) fn_help proxy_status; return 0 ;; esac

  if ! _proxy_running; then
    echo "Proxy not running"
    return 1
  fi

  port="$(cat "$PROXY_DIR/port" 2>/dev/null)"
  port="${port:-${PROXY_PORT:-1080}}"
  echo "Proxy running: socks5://127.0.0.1:$port (socket: $PROXY_DIR/tunnel.sock)"

  if ! ip="$(curl -fsS --max-time 10 --socks5-hostname "127.0.0.1:$port" https://ifconfig.me)"; then
    echo "Test call to ifconfig.me through the proxy failed" >&2
    return 1
  fi

  echo "Public IP: $ip"
}