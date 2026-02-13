#!/usr/bin/env bash
set -euo pipefail

TABLE="${TABLE:-minimia_nat}"

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "ERROR: must run as root" >&2
  exit 1
fi

if nft list table ip "$TABLE" >/dev/null 2>&1; then
  nft delete table ip "$TABLE"
fi

echo "minimia: nftables NAT removed"
