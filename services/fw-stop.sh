#!/usr/bin/env bash
set -euo pipefail

TABLE="${TABLE:-minimia_nat}"

die() { echo "ERROR: $*" >&2; exit 1; }

need_root() {
    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        die "must run as root"
    fi
}

need_root

command -v nft >/dev/null 2>&1 || die "missing required command: nft"

if nft list table ip "$TABLE" >/dev/null 2>&1; then
    nft delete table ip "$TABLE"
    echo "minimia: nftables NAT removed"
fi
