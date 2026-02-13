#!/usr/bin/env bash
set -euo pipefail

TABLE="${TABLE:-minimia_nat}"
LOGIN_CHAIN="${LOGIN_CHAIN:-prerouting_login}"
LOGIN_CHAIN_PRIO="${LOGIN_CHAIN_PRIO:--110}"

REDIRECT_PUBLIC_PORT="${REDIRECT_PUBLIC_PORT:-80}"
REDIRECT_LOCAL_PORT="${REDIRECT_LOCAL_PORT:-8080}"
REDIRECT_BIND="${REDIRECT_BIND:-0.0.0.0}"

STAGE_FILE="${STAGE_FILE:-/run/minimia-stage}"

REDIRECT_PID=""

die() {
    echo "ERROR: $*" >&2
    printf "error: %s\n" "$*" >"$STAGE_FILE"
    exit 1
}

need_root() {
    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        die "must run as root"
    fi
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"
}

set_stage() {
    printf "%s\n" "$1" >"$STAGE_FILE"
}

ensure_tailscaled() {
    if command -v systemctl >/dev/null 2>&1; then
        systemctl start tailscaled.service >/dev/null 2>&1 || true
    fi
}

backend_state() {
    local js st out
    js="$(tailscale status --json 2>/dev/null || true)"
    if [[ -n "$js" ]]; then
        st="$(printf "%s" "$js" | tr -d '\n' | sed -n 's/.*"BackendState"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
        if [[ -n "${st:-}" ]]; then
            echo "$st"
            return 0
        fi
    fi

    out="$(tailscale status 2>&1 || true)"
    if echo "$out" | grep -qi 'logged out'; then
        echo "NeedsLogin"
    elif echo "$out" | grep -qi 'stopped'; then
        echo "Stopped"
    else
        echo "Running"
    fi
}

enable_login_redirect_nft() {
    nft list table ip "$TABLE" >/dev/null 2>&1 || nft add table ip "$TABLE"

    if ! nft list chain ip "$TABLE" "$LOGIN_CHAIN" >/dev/null 2>&1; then
        nft add chain ip "$TABLE" "$LOGIN_CHAIN" "{ type nat hook prerouting priority $LOGIN_CHAIN_PRIO; policy accept; }"
    fi

    nft flush chain ip "$TABLE" "$LOGIN_CHAIN"
    nft add rule ip "$TABLE" "$LOGIN_CHAIN" tcp dport "$REDIRECT_PUBLIC_PORT" redirect to ":$REDIRECT_LOCAL_PORT"
}

disable_login_redirect_nft() {
    if nft list chain ip "$TABLE" "$LOGIN_CHAIN" >/dev/null 2>&1; then
        nft flush chain ip "$TABLE" "$LOGIN_CHAIN" || true
        nft delete chain ip "$TABLE" "$LOGIN_CHAIN" || true
    fi
}

start_redirect_server() {
    local url="$1"

    python3 -u - "$url" "$REDIRECT_BIND" "$REDIRECT_LOCAL_PORT" >/dev/null 2>&1 <<'PY' &
import sys
from http.server import BaseHTTPRequestHandler
from socketserver import ThreadingTCPServer

url = sys.argv[1]
bind = sys.argv[2]
port = int(sys.argv[3])

class Handler(BaseHTTPRequestHandler):
    def _go(self):
        self.send_response(302)
        self.send_header("Location", url)
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
    def do_GET(self): self._go()
    def do_HEAD(self): self._go()
    def do_POST(self): self._go()
    def log_message(self, *args, **kwargs): pass

ThreadingTCPServer.allow_reuse_address = True
with ThreadingTCPServer((bind, port), Handler) as httpd:
    httpd.serve_forever()
PY

    REDIRECT_PID="$!"
}

stop_redirect_server() {
    if [[ -n "${REDIRECT_PID:-}" ]]; then
        if kill -0 "$REDIRECT_PID" 2>/dev/null; then
            kill "$REDIRECT_PID" 2>/dev/null || true
        fi
        REDIRECT_PID=""
    fi
}

login_flow_if_needed() {
    set_stage "tailscale_check"

    local st
    st="$(backend_state)"
    if [[ "$st" != "NeedsLogin" ]]; then
        return 0
    fi

    set_stage "tailscale_needs_login"

    enable_login_redirect_nft
    set_stage "tailscale_login_waiting"

    local url=""
    coproc TSLOGIN { stdbuf -oL -eL tailscale login 2>&1; }
    local login_pid="$TSLOGIN_PID"

    while IFS= read -r line <&"${TSLOGIN[0]}"; do
        if [[ -z "$url" && "$line" =~ (https://login\.tailscale\.com/a/[[:alnum:]]+) ]]; then
            url="${BASH_REMATCH[1]}"
            start_redirect_server "$url"
        fi
    done

    wait "$login_pid" || true

    stop_redirect_server || true
    disable_login_redirect_nft || true

    [[ -n "$url" ]] || die "tailscale login finished but no auth URL detected"

    local st2
    st2="$(backend_state)"
    [[ "$st2" != "NeedsLogin" ]] || die "tailscale still needs login (BackendState=$st2)"
}

cleanup() {
    stop_redirect_server || true
    disable_login_redirect_nft || true
}

main() {
    need_root
    need_cmd nft
    need_cmd tailscale
    need_cmd python3

    ensure_tailscaled
    login_flow_if_needed
}

trap cleanup EXIT
main "$@"
