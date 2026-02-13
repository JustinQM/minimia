#!/usr/bin/env bash
set -euo pipefail

TS_IF="${TS_IF:-tailscale0}"
HOST_FILE="${HOST_FILE:-/usr/bin/minimia/mia_ip.txt}"
PORTS_FILE="${PORTS_FILE:-/usr/bin/minimia/mia_ports.txt}"
TABLE="${TABLE:-minimia_nat}"

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "ERROR: must run as root" >&2
  exit 1
fi

if [[ ! -r "$HOST_FILE" ]]; then
  echo "ERROR: host file not readable: $HOST_FILE" >&2
  exit 1
fi

MIA_TS_IP="$(head -n1 "$HOST_FILE" | tr -d ' \t\r\n')"
if [[ -z "$MIA_TS_IP" ]]; then
  echo "ERROR: empty tailscale IP in $HOST_FILE" >&2
  exit 1
fi

if [[ ! -r "$PORTS_FILE" ]]; then
  echo "ERROR: ports file not readable: $PORTS_FILE" >&2
  exit 1
fi

# --- Ensure IPv4 forwarding is enabled (runtime) ---
IPF="$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || echo 0)"
if [[ "$IPF" != "1" ]]; then
  sysctl -w net.ipv4.ip_forward=1 >/dev/null
fi

# --- Parse ports file into TCP/UDP unique sets ---
declare -A TCP=()
declare -A UDP=()

while IFS= read -r line; do
  # strip comments
  line="${line%%#*}"
  # trim whitespace
  line="$(echo "$line" | xargs || true)"
  [[ -z "$line" ]] && continue

  proto="$(echo "$line" | awk '{print tolower($1)}')"
  port="$(echo "$line" | awk '{print $2}')"

  if [[ -z "${proto:-}" || -z "${port:-}" ]]; then
    echo "ERROR: invalid line in $PORTS_FILE: '$line' (expected: tcp|udp|both <port>)" >&2
    exit 1
  fi

  if ! [[ "$port" =~ ^[0-9]+$ ]] || (( port < 1 || port > 65535 )); then
    echo "ERROR: invalid port '$port' in $PORTS_FILE" >&2
    exit 1
  fi

  case "$proto" in
    tcp)  TCP["$port"]=1 ;;
    udp)  UDP["$port"]=1 ;;
    both) TCP["$port"]=1; UDP["$port"]=1 ;;
    *)
      echo "ERROR: invalid proto '$proto' in $PORTS_FILE (use tcp|udp|both)" >&2
      exit 1
      ;;
  esac
done < "$PORTS_FILE"

# Convert associative keys -> sorted comma lists
tcp_list="$(printf "%s\n" "${!TCP[@]}" | sort -n | paste -sd, -)"
udp_list="$(printf "%s\n" "${!UDP[@]}" | sort -n | paste -sd, -)"

# Build nft set syntax
tcp_set=""
udp_set=""
[[ -n "$tcp_list" ]] && tcp_set="{ $tcp_list }"
[[ -n "$udp_list" ]] && udp_set="{ $udp_list }"

# --- Recreate nft table atomically ---
if nft list table ip "$TABLE" >/dev/null 2>&1; then
  nft delete table ip "$TABLE"
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

{
  echo "table ip $TABLE {"
  echo "  chain prerouting { type nat hook prerouting priority dstnat; policy accept; }"
  echo "  chain postrouting { type nat hook postrouting priority srcnat; policy accept; }"
  echo "}"

  # Add DNAT rules only if we have ports for that proto
  if [[ -n "$tcp_set" ]]; then
    echo "add rule ip $TABLE prerouting tcp dport $tcp_set dnat to $MIA_TS_IP"
  fi
  if [[ -n "$udp_set" ]]; then
    echo "add rule ip $TABLE prerouting udp dport $udp_set dnat to $MIA_TS_IP"
  fi

  # SNAT/MASQUERADE out tailscale
  echo "add rule ip $TABLE postrouting oifname \"$TS_IF\" masquerade"
} > "$tmp"

nft -f "$tmp"

echo "minimia: nftables NAT installed -> $MIA_TS_IP via $TS_IF"
[[ -n "$tcp_set" ]] && echo "  tcp dports: $tcp_set"
[[ -n "$udp_set" ]] && echo "  udp dports: $udp_set"
echo "  ip_forward: $(cat /proc/sys/net/ipv4/ip_forward)"
