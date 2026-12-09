# Env vars:
#   TAILSCALE_AUTH_KEY   auth key — only needed for first-time registration
#   TAILSCALE_PORT       SOCKS5 proxy port (default 1055)
#   TS_DIR                state/socket/log dir (default /tmp/tailscale)

TS_DIR="${TS_DIR:-/tmp/tailscale}"

## Usage: ts_connect
##
## Start tailscaled in userspace mode (if not running) with a SOCKS5 proxy on
## localhost:$TAILSCALE_PORT, then bring the node up and print its status.
##
## The first run needs TAILSCALE_AUTH_KEY; later runs reuse the saved login.
##
##   TAILSCALE_HOSTNAME   node name (default: short host name)
ts_connect() {
    case "${1:-}" in -h|--help) fn_help ts_connect; return 0 ;; esac

    local port="${TAILSCALE_PORT:-1055}"
    local socket="$TS_DIR/ts.sock"
    local state="$TS_DIR/ts.state"
    local pidfile="$TS_DIR/tailscaled.pid"
    local log="$TS_DIR/tailscaled.log"
    local host="${TAILSCALE_HOSTNAME:-$(hostname -s 2>/dev/null || hostname)}"
    local i

    mkdir -p "$TS_DIR"

    if [ -f "$pidfile" ] && kill -0 "$(cat "$pidfile")" 2>/dev/null; then
        : # daemon already running
    else
        tailscaled --tun=userspace-networking \
            --socks5-server="localhost:$port" \
            --state="$state" \
            --socket="$socket" \
            >"$log" 2>&1 &
        echo "$!" > "$pidfile"

        i=0
        while [ ! -e "$socket" ] && [ "$i" -lt 10 ]; do
            sleep 1
            i=$((i + 1))
        done
    fi

    if [ -s "$state" ]; then
        tailscale --socket="$socket" up --hostname="$host"
    elif [ -n "${TAILSCALE_AUTH_KEY:-}" ]; then
        tailscale --socket="$socket" up --hostname="$host" --auth-key="$TAILSCALE_AUTH_KEY"
    else
        echo "No saved state in $state and TAILSCALE_AUTH_KEY is not set." >&2
        echo "First run: TAILSCALE_AUTH_KEY=tskey-auth-xxxx ts_connect" >&2
        return 1
    fi

    tailscale --socket="$socket" status
}

## Usage: ts_exit [--logout]
##
## Disconnect from the tailnet. tailscaled keeps running and the login is kept,
## so the next ts_connect needs no auth key.
##
##   --logout   log this node out, stop tailscaled and delete its saved state;
##              the next ts_connect registers a new device (auth key needed)
ts_exit() {
    local socket="$TS_DIR/ts.sock"
    local state="$TS_DIR/ts.state"
    local pidfile="$TS_DIR/tailscaled.pid"

    case "${1:-}" in -h|--help) fn_help ts_exit; return 0 ;; esac

    if [ "${1:-}" = "--logout" ]; then
        tailscale --socket="$socket" logout 2>/dev/null || true
        if [ -f "$pidfile" ] && kill -0 "$(cat "$pidfile")" 2>/dev/null; then
            kill "$(cat "$pidfile")" 2>/dev/null || true
        fi
        rm -f "$socket" "$state" "$pidfile"
    else
        tailscale --socket="$socket" down 2>/dev/null || true
    fi
}

## Usage: ts_forward [--stop] <remote_host:remote_port> [local_port] [tcp|udp]
##
## Forward localhost:<local_port> (IPv4 and IPv6) to a tailnet host through the
## SOCKS5 proxy, in the background. Needs gost and a running ts_connect.
##
##   local_port   local port to listen on (default: remote_port)
##   protocol     tcp (default) or udp
##   --stop       stop that forward; without a target, stop every forward
##
## Examples:
##   ts_forward my-lab.example.ts.net:3389 13389
##   ts_forward --stop my-lab.example.ts.net:3389 13389
##   ts_forward --stop
ts_forward() {
    local port="${TAILSCALE_PORT:-1055}"
    local stop=0 target="" local_port="" protocol="tcp"
    local remote_host remote_port pidfile log arg n=0

    for arg in "$@"; do
        case "$arg" in
            -h|--help) fn_help ts_forward; return 0 ;;
            --stop) stop=1 ;;
            *)
                n=$((n + 1))
                case "$n" in
                    1) target="$arg" ;;
                    2) local_port="$arg" ;;
                    3) protocol="$arg" ;;
                    *) fn_help ts_forward >&2; return 1 ;;
                esac
                ;;
        esac
    done

    if [ "$stop" = 1 ] && [ -z "$target" ]; then
        for pidfile in $(find "$TS_DIR" -maxdepth 1 -name 'forward-*.pid' 2>/dev/null); do
            kill "$(cat "$pidfile")" 2>/dev/null || true
            rm -f "$pidfile"
            echo "Stopped $(basename "$pidfile" .pid)"
        done
        return 0
    fi

    remote_host="${target%:*}"
    remote_port="${target##*:}"
    local_port="${local_port:-$remote_port}"
    protocol="$(printf '%s' "$protocol" | tr '[:upper:]' '[:lower:]')"

    if [ -z "$target" ] || [ "$remote_host" = "$target" ] || [ -z "$remote_host" ] || [ -z "$remote_port" ]; then
        fn_help ts_forward >&2
        return 1
    fi

    case "$protocol" in
        tcp|udp) ;;
        *)
            echo "Unsupported protocol '$protocol', use tcp or udp." >&2
            return 1
            ;;
    esac

    pidfile="$TS_DIR/forward-$protocol-$local_port.pid"
    log="$TS_DIR/forward-$protocol-$local_port.log"

    if [ "$stop" = 1 ]; then
        if [ -f "$pidfile" ] && kill -0 "$(cat "$pidfile")" 2>/dev/null; then
            kill "$(cat "$pidfile")"
            echo "Stopped $protocol localhost:$local_port"
        else
            echo "No $protocol forward on localhost:$local_port" >&2
        fi
        rm -f "$pidfile"
        return 0
    fi

    if [ -f "$pidfile" ] && kill -0 "$(cat "$pidfile")" 2>/dev/null; then
        echo "Already forwarding $protocol localhost:$local_port" >&2
        echo "Stop it first: ts_forward --stop $target $local_port $protocol" >&2
        return 1
    fi

    mkdir -p "$TS_DIR"
    gost -L "$protocol://127.0.0.1:$local_port/$remote_host:$remote_port" \
        -L "$protocol://[::1]:$local_port/$remote_host:$remote_port" \
        -F "socks5://127.0.0.1:$port" \
        >"$log" 2>&1 &
    echo "$!" > "$pidfile"

    sleep 1
    if ! kill -0 "$(cat "$pidfile")" 2>/dev/null; then
        echo "gost failed to start, see $log:" >&2
        tail -n 5 "$log" >&2
        rm -f "$pidfile"
        return 1
    fi

    echo "Forwarding $protocol localhost:$local_port -> $remote_host:$remote_port (log: $log)"
}

## Usage: ts_ssh [ssh options] [user@]host [command]
##
## Run ssh to a tailnet host through the SOCKS5 proxy. Every argument goes to ssh.
ts_ssh() {
    local port="${TAILSCALE_PORT:-1055}"

    case "${1:-}" in -h|--help) fn_help ts_ssh; return 0 ;; esac

    ssh -o ProxyCommand="nc -X 5 -x localhost:$port %h %p" "$@"
}