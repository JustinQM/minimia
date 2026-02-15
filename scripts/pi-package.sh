#!/usr/bin/env bash
set -euo pipefail

PI_HOST="${PI_HOST:?set PI_HOST (e.g. 192.168.1.119)}"
PI_USER="${PI_USER:-mia}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

REMOTE_ROOT="${REMOTE_ROOT:-/home/${PI_USER}/dev/minimia}"
REMOTE_MINIMIAD="${REMOTE_ROOT}/minimiad"

RELEASE_DIR="${RELEASE_DIR:-${ROOT_DIR}/release}"
RELEASE_MINIMIA_DIR="${RELEASE_DIR}/minimia"
RELEASE_CLOUDINIT_DIR="${RELEASE_DIR}/cloud-init"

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

echo "- Opening master SSH connection..."
"${SSH_BASE[@]}" -Nf "${PI_USER}@${PI_HOST}" || true

echo "- Ensuring remote build dir exists: ${REMOTE_MINIMIAD}"
"${SSH_BASE[@]}" "${PI_USER}@${PI_HOST}" bash -s -- "$REMOTE_MINIMIAD" <<'EOF'
set -euo pipefail
mkdir -p "$1"
EOF
echo "- Syncing minimiad/ -> ${PI_USER}@${PI_HOST}:${REMOTE_MINIMIAD}"
rsync -av --delete \
    --exclude '.git/' \
    --exclude 'build/' \
    --exclude '.cache/' \
    -e "$(printf "%q " "${SSH_BASE[@]}")" \
    "${ROOT_DIR}/minimiad/" \
    "${PI_USER}@${PI_HOST}:${REMOTE_MINIMIAD}/"

echo "- Building on pi..."
"${SSH_BASE[@]}" "${PI_USER}@${PI_HOST}" bash -s -- "$REMOTE_MINIMIAD" <<'EOF'
set -euo pipefail
REMOTE_MINIMIAD="$1"
cd "$REMOTE_MINIMIAD"
odin build . -o:minimal -out:minimiad
EOF

echo "- Preparing release dirs..."
mkdir -p "$RELEASE_MINIMIA_DIR" "$RELEASE_CLOUDINIT_DIR"

echo "- Copying services/ -> release/minimia/"
rsync -av --delete \
    "${ROOT_DIR}/services/" \
    "${RELEASE_MINIMIA_DIR}/"

echo "- Copying ARM binary back -> release/minimia/minimiad"
rsync -av \
    -e "$(printf "%q " "${SSH_BASE[@]}")" \
    "${PI_USER}@${PI_HOST}:${REMOTE_MINIMIAD}/minimiad" \
    "${RELEASE_MINIMIA_DIR}/minimiad"

chmod 0755 "${RELEASE_MINIMIA_DIR}/minimiad" || true

if compgen -G "${RELEASE_MINIMIA_DIR}/*.sh" >/dev/null; then
    chmod 0755 "${RELEASE_MINIMIA_DIR}"/*.sh || true
fi

echo "- Copying cloud-init/ -> release/cloud-init/"
rsync -av --delete \
    "${ROOT_DIR}/cloud-init/" \
    "${RELEASE_CLOUDINIT_DIR}/"

if [[ -f "${ROOT_DIR}/install.sh" ]]; then
    echo "- Copying install.sh -> release/install.sh"
    install -D -m 0755 "${ROOT_DIR}/install.sh" "${RELEASE_DIR}/install.sh"
fi

if [[ -f "${ROOT_DIR}/misc/bashrc" ]]; then
    echo "- Copying bashrc -> release/.bashrc"
    rsync -av --delete \
        "${ROOT_DIR}/misc/bashrc" \
        "$RELEASE_DIR"/.bashrc
fi

echo "- Sanity check: release binary present and executable"
test -f "${RELEASE_MINIMIA_DIR}/minimiad" || { echo "ERROR: ${RELEASE_MINIMIA_DIR}/minimiad missing"; exit 1; }
test -x "${RELEASE_MINIMIA_DIR}/minimiad" || { echo "ERROR: ${RELEASE_MINIMIA_DIR}/minimiad not executable"; exit 1; }
file "${RELEASE_MINIMIA_DIR}/minimiad" || true
ls -l "${RELEASE_MINIMIA_DIR}/minimiad"

echo "- Done."
echo "  Release: ${RELEASE_DIR}"
echo "  Contents:"
echo "    ${RELEASE_MINIMIA_DIR}"
echo "    ${RELEASE_CLOUDINIT_DIR}"

"${SSH_BASE[@]}" -O exit "${PI_USER}@${PI_HOST}" 2>/dev/null || true
