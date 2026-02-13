#!/usr/bin/env bash
set -euo pipefail

PI_HOST="${PI_HOST:?set PI_HOST (e.g. 192.168.1.119)}"
PI_USER="${PI_USER:-mia}"

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LOCAL_MINIMIAD="${LOCAL_MINIMIAD:-$REPO_ROOT/minimiad}"
LOCAL_SERVICES="${LOCAL_SERVICES:-$REPO_ROOT/services}"

REMOTE_DIR="${REMOTE_DIR:-/home/${PI_USER}/dev/minimia}"
REMOTE_MINIMIAD="${REMOTE_MINIMIAD:-$REMOTE_DIR/minimiad}"
REMOTE_SERVICES="${REMOTE_SERVICES:-$REMOTE_DIR/services}"

CONTROL_DIR="${CONTROL_DIR:-$HOME/.ssh/cm}"
mkdir -p "$CONTROL_DIR"
CONTROL_PATH="${CONTROL_PATH:-$CONTROL_DIR/%r@%h:%p}"

SSH_BASE=(
    ssh
    -o StrictHostKeyChecking=accept-new
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=3
    -o ControlMaster=auto
    -o ControlPersist=10m
    -o ControlPath="$CONTROL_PATH"
)

die() { echo "ERROR: $*" >&2; exit 1; }

[[ -d "$LOCAL_MINIMIAD" ]] || die "missing: $LOCAL_MINIMIAD"
[[ -d "$LOCAL_SERVICES" ]] || die "missing: $LOCAL_SERVICES"

echo "- Opening master SSH connection..."
"${SSH_BASE[@]}" -Nf "${PI_USER}@${PI_HOST}" || true

echo "- Ensuring remote build dir exists: ${REMOTE_DIR}"
"${SSH_BASE[@]}" "${PI_USER}@${PI_HOST}" bash -s -- "$REMOTE_DIR" <<'EOF'
set -euo pipefail
REMOTE_DIR="$1"
mkdir -p "$REMOTE_DIR"
EOF

echo "- Syncing minimiad/ -> ${PI_USER}@${PI_HOST}:${REMOTE_MINIMIAD}"
rsync -av --delete \
    --exclude '.git/' \
    --exclude 'build/' \
    --exclude '.cache/' \
    -e "$(printf "%q " "${SSH_BASE[@]}")" \
    "${LOCAL_MINIMIAD}/" \
    "${PI_USER}@${PI_HOST}:${REMOTE_MINIMIAD}/"

echo "- Syncing services/ -> ${PI_USER}@${PI_HOST}:${REMOTE_SERVICES}"
rsync -av --delete \
    --exclude '.git/' \
    --exclude 'build/' \
    --exclude '.cache/' \
    -e "$(printf "%q " "${SSH_BASE[@]}")" \
    "${LOCAL_SERVICES}/" \
    "${PI_USER}@${PI_HOST}:${REMOTE_SERVICES}/"

echo "- Building + installing on pi..."
"${SSH_BASE[@]}" "${PI_USER}@${PI_HOST}" bash -s -- "$REMOTE_DIR" <<'EOF'
set -euo pipefail

REMOTE_DIR="$1"

SUDO="sudo"
if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    SUDO=""
fi

die() { echo "ERROR: $*" >&2; exit 1; }

need() {
    command -v "$1" >/dev/null 2>&1 || die "missing command: $1"
}

need odin
need install
need systemctl
if [[ -n "$SUDO" ]]; then
    need sudo
fi

SRC_MINIMIAD="$REMOTE_DIR/minimiad"
SRC_SERVICES="$REMOTE_DIR/services"

[[ -d "$SRC_MINIMIAD" ]] || die "missing dir: $SRC_MINIMIAD"
[[ -d "$SRC_SERVICES" ]] || die "missing dir: $SRC_SERVICES"

cd "$SRC_MINIMIAD"
odin build . -o:minimal -out:minimiad

INSTALL_DIR="/usr/bin/minimia"
SYSTEMD_DIR="/etc/systemd/system"

$SUDO systemctl stop minimia_connect.service >/dev/null 2>&1 || true
$SUDO systemctl stop minimia.service >/dev/null 2>&1 || true

$SUDO install -D -m 0755 "$SRC_MINIMIAD/minimiad" "$INSTALL_DIR/minimiad"

$SUDO install -D -m 0755 "$SRC_SERVICES/fw-start.sh"        "$INSTALL_DIR/fw-start.sh"
$SUDO install -D -m 0755 "$SRC_SERVICES/fw-stop.sh"         "$INSTALL_DIR/fw-stop.sh"
$SUDO install -D -m 0755 "$SRC_SERVICES/tailscale_login.sh" "$INSTALL_DIR/tailscale_login.sh"
$SUDO install -D -m 0755 "$SRC_SERVICES/minimia_connect.sh" "$INSTALL_DIR/minimia_connect.sh"

$SUDO install -D -m 0644 "$SRC_SERVICES/mia_ip.txt"         "$INSTALL_DIR/mia_ip.txt"
$SUDO install -D -m 0644 "$SRC_SERVICES/mia_ports.txt"      "$INSTALL_DIR/mia_ports.txt"

$SUDO install -D -m 0644 "$SRC_SERVICES/minimia.service"         "$SYSTEMD_DIR/minimia.service"
$SUDO install -D -m 0644 "$SRC_SERVICES/minimia_connect.service" "$SYSTEMD_DIR/minimia_connect.service"

$SUDO systemctl daemon-reload
$SUDO systemctl enable minimia.service minimia_connect.service >/dev/null 2>&1 || true

$SUDO systemctl restart minimia.service
$SUDO systemctl restart --no-block minimia_connect.service >/dev/null 2>&1 || true

echo
echo "--- STATUS ---"
$SUDO systemctl --no-pager --full status minimia.service || true
echo
$SUDO systemctl --no-pager --full status minimia_connect.service || true
EOF

"${SSH_BASE[@]}" -O exit "${PI_USER}@${PI_HOST}" 2>/dev/null || true
