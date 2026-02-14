#!/usr/bin/env bash
set -euo pipefail

PI_HOST="${PI_HOST:?set PI_HOST (e.g. 192.168.1.119)}"
PI_USER="${PI_USER:-mia}"

ODIN_URL="${ODIN_URL:-https://github.com/odin-lang/Odin/releases/download/dev-2026-02/odin-linux-arm64-dev-2026-02.tar.gz}"
ODIN_INSTALL_DIR="${ODIN_INSTALL_DIR:-/opt/odin}"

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

cleanup() {
  "${SSH_BASE[@]}" -O exit "${PI_USER}@${PI_HOST}" 2>/dev/null || true
}
trap cleanup EXIT

echo "- Opening master SSH connection..."
"${SSH_BASE[@]}" -Nf "${PI_USER}@${PI_HOST}" || true

echo "- Installing clang + odin on ${PI_USER}@${PI_HOST} ..."
"${SSH_BASE[@]}" "${PI_USER}@${PI_HOST}" bash -s -- "$ODIN_URL" "$ODIN_INSTALL_DIR" <<'EOF'
set -euo pipefail
ODIN_URL="$1"
ODIN_INSTALL_DIR="$2"

need_sudo() {
  command -v sudo >/dev/null 2>&1 || { echo "ERROR: sudo not found"; exit 1; }
}

ensure_deps() {
  need_sudo
  if ! command -v apt-get >/dev/null 2>&1; then
    echo "ERROR: this installer expects apt-get on the Pi." >&2
    exit 2
  fi

  sudo apt-get update -y
  sudo apt-get install -y clang curl ca-certificates tar
}

install_odin_arm64() {
  local arch
  arch="$(uname -m || true)"
  if [[ "$arch" != "aarch64" && "$arch" != "arm64" ]]; then
    echo "ERROR: target arch '$arch' is not arm64/aarch64; refusing to install arm64 Odin tarball." >&2
    exit 3
  fi

  need_sudo
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN

  echo "  - Downloading Odin: $ODIN_URL"
  curl -fsSL "$ODIN_URL" -o "$tmp/odin.tgz"
  tar -xzf "$tmp/odin.tgz" -C "$tmp"

  # Find the extracted Odin root that contains odin + core/
  root_dir=""
  while IFS= read -r -d '' f; do
    d="$(dirname "$f")"
    if [[ -d "$d/core" ]]; then
      root_dir="$d"
      break
    fi
    p="$(dirname "$d")"
    if [[ -d "$p/core" ]]; then
      root_dir="$p"
      break
    fi
  done < <(find "$tmp" -type f -name odin -print0)

  if [[ -z "$root_dir" ]]; then
    echo "ERROR: couldn't locate Odin root (odin + core/) in tarball." >&2
    exit 4
  fi

  echo "  - Installing to $ODIN_INSTALL_DIR"
  sudo rm -rf "$ODIN_INSTALL_DIR"
  sudo mkdir -p "$ODIN_INSTALL_DIR"
  sudo cp -a "$root_dir/." "$ODIN_INSTALL_DIR/"

  sudo mkdir -p /usr/local/bin
  sudo ln -sf "$ODIN_INSTALL_DIR/odin" /usr/local/bin/odin

  # sanity: make sure it runs
  /usr/local/bin/odin version >/dev/null
}

ensure_deps
install_odin_arm64

echo
echo "--- DONE ---"
echo "odin:   $(command -v odin)"; odin version || true
echo "clang:  $(command -v clang)"; clang --version | head -n 1 || true
EOF
