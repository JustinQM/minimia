#!/usr/bin/env bash
set -euo pipefail

PI_HOST="${PI_HOST:?set PI_HOST (e.g. 192.168.1.119)}"
PI_USER="${PI_USER:-mia}"

LOCAL_DIR="${LOCAL_DIR:-$(pwd)}"
REMOTE_DIR="${REMOTE_DIR:-/home/${PI_USER}/dev/$(basename "$LOCAL_DIR")}"

# SSH multiplexing: type password once, then rsync + ssh reuse the same connection.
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

echo "==> Opening master SSH connection (may prompt once)..."
# -Nf keeps a background master connection alive for ControlPersist duration
"${SSH_BASE[@]}" -Nf "${PI_USER}@${PI_HOST}" || true

echo "==> Syncing to ${PI_USER}@${PI_HOST}:${REMOTE_DIR}"
rsync -av --delete \
  --exclude '.git/' \
  --exclude 'build/' \
  --exclude '.cache/' \
  -e "$(printf "%q " "${SSH_BASE[@]}")" \
  "${LOCAL_DIR}/" \
  "${PI_USER}@${PI_HOST}:${REMOTE_DIR}/"

echo "==> Building + running on Pi (stdout+stderr)"
"${SSH_BASE[@]}" "${PI_USER}@${PI_HOST}" bash -s -- "$REMOTE_DIR" <<'EOF'
set -euo pipefail
REMOTE_DIR="$1"
cd "$REMOTE_DIR"

# -o:<mode> is optimization mode; -out:<file> sets output executable name.
# Default optimization is -o:minimal, so you can omit it; leaving it explicit is fine.
odin build . -o:minimal -out:minimiad

echo
echo "--- RUN ---"
./minimiad 2>&1
EOF

# Optional: close the master connection right away (otherwise it persists for 10m)
"${SSH_BASE[@]}" -O exit "${PI_USER}@${PI_HOST}" 2>/dev/null || true
