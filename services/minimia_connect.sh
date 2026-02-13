#!/usr/bin/env bash
set -euo pipefail

STAGE_FILE="${STAGE_FILE:-/run/minimia-stage}"

set_stage() {
    printf "%s\n" "$1" >"$STAGE_FILE"
}

die() {
    echo "ERROR: $*" >&2
    printf "error: %s\n" "$*" >"$STAGE_FILE"
    exit 1
}

main() {
    /usr/bin/minimia/tailscale_login.sh || die "tailscale login failed"

    set_stage "applying_firewall"
    /usr/bin/minimia/fw-start.sh || die "fw-start failed"

    set_stage "ready"
}

main "$@"
